# P8：樹莓派安裝與專案範本（v0.8）

## 做了什麼

- **`scripts/install-pi.sh`**：在 64 位元 Raspberry Pi OS 上把 leanpi 需要的東西裝好。
  - 安裝 elan 與 Lean v4.37.0（裝在家目錄，不需要 sudo）。先用 `elan toolchain install`；lean-lang.org 連不上時，改從 GitHub 下載
    `lean-4.37.0-linux_aarch64.tar.zst`（沒有 zstd 時用 `.zip`），解到 `~/.elan/toolchains/leanprover--lean4---v4.37.0`，並設為預設。
  - 檢查 gcc、git、curl、tar、zstd 與核心標頭檔 `linux/gpio.h`；檢查使用者是否在 `gpio`、`i2c`、`spi` 群組，`/dev/gpiochip*`、`/dev/i2c-1`、`/dev/spidev0.0` 是否存在，
    `config.txt` 有沒有硬體 PWM 的 overlay。缺什麼就說要加哪個旗標。
  - 改動系統的動作都要加旗標：`--install-deps`（apt）、`--add-groups`、`--enable-i2c`、`--enable-spi`（raspi-config）、`--enable-pwm`（`dtoverlay=pwm-2chan`），`--all` 全部。
  - `--with-nlake` 另外從原始碼裝 nlake；`--dry-run` 只印出要做的事；`--toolchain` 換 Lean 版本。
  - 在 leanpi 目錄裡執行時，最後會 `lake build` 並執行 `leanpi info` 確認。
  - 32 位元 ARM 直接拒絕（沒有官方 Lean）；在 x86 上會警告，但還是可以裝（方便在一般電腦上開發）。
- **`scripts/new-project.sh 名稱 [目錄] [--git 網址] [--rev 版本]`**：建立依賴 leanpi 的新專案，
  含 `lean-toolchain`、`lakefile.lean`（`require leanpi`，預設用本機路徑）、`Main.lean`（按鈕切換 LED，按住兩秒結束；模擬後端時自動模擬按鍵）、`.gitignore`、`README.md`。
- **`hwtest`**（`lake exe hwtest`）：實機互動檢查程式，八個步驟：板子資訊、LED 閃爍、按鈕、PWM 呼吸燈、伺服馬達、I2C（BME280／BMP280）、SPI（MCP3008＋可變電阻）、超音波測距。
  - 每步先印接線，接好按 Enter（輸入 `s` 跳過）；需要用眼睛看的步驟問 y／n／s，能自己判斷的（按鈕有沒有收到、I2C 有沒有找到裝置、ADC 讀值有沒有變）自己判斷。
  - 最後印出通過、失敗、跳過的數目與失敗原因；有失敗時結束碼為 1。
  - `lake exe hwtest --list` 列出步驟，`lake exe hwtest led i2c` 只跑指定步驟。
  - `LEANPI_BACKEND=mock lake exe hwtest --auto` 在模擬板上自動跑完（模擬按鍵、BME280、MCP3008、HC-SR04），`scripts/test.sh` 每次都跑。

## 取捨

- 安裝腳本預設不改系統，只檢查與提示；改系統一定要明確加旗標。初學者照 README 打 `--all`，進階使用者可以自己挑。
- 不用 `curl … | sh` 的方式，而是先 clone 再執行腳本：使用者可以先看腳本內容，也可以 `--dry-run`。
- Lean 的下載先走 elan，失敗才走 GitHub，因為有些網路（例如這台雲端機器）擋 release.lean-lang.org。
- hwtest 的按鈕用 GPIO26 而不是 GPIO2：啟用 I2C 後 GPIO2 被 I2C 占用，接同一塊麵包板時兩步會打架。
- `--auto` 只能配合模擬後端，避免在真板子上誤用而「自動通過」。
- `scripts/test.sh` 從 `scripts/example-args` 讀每個執行檔的參數，hwtest 用 `--auto`。

## 測試

- `scripts/test.sh`：416 項單元測試通過；全部範例、`leanpi` 與 `hwtest --auto` 用模擬後端跑完。
- `shellcheck` 檢查三個腳本：沒有警告。
- `install-pi.sh --dry-run`：在 x86 上、假裝 aarch64 且沒有 elan（`LEANPI_ARCH=aarch64`，乾淨的 `ELAN_HOME`）加 `--all --with-nlake`、假裝 armv7l（拒絕，結束碼 1）、錯誤的選項（結束碼 2）都照預期。
- 真的安裝一次：在隔離的 `HOME`／`ELAN_HOME` 裡，release.lean-lang.org 被擋，自動改從 GitHub 下載，裝好 Lean 4.37.0，之後刪掉。
- 確認 GitHub 上有 `lean-4.37.0-linux_aarch64.tar.zst`、`.zip` 與 `elan-aarch64-unknown-linux-gnu.tar.gz`；aarch64 壓縮檔的最上層目錄是 `lean-4.37.0-linux_aarch64/`，跟腳本的假設一致。
- C 介面層（`c/leanpi.c`）用 `aarch64-linux-gnu-gcc` 編譯成 aarch64 目的檔通過（P5 起）。
- `new-project.sh blinky`：產生的專案依賴本機 leanpi 建置成功，用模擬後端執行印出「LED 最後是亮的」；不合法的名稱與已存在的目錄會被拒絕。
- 做範本時發現 `DistanceSensor.whenInRange` 的參數型別跟 `Button.whenPressed` 不一致（`Option`），改成跟其他裝置一樣直接收 `IO Unit`，另外加 `clearHandlers` 清掉回呼。

## 🔧 需要實機

見 [hardware-test.md](hardware-test.md) 的 P8 一節：在乾淨的 Raspberry Pi OS（64 位元）上跑安裝腳本，再用 `hwtest` 走完全部步驟。
