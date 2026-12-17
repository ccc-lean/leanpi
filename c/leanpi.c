/*
 * leanpi C 介面層：Linux GPIO 字元裝置 v2（/dev/gpiochipN）。
 * 只依賴核心標頭檔 <linux/gpio.h>，不需要 libgpiod。
 */
#include <lean/lean.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>
#include <linux/gpio.h>
#include <linux/i2c.h>
#include <linux/i2c-dev.h>
#include <linux/spi/spidev.h>

/* ---------- 檔案描述子 handle（external object） ---------- */

typedef struct {
  int fd;
} leanpi_handle;

static lean_external_class *g_handle_class = NULL;

static void handle_finalize(void *p) {
  leanpi_handle *h = (leanpi_handle *)p;
  if (h->fd >= 0) close(h->fd);
  free(h);
}

static void handle_foreach(void *p, b_lean_obj_arg f) {
  (void)p; (void)f;
}

static lean_external_class *handle_class(void) {
  if (g_handle_class == NULL)
    g_handle_class = lean_register_external_class(handle_finalize, handle_foreach);
  return g_handle_class;
}

static lean_obj_res mk_handle(int fd) {
  leanpi_handle *h = (leanpi_handle *)malloc(sizeof(leanpi_handle));
  h->fd = fd;
  return lean_alloc_external(handle_class(), h);
}

static leanpi_handle *get_handle(b_lean_obj_arg o) {
  return (leanpi_handle *)lean_get_external_data(o);
}

/* errno 轉成 Lean 的 IO.Error：「做什麼事: 系統訊息 (errno N)」，常見情況加上提示。 */
static lean_obj_res io_errno(int err, const char *what) {
  const char *hint = "";
  switch (err) {
  case EACCES:
  case EPERM:
    hint = "；權限不足：把使用者加入 gpio／i2c／spi 群組（sudo usermod -aG gpio,i2c,spi $USER）後重新登入";
    break;
  case EBUSY:
    hint = "；這隻腳或裝置正被其他程式（或同一程式的另一個裝置）使用";
    break;
  case ENOENT:
    hint = "；裝置不存在，介面可能沒啟用（I2C/SPI 用 raspi-config 開啟）";
    break;
  case EINVAL:
    hint = "；參數不被核心接受（腳位編號超出範圍，或這個 chip 不支援該設定）";
    break;
  default:
    break;
  }
  char buf[600];
  snprintf(buf, sizeof buf, "leanpi: %s: %s (errno %d)%s", what, strerror(err), err, hint);
  return lean_io_result_mk_error(lean_mk_io_user_error(lean_mk_string(buf)));
}

static lean_obj_res io_user_error(const char *msg) {
  return lean_io_result_mk_error(lean_mk_io_user_error(lean_mk_string(msg)));
}

static lean_obj_res closed_error(void) {
  return io_user_error("leanpi: 這個裝置已經關閉了（close 之後不能再用）");
}

/* close : Handle → IO Unit（重複關閉不會出錯） */
LEAN_EXPORT lean_obj_res leanpi_handle_close(b_lean_obj_arg o, lean_obj_arg w) {
  leanpi_handle *h = get_handle(o);
  if (h->fd >= 0) {
    close(h->fd);
    h->fd = -1;
  }
  return lean_io_result_mk_ok(lean_box(0));
}

LEAN_EXPORT uint8_t leanpi_handle_is_open(b_lean_obj_arg o) {
  return get_handle(o)->fd >= 0;
}

/* ---------- 時間 ---------- */

LEAN_EXPORT lean_obj_res leanpi_sleep_us(uint64_t us, lean_obj_arg w) {
  struct timespec ts;
  ts.tv_sec = (time_t)(us / 1000000u);
  ts.tv_nsec = (long)((us % 1000000u) * 1000u);
  while (nanosleep(&ts, &ts) != 0 && errno == EINTR) {
  }
  return lean_io_result_mk_ok(lean_box(0));
}

/* ---------- GPIO chip ---------- */

