#!/usr/bin/env bash
# leanpi 安裝腳本：在 64 位元 Raspberry Pi OS 安裝 Lean，並檢查 GPIO／I2C／SPI 的設定。
#
#   scripts/install-pi.sh [選項]
#
# 預設只安裝 Lean（在使用者的家目錄，不需要 sudo）並「檢查」系統設定，不會改動系統。
# 要改動系統設定，請加對應的旗標：
#
#   --install-deps   用 apt 安裝 gcc、git、curl、zstd（編譯 leanpi 的 C 程式要用 gcc 與核心標頭檔）
#   --add-groups     把目前的使用者加入 gpio、i2c、spi 群組（之後要登出再登入）
#   --enable-i2c     用 raspi-config 啟用 I2C
#   --enable-spi     用 raspi-config 啟用 SPI
#   --enable-pwm     在 config.txt 加 dtoverlay=pwm-2chan（GPIO18、19 的硬體 PWM，重開機後生效）
#   --all            以上全部
#
# 其他選項：
#   --with-nlake     另外安裝 nlake（ccc-lean/nlake，從原始碼建置）
#   --no-build       不建置 leanpi（預設在 leanpi 目錄裡執行時會 lake build 並執行 leanpi info）
#   --toolchain V    Lean 版本（預設 v4.37.0）
#   --dry-run        只印出要做的事，不真的執行
#   -h, --help       說明
#
# 環境變數 LEANPI_ARCH 可以假裝成別的架構（測試用）。
set -euo pipefail

TOOLCHAIN="v4.37.0"
DRY_RUN=0
INSTALL_DEPS=0
ADD_GROUPS=0
ENABLE_I2C=0
ENABLE_SPI=0
ENABLE_PWM=0
WITH_NLAKE=0
BUILD=1

usage() { sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
  case "$1" in
    --install-deps) INSTALL_DEPS=1 ;;
    --add-groups) ADD_GROUPS=1 ;;
    --enable-i2c) ENABLE_I2C=1 ;;
    --enable-spi) ENABLE_SPI=1 ;;
    --enable-pwm) ENABLE_PWM=1 ;;
    --all) INSTALL_DEPS=1; ADD_GROUPS=1; ENABLE_I2C=1; ENABLE_SPI=1; ENABLE_PWM=1 ;;
    --with-nlake) WITH_NLAKE=1 ;;
    --no-build) BUILD=0 ;;
    --toolchain) shift; TOOLCHAIN="${1:?--toolchain 要給版本，例如 v4.37.0}" ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "不認得的選項：$1（用 --help 看說明）" >&2; exit 2 ;;
  esac
  shift
done

case "$TOOLCHAIN" in v*) ;; *) TOOLCHAIN="v$TOOLCHAIN" ;; esac
LEAN_VERSION="${TOOLCHAIN#v}"
TC_NAME="leanprover--lean4---$TOOLCHAIN"

say() { printf '\033[1m▸ %s\033[0m\n' "$*"; }
ok() { printf '  ✓ %s\n' "$*"; }
warn() { printf '  ! %s\n' "$*"; }
# 執行一個指令；--dry-run 時只印出來
run() {
  if [ "$DRY_RUN" = 1 ]; then
    printf '  [dry-run] %s\n' "$*"
  else
    "$@"
  fi
}
have() { command -v "$1" >/dev/null 2>&1; }

TMP_DL="${TMPDIR:-/tmp}/leanpi-install.$$"
if [ "$DRY_RUN" = 0 ]; then trap 'rm -rf "$TMP_DL"' EXIT; fi

SUDO=""
if [ "$(id -u)" != 0 ]; then SUDO="sudo"; fi

# ---------- 1. 架構與系統 ----------
say "檢查系統"
ARCH="${LEANPI_ARCH:-$(uname -m)}"
case "$ARCH" in
  aarch64|arm64) ARCH=aarch64; ok "64 位元 ARM（$ARCH）" ;;
  x86_64) warn "這不是樹莓派（x86_64）。可以安裝並用模擬後端開發：LEANPI_BACKEND=mock" ;;
  armv6l|armv7l)
    echo "  ✗ 這是 32 位元系統（$ARCH）。Lean 官方只提供 64 位元 ARM 版本，" >&2
    echo "    請改裝 64 位元 Raspberry Pi OS（Raspberry Pi 3、4、5、Zero 2 W 都支援）。" >&2
    exit 1 ;;
  *) echo "  ✗ 不支援的架構：$ARCH" >&2; exit 1 ;;
