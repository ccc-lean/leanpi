# P1：GPIO 數位輸出入＋模擬後端（v0.1）

## 做了什麼

- **C 介面層 `c/leanpi.c`**：直接用 Linux GPIO 字元裝置 v2 的 ioctl
  （`GPIO_GET_CHIPINFO_IOCTL`、`GPIO_V2_GET_LINE_IOCTL`、`GPIO_V2_LINE_GET/SET_VALUES_IOCTL`），
  只需要核心標頭檔 `<linux/gpio.h>`。檔案描述子包成 Lean 的 external object，被回收時 finalizer 會 `close`，
  `close` 重複呼叫沒有作用。錯誤訊息帶上做什麼事、系統訊息與 errno，權限不足、腳位忙碌、裝置不存在、參數錯誤另有中文提示。
- **後端介面 `LeanPi/Backend.lean`**：`Factory`（`output`、`input`）、`OutputLine`、`InputLine`。
  輸出線與輸入線是不同的型別，沒有辦法從輸入線拿到 `write`，所以「把輸入腳當輸出寫」在編譯時就擋掉。
- **Linux 後端**：自動找樹莓派的 GPIO chip（依 label：`pinctrl-rp1`、`pinctrl-bcm2712`、`pinctrl-bcm2711`、`pinctrl-bcm2835`），
  可用 `LEANPI_GPIOCHIP` 指定；沒有 `/dev/gpiochip*` 時的錯誤會提示改用模擬後端。
- **模擬後端 `MockBoard`**：記錄輸出歷史（含時間戳）、`drive`／`press`／`release` 模擬外部訊號、依偏壓決定懸空時的電位、
  同一腳不能重複申請、關閉後的 handle 不能再用、舊 handle 重複關閉不會釋放別人的申請。
- **預設後端**：`LEANPI_BACKEND=linux`（預設）或 `mock`；全域模擬板預設會印出輸出變化（`LEANPI_MOCK_VERBOSE=0` 關掉）。
- **裝置**：`DigitalOutputDevice`、`LED`（`on`、`off`、`toggle`、`isLit`、`blink`）、`Buzzer`（`beep`）、
  `DigitalInputDevice`、`Button`（`isPressed`、`waitForPress`、`waitForRelease`，可設逾時）。`withLED`、`withButton` 保證關閉。
- **背景工作 `Background`**：`blink` 在專用執行緒跑，`on`／`off`／`close` 會停止並等它結束，停止後不會再寫腳位。
- **範例**：`blink`、`button`；`scripts/test.sh` 會用模擬後端跑全部範例。

## 取捨

- **不用 libgpiod**：libgpiod v1 與 v2 的 API 不相容，Raspberry Pi OS 各版本裝的不一樣；直接用核心 ioctl 只依賴核心標頭檔，最穩。
- **每條線一個 request**：簡單、每個裝置獨立關閉。之後需要同時切換多隻腳（例如步進馬達）再加多線 request。
- **邏輯值在裝置層處理**：後端只處理實體電位，`activeHigh`／`activeState` 由裝置換算，模擬後端因此很單純。
- **P1 的等待用輪詢**（每 1 毫秒讀一次）；P2 改用核心邊緣事件。

## 測試（x86_64 雲端機器，沒有 GPIO 硬體）

`scripts/test.sh`：34 項通過。

- 模擬後端：輸出、active low、重複申請、不存在的腳、關閉後寫入、舊 handle 重複關閉。
- `blink`：寫入序列與時間（約 20 毫秒）、背景閃爍被 `off` 停止後不再寫入。
- `Button`：上拉、按下、放開、`waitForPress` 逾時與等到。
- Linux 後端：沒有 chip 的錯誤訊息、開不存在的 chip、對 `/dev/null` 下 ioctl 的錯誤、事件編碼解碼。
- 範例 `blink`、`button` 用模擬後端執行。

這台機器沒有 `/dev/gpiochip*`，核心也沒有 gpio-sim／gpio-mockup（沒有 configfs），所以 C 層的 ioctl 只測了錯誤路徑。

## 🔧 需要實機驗證

見 [hardware-test.md](hardware-test.md) 的 P1 段落：LED 亮滅與閃爍、按鈕讀值、Pi 5 與 Pi 4 的 chip 自動偵測、權限不足時的提示。