/* chipInfo : String → IO ChipInfo  (ChipInfo := name label : String, lines : UInt32) */
LEAN_EXPORT lean_obj_res leanpi_gpio_chip_info(b_lean_obj_arg path, lean_obj_arg w) {
  const char *p = lean_string_cstr(path);
  int fd = open(p, O_RDWR | O_CLOEXEC);
  if (fd < 0) {
    char buf[300];
    snprintf(buf, sizeof buf, "open %s", p);
    return io_errno(errno, buf);
  }
  struct gpiochip_info info;
  memset(&info, 0, sizeof info);
  if (ioctl(fd, GPIO_GET_CHIPINFO_IOCTL, &info) < 0) {
    int err = errno;
    close(fd);
    char buf[300];
    snprintf(buf, sizeof buf, "GPIO_GET_CHIPINFO_IOCTL %s", p);
    return io_errno(err, buf);
  }
  close(fd);
  info.name[sizeof info.name - 1] = 0;
  info.label[sizeof info.label - 1] = 0;
  lean_object *r = lean_alloc_ctor(0, 2, sizeof(uint32_t));
  lean_ctor_set(r, 0, lean_mk_string(info.name));
  lean_ctor_set(r, 1, lean_mk_string(info.label));
  lean_ctor_set_uint32(r, 2 * sizeof(void *), info.lines);
  return lean_io_result_mk_ok(r);
}

/*
 * requestLine chip offset dir bias edge drive debounceUs initial consumer : IO Handle
 *   dir   : 0 輸入, 1 輸出
 *   bias  : 0 不變, 1 關閉, 2 上拉, 3 下拉
 *   edge  : 0 無, 1 上升, 2 下降, 3 兩者
 *   drive : 0 推挽, 1 開汲極, 2 開源極
 */
LEAN_EXPORT lean_obj_res leanpi_gpio_request_line(b_lean_obj_arg chip, uint32_t offset, uint8_t dir,
                                                  uint8_t bias, uint8_t edge, uint8_t drive,
                                                  uint32_t debounce_us, uint8_t initial,
                                                  b_lean_obj_arg consumer, lean_obj_arg w) {
  const char *p = lean_string_cstr(chip);
  int cfd = open(p, O_RDWR | O_CLOEXEC);
  if (cfd < 0) {
    char buf[300];
    snprintf(buf, sizeof buf, "open %s", p);
    return io_errno(errno, buf);
  }
  struct gpio_v2_line_request req;
  memset(&req, 0, sizeof req);
  req.offsets[0] = offset;
  req.num_lines = 1;
  strncpy(req.consumer, lean_string_cstr(consumer), sizeof req.consumer - 1);

  uint64_t flags = 0;
  if (dir == 1) {
    flags |= GPIO_V2_LINE_FLAG_OUTPUT;
    if (drive == 1) flags |= GPIO_V2_LINE_FLAG_OPEN_DRAIN;
    else if (drive == 2) flags |= GPIO_V2_LINE_FLAG_OPEN_SOURCE;
  } else {
    flags |= GPIO_V2_LINE_FLAG_INPUT;
    if (edge & 1) flags |= GPIO_V2_LINE_FLAG_EDGE_RISING;
    if (edge & 2) flags |= GPIO_V2_LINE_FLAG_EDGE_FALLING;
  }
  if (bias == 1) flags |= GPIO_V2_LINE_FLAG_BIAS_DISABLED;
  else if (bias == 2) flags |= GPIO_V2_LINE_FLAG_BIAS_PULL_UP;
  else if (bias == 3) flags |= GPIO_V2_LINE_FLAG_BIAS_PULL_DOWN;
  req.config.flags = flags;

  unsigned na = 0;
  if (dir == 1) {
    req.config.attrs[na].attr.id = GPIO_V2_LINE_ATTR_ID_OUTPUT_VALUES;
    req.config.attrs[na].attr.values = initial ? 1 : 0;
    req.config.attrs[na].mask = 1;
    na++;
  }
  if (dir == 0 && debounce_us > 0) {
    req.config.attrs[na].attr.id = GPIO_V2_LINE_ATTR_ID_DEBOUNCE;
    req.config.attrs[na].attr.debounce_period_us = debounce_us;
    req.config.attrs[na].mask = 1;
    na++;
  }
  req.config.num_attrs = na;

  if (ioctl(cfd, GPIO_V2_GET_LINE_IOCTL, &req) < 0) {
    int err = errno;
    close(cfd);
    char buf[300];
    snprintf(buf, sizeof buf, "GPIO_V2_GET_LINE_IOCTL %s line %u", p, offset);
    return io_errno(err, buf);
  }
  close(cfd);
  if (req.fd < 0) return io_user_error("leanpi: 核心沒有回傳 GPIO 腳位的檔案描述子（GPIO_V2_GET_LINE_IOCTL）");
  int fl = fcntl(req.fd, F_GETFD);
  if (fl >= 0) fcntl(req.fd, F_SETFD, fl | FD_CLOEXEC);
  return lean_io_result_mk_ok(mk_handle(req.fd));
}