esac
if [ -r /proc/device-tree/model ]; then
  ok "型號：$(tr -d '\0' < /proc/device-tree/model)"
fi
if [ -r /etc/os-release ]; then
  # shellcheck disable=SC1091
  ok "系統：$(. /etc/os-release && echo "${PRETTY_NAME:-unknown}")"
fi

# ---------- 2. 相依套件 ----------
say "檢查相依套件"
MISSING=()
for c in curl git tar; do have "$c" || MISSING+=("$c"); done
have cc || MISSING+=(gcc)
have zstd || MISSING+=(zstd)
if [ ! -e /usr/include/linux/gpio.h ]; then MISSING+=(libc6-dev); fi
if [ ${#MISSING[@]} -eq 0 ]; then
  ok "curl、git、tar、cc、zstd、核心標頭檔都有了"
elif [ "$INSTALL_DEPS" = 1 ]; then
  run $SUDO apt-get update
  run $SUDO apt-get install -y "${MISSING[@]}"
else
  warn "缺少：${MISSING[*]}"
  warn "請執行：sudo apt-get install -y ${MISSING[*]}（或加 --install-deps）"
  if ! have curl || ! have tar; then
    if [ "$DRY_RUN" = 0 ]; then echo "  ✗ 沒有 curl 或 tar 無法繼續" >&2; exit 1; fi
  fi
fi

# ---------- 3. elan 與 Lean ----------
say "安裝 Lean $TOOLCHAIN"
ELAN_HOME="${ELAN_HOME:-$HOME/.elan}"
export PATH="$ELAN_HOME/bin:$PATH"
if have elan; then
  ok "elan 已安裝：$(elan --version 2>/dev/null || echo '?')"
else
  url="https://github.com/leanprover/elan/releases/latest/download/elan-$ARCH-unknown-linux-gnu.tar.gz"
  tmp="$TMP_DL"
  run mkdir -p "$tmp"
  run curl -sSfL "$url" -o "$tmp/elan.tar.gz"
  run tar -xzf "$tmp/elan.tar.gz" -C "$tmp"
  run "$tmp/elan-init" -y --no-modify-path --default-toolchain none
  ok "elan 裝在 $ELAN_HOME"
fi

if [ -d "$ELAN_HOME/toolchains/$TC_NAME" ]; then
  ok "Lean $TOOLCHAIN 已安裝"
elif [ "$DRY_RUN" = 0 ] && elan toolchain install "leanprover/lean4:$TOOLCHAIN" 2>/dev/null; then
  ok "用 elan 安裝了 Lean $TOOLCHAIN"
else
  # lean-lang.org 連不上（有些網路會擋）時，直接從 GitHub 下載官方的壓縮檔
  [ "$DRY_RUN" = 1 ] && printf '  [dry-run] elan toolchain install leanprover/lean4:%s（失敗時改從 GitHub 下載）\n' "$TOOLCHAIN"
  asset="lean-$LEAN_VERSION-linux"
  [ "$ARCH" = aarch64 ] && asset="lean-$LEAN_VERSION-linux_aarch64"
  base="https://github.com/leanprover/lean4/releases/download/$TOOLCHAIN"
  tmp="$TMP_DL"
  run mkdir -p "$tmp"
  if have zstd || [ "$DRY_RUN" = 1 ]; then
    run curl -sSfL "$base/$asset.tar.zst" -o "$tmp/lean.tar.zst"
    run tar --use-compress-program=unzstd -xf "$tmp/lean.tar.zst" -C "$tmp"
  elif have unzip; then
    run curl -sSfL "$base/$asset.zip" -o "$tmp/lean.zip"
    run unzip -q "$tmp/lean.zip" -d "$tmp"
  else
    echo "  ✗ 解壓縮要 zstd 或 unzip：sudo apt-get install -y zstd" >&2
    exit 1
  fi
  run mkdir -p "$ELAN_HOME/toolchains"
  run mv "$tmp/$asset" "$ELAN_HOME/toolchains/$TC_NAME"
  ok "從 GitHub 安裝了 Lean $TOOLCHAIN"
fi
run elan default "leanprover/lean4:$TOOLCHAIN"

if ! grep -qs '.elan/bin' "$HOME/.profile" "$HOME/.bashrc"; then
  run sh -c "echo 'export PATH=\"\$HOME/.elan/bin:\$PATH\"' >> \"\$HOME/.profile\""
  warn "已把 ~/.elan/bin 加到 ~/.profile；請執行 source ~/.profile 或重新登入"
fi

# ---------- 4. nlake（選用） ----------
if [ "$WITH_NLAKE" = 1 ]; then
  say "安裝 nlake"
  src="$HOME/.cache/leanpi/nlake"
  if [ -d "$src/.git" ]; then run git -C "$src" pull --ff-only
  else run git clone https://github.com/ccc-lean/nlake "$src"; fi
  run bash "$src/scripts/install.sh"
fi

# ---------- 5. 群組與介面 ----------
say "檢查權限與介面"
TARGET_USER="${SUDO_USER:-$(id -un)}"
GROUPS_NOW=" $(id -nG "$TARGET_USER") "
NEED_GROUPS=()
for g in gpio i2c spi; do
  if getent group "$g" >/dev/null 2>&1; then
    case "$GROUPS_NOW" in *" $g "*) ok "使用者 $TARGET_USER 在 $g 群組" ;; *) NEED_GROUPS+=("$g") ;; esac
  fi
