/-!
# C 介面層（`c/leanpi.c`）的宣告

這一層只做 Linux 系統呼叫，不含任何策略。一般程式請用 `LeanPi` 的裝置，不要直接呼叫這裡。
-/
namespace LeanPi.FFI

/-- 一個開著的檔案描述子（GPIO 線、I2C 匯流排、SPI 裝置）。被回收時 C 端會自動關閉。 -/
opaque HandlePointed : NonemptyType
def Handle : Type := HandlePointed.type
instance : Nonempty Handle := HandlePointed.property

/-- 關閉 handle；重複關閉沒有作用。 -/
@[extern "leanpi_handle_close"]
opaque Handle.close (h : @& Handle) : IO Unit

@[extern "leanpi_handle_is_open"]
opaque Handle.isOpen (h : @& Handle) : Bool

/-- 睡眠指定的微秒數（`nanosleep`）。 -/
@[extern "leanpi_sleep_us"]
opaque sleepUs (us : UInt64) : IO Unit

/-- `GPIO_GET_CHIPINFO_IOCTL` 的結果。 -/
structure ChipInfo where
  name : String
  label : String
  lines : UInt32
  deriving Repr, Inhabited

@[extern "leanpi_gpio_chip_info"]
opaque gpioChipInfo (path : @& String) : IO ChipInfo

/-- 申請一條 GPIO 線。各參數的編碼見 `c/leanpi.c`。 -/
@[extern "leanpi_gpio_request_line"]
opaque gpioRequestLine (chip : @& String) (offset : UInt32) (dir bias edge drive : UInt8)
  (debounceUs : UInt32) (initial : UInt8) (consumer : @& String) : IO Handle

@[extern "leanpi_gpio_get"]
opaque gpioGet (h : @& Handle) : IO Bool

@[extern "leanpi_gpio_set"]
opaque gpioSet (h : @& Handle) (value : Bool) : IO Unit

/-- 等一個邊緣事件，最多 `timeoutMs` 毫秒。0 表示逾時，否則 `(ns <<< 2) ||| kind`。 -/
@[extern "leanpi_gpio_read_event"]
opaque gpioReadEvent (h : @& Handle) (timeoutMs : UInt32) : IO UInt64

end LeanPi.FFI

namespace LeanPi.FFI

/-- 以讀寫模式打開一個裝置檔（`/dev/i2c-1`、`/dev/spidev0.0`）。 -/
@[extern "leanpi_dev_open"]
opaque devOpen (path : @& String) : IO Handle

/-- 寫 `write`，再以重複啟動讀 `readLen` 個位元組（`I2C_RDWR`）。 -/
@[extern "leanpi_i2c_transfer"]
opaque i2cTransfer (h : @& Handle) (addr : UInt16) (write : @& ByteArray) (readLen : UInt32) : IO ByteArray

/-- 探測位址上有沒有裝置（同 i2cdetect 的方法）。 -/
@[extern "leanpi_i2c_probe"]
opaque i2cProbe (h : @& Handle) (addr : UInt16) : IO Bool

end LeanPi.FFI