LEAN_EXPORT lean_obj_res leanpi_gpio_get(b_lean_obj_arg o, lean_obj_arg w) {
  leanpi_handle *h = get_handle(o);
  if (h->fd < 0) return closed_error();
  struct gpio_v2_line_values v;
  v.bits = 0;
  v.mask = 1;
  if (ioctl(h->fd, GPIO_V2_LINE_GET_VALUES_IOCTL, &v) < 0)
    return io_errno(errno, "GPIO_V2_LINE_GET_VALUES_IOCTL");
  return lean_io_result_mk_ok(lean_box((v.bits & 1) ? 1 : 0));
}

LEAN_EXPORT lean_obj_res leanpi_gpio_set(b_lean_obj_arg o, uint8_t value, lean_obj_arg w) {
  leanpi_handle *h = get_handle(o);
  if (h->fd < 0) return closed_error();
  struct gpio_v2_line_values v;
  v.bits = value ? 1 : 0;
  v.mask = 1;
  if (ioctl(h->fd, GPIO_V2_LINE_SET_VALUES_IOCTL, &v) < 0)
    return io_errno(errno, "GPIO_V2_LINE_SET_VALUES_IOCTL");
  return lean_io_result_mk_ok(lean_box(0));
}

/*
 * readEvent h timeoutMs : IO UInt64
 *   0 表示逾時；否則 (timestamp_ns << 2) | kind，kind 1 = 上升, 2 = 下降。
 */
LEAN_EXPORT lean_obj_res leanpi_gpio_read_event(b_lean_obj_arg o, uint32_t timeout_ms, lean_obj_arg w) {
  leanpi_handle *h = get_handle(o);
  if (h->fd < 0) return closed_error();
  struct pollfd pfd;
  pfd.fd = h->fd;
  pfd.events = POLLIN;
  pfd.revents = 0;
  int r;
  do {
    r = poll(&pfd, 1, (int)timeout_ms);
  } while (r < 0 && errno == EINTR);
  if (r < 0) return io_errno(errno, "poll gpio line");
  if (r == 0) return lean_io_result_mk_ok(lean_box_uint64(0));
  struct gpio_v2_line_event ev;
  ssize_t n = read(h->fd, &ev, sizeof ev);
  if (n < 0) return io_errno(errno, "read gpio line event");
  if ((size_t)n != sizeof ev) return io_user_error("leanpi: 讀到不完整的 GPIO 事件");
  uint64_t kind = ev.id == GPIO_V2_LINE_EVENT_RISING_EDGE ? 1 : 2;
  uint64_t ts = ev.timestamp_ns & ((UINT64_C(1) << 62) - 1);
  if (ts == 0) ts = 1;
  return lean_io_result_mk_ok(lean_box_uint64((ts << 2) | kind));
}

/* ---------- I2C（/dev/i2c-N） ---------- */

LEAN_EXPORT lean_obj_res leanpi_dev_open(b_lean_obj_arg path, lean_obj_arg w) {
  const char *p = lean_string_cstr(path);
  int fd = open(p, O_RDWR | O_CLOEXEC);
  if (fd < 0) {
    char buf[300];
    snprintf(buf, sizeof buf, "open %s", p);
    return io_errno(errno, buf);
  }
  return lean_io_result_mk_ok(mk_handle(fd));
}

/*
 * i2cTransfer h addr write readLen : IO ByteArray
 * 寫入 write（可為空），再以重複啟動（repeated start）讀 readLen 個位元組（可為 0），一次 I2C_RDWR 完成。
 */
LEAN_EXPORT lean_obj_res leanpi_i2c_transfer(b_lean_obj_arg o, uint16_t addr, b_lean_obj_arg wr,
                                             uint32_t rd_len, lean_obj_arg w) {
  leanpi_handle *h = get_handle(o);
  if (h->fd < 0) return closed_error();
  size_t wlen = lean_sarray_size(wr);
  if (wlen == 0 && rd_len == 0) return io_user_error("leanpi: I2C 傳輸至少要寫或讀一個位元組");
  if (wlen > 8192 || rd_len > 8192) return io_user_error("leanpi: I2C 一次最多傳 8192 個位元組");
  lean_object *out = lean_alloc_sarray(1, rd_len, rd_len);
  struct i2c_msg msgs[2];
  unsigned n = 0;
  if (wlen > 0) {
    msgs[n].addr = addr;
    msgs[n].flags = 0;
    msgs[n].len = (uint16_t)wlen;
    msgs[n].buf = lean_sarray_cptr(wr);
    n++;
  }
  if (rd_len > 0) {
    msgs[n].addr = addr;
    msgs[n].flags = I2C_M_RD;
    msgs[n].len = (uint16_t)rd_len;
    msgs[n].buf = lean_sarray_cptr(out);
    n++;
  }
  struct i2c_rdwr_ioctl_data data;
  data.msgs = msgs;
  data.nmsgs = n;
  if (ioctl(h->fd, I2C_RDWR, &data) < 0) {
    int err = errno;
    lean_dec(out);
    char buf[100];
    snprintf(buf, sizeof buf, "I2C 位址 0x%02x 傳輸失敗", addr);
    if (err == ENXIO || err == EREMOTEIO || err == EIO) {
      char msg[300];
      snprintf(msg, sizeof msg, "leanpi: %s: %s (errno %d)；裝置沒有回應：檢查接線、位址（i2cdetect）、電源", buf,
               strerror(err), err);
      return io_user_error(msg);
    }
    return io_errno(err, buf);
  }
  return lean_io_result_mk_ok(out);
}