done
if [ ${#NEED_GROUPS[@]} -gt 0 ]; then
  list="$(IFS=,; echo "${NEED_GROUPS[*]}")"
  if [ "$ADD_GROUPS" = 1 ]; then
    run $SUDO usermod -aG "$list" "$TARGET_USER"
    warn "加入了 $list 群組；登出再登入後生效"
  else
    warn "使用者 $TARGET_USER 不在 $list 群組：sudo usermod -aG $list $TARGET_USER（或加 --add-groups）"
  fi
fi

CHIPS=(/dev/gpiochip*)
if [ -e "${CHIPS[0]}" ]; then ok "GPIO：${CHIPS[*]}"
else warn "沒有 /dev/gpiochip*（不是樹莓派，或核心太舊）"; fi

raspi() {
  if have raspi-config || [ "$DRY_RUN" = 1 ]; then run $SUDO raspi-config nonint "$@"
  else warn "沒有 raspi-config，請手動在 config.txt 設定"; return 1; fi
}

if [ -e /dev/i2c-1 ]; then ok "I2C 已啟用（/dev/i2c-1）"
elif [ "$ENABLE_I2C" = 1 ]; then if raspi do_i2c 0; then ok "已啟用 I2C"; fi
else warn "I2C 沒啟用：sudo raspi-config nonint do_i2c 0（或加 --enable-i2c）"; fi

if [ -e /dev/spidev0.0 ]; then ok "SPI 已啟用（/dev/spidev0.0）"
elif [ "$ENABLE_SPI" = 1 ]; then if raspi do_spi 0; then ok "已啟用 SPI"; fi
else warn "SPI 沒啟用：sudo raspi-config nonint do_spi 0（或加 --enable-spi）"; fi

CONFIG=/boot/firmware/config.txt
[ -e "$CONFIG" ] || CONFIG=/boot/config.txt
if grep -qsE '^dtoverlay=pwm(-2chan)?' "$CONFIG"; then ok "硬體 PWM 已設定（$CONFIG）"
elif [ "$ENABLE_PWM" = 1 ]; then
  run sh -c "echo 'dtoverlay=pwm-2chan' | $SUDO tee -a '$CONFIG' >/dev/null"
  warn "已在 $CONFIG 加 dtoverlay=pwm-2chan；重開機後生效"
else warn "沒有硬體 PWM（會自動改用軟體 PWM）；伺服馬達建議在 $CONFIG 加 dtoverlay=pwm-2chan（或加 --enable-pwm）"; fi

# ---------- 6. 建置 leanpi ----------
HERE="$(cd "$(dirname "$0")/.." && pwd)"
if [ "$BUILD" = 1 ] && [ -f "$HERE/lakefile.lean" ] && grep -q 'package leanpi' "$HERE/lakefile.lean"; then
  say "建置 leanpi"
  run sh -c "cd '$HERE' && lake build && lake build leanpi"
  run "$HERE/.lake/build/bin/leanpi" info
fi

say "完成"
echo "  試試看：cd $HERE && lake exe blink"
echo "  開新專案：$HERE/scripts/new-project.sh myproject"