/*
 * i2cProbe h addr : IO Bool —— 跟 i2cdetect 一樣：0x30–0x37、0x50–0x5f 用讀一個位元組，其他用 SMBus quick write。
 */
LEAN_EXPORT lean_obj_res leanpi_i2c_probe(b_lean_obj_arg o, uint16_t addr, lean_obj_arg w) {
  leanpi_handle *h = get_handle(o);
  if (h->fd < 0) return closed_error();
  if (ioctl(h->fd, I2C_SLAVE, (unsigned long)addr) < 0) {
    if (errno == EBUSY) return lean_io_result_mk_ok(lean_box(1)); /* 已被核心驅動程式使用，表示有裝置 */
    return io_errno(errno, "I2C_SLAVE");
  }
  struct i2c_smbus_ioctl_data args;
  union i2c_smbus_data data;
  memset(&data, 0, sizeof data);
  if ((addr >= 0x30 && addr <= 0x37) || (addr >= 0x50 && addr <= 0x5f)) {
    args.read_write = I2C_SMBUS_READ;
    args.command = 0;
    args.size = I2C_SMBUS_BYTE;
    args.data = &data;
  } else {
    args.read_write = I2C_SMBUS_WRITE;
    args.command = 0;
    args.size = I2C_SMBUS_QUICK;
    args.data = NULL;
  }
  int r = ioctl(h->fd, I2C_SMBUS, &args);
  return lean_io_result_mk_ok(lean_box(r >= 0 ? 1 : 0));
}

/* ---------- SPI（/dev/spidevB.C） ---------- */

/*
 * spiConfigure h mode bits speed : IO Unit —— 設定 SPI 模式（0–3）、每字位元數、最高時脈。
 */
LEAN_EXPORT lean_obj_res leanpi_spi_configure(b_lean_obj_arg o, uint8_t mode, uint8_t bits, uint32_t speed,
                                              lean_obj_arg w) {
  leanpi_handle *h = get_handle(o);
  if (h->fd < 0) return closed_error();
  if (ioctl(h->fd, SPI_IOC_WR_MODE, &mode) < 0) return io_errno(errno, "SPI_IOC_WR_MODE");
  if (ioctl(h->fd, SPI_IOC_WR_BITS_PER_WORD, &bits) < 0) return io_errno(errno, "SPI_IOC_WR_BITS_PER_WORD");
  if (ioctl(h->fd, SPI_IOC_WR_MAX_SPEED_HZ, &speed) < 0) return io_errno(errno, "SPI_IOC_WR_MAX_SPEED_HZ");
  return lean_io_result_mk_ok(lean_box(0));
}

/*
 * spiTransfer h tx speed bits : IO ByteArray —— 全雙工：送出 tx，同時收回同樣長度的資料。
 * 一次最多 4096 位元組（spidev 預設的 bufsiz）。
 */
LEAN_EXPORT lean_obj_res leanpi_spi_transfer(b_lean_obj_arg o, b_lean_obj_arg tx, uint32_t speed, uint8_t bits,
                                             lean_obj_arg w) {
  leanpi_handle *h = get_handle(o);
  if (h->fd < 0) return closed_error();
  size_t len = lean_sarray_size(tx);
  if (len == 0) return lean_io_result_mk_ok(lean_alloc_sarray(1, 0, 0));
  if (len > 4096) return io_user_error("leanpi: SPI 一次最多傳 4096 個位元組");
  lean_object *out = lean_alloc_sarray(1, len, len);
  struct spi_ioc_transfer t;
  memset(&t, 0, sizeof t);
  t.tx_buf = (unsigned long)lean_sarray_cptr(tx);
  t.rx_buf = (unsigned long)lean_sarray_cptr(out);
  t.len = (uint32_t)len;
  t.speed_hz = speed;
  t.bits_per_word = bits;
  if (ioctl(h->fd, SPI_IOC_MESSAGE(1), &t) < 0) {
    int err = errno;
    lean_dec(out);
    return io_errno(err, "SPI 傳輸");
  }
  return lean_io_result_mk_ok(out);
}
