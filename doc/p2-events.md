# P2：邊緣事件與回呼（v0.2）

## 做了什麼

- **輸入腳一律開邊緣偵測**（上升＋下降）。C 層 `leanpi_gpio_read_event` 用 `poll` 等事件、讀 `gpio_v2_line_event`，
  時間戳是核心的 CLOCK_MONOTONIC 奈秒（與 Lean 的 `IO.monoNanosNow` 同一個時鐘），編碼成一個 `UInt64` 回傳，避免在 C 裡建構結構。
- **每個輸入裝置一個背景執行緒**（`Background`，專用執行緒）：讀事件 → 更新 `InputState`（作用中、次數、最後變化時間）→ 呼叫回呼。
  事件等待最多 20 毫秒一段，所以 `close` 最慢 20 毫秒內停下。
- **回呼**：`whenActivated`／`whenDeactivated`／`whenHeld`；`Button` 有 `whenPressed`／`whenReleased`；
  `holdTime`、`holdRepeat`（按住期間每 `holdTime` 秒重複）、`isHeld`、`heldTime`、`activeTime`、`inactiveTime`。
  回呼丟出的錯誤印到 stderr，不會停掉事件處理；回呼裡可以呼叫 `close`（不會等自己而卡住）；`close` 之後不再呼叫回呼。
- **`waitForPress` 不再漏掉短按**：等待期間只要發生過一次進入作用中（以事件時間戳判斷，開始等之前的事件不算），就算等到。
- **去彈跳**：`bounceTime`（秒）換成核心的 `GPIO_V2_LINE_ATTR_ID_DEBOUNCE`（微秒）。gpiolib 對沒有硬體去彈跳的 chip 會用軟體做，樹莓派也適用。
- **新裝置**：`MotionSensor`（`motionDetected`、`whenMotion`、`waitForMotion`……）、`LineSensor`（`lineDetected`、`whenLine`……）。
- **範例** `callbacks`：短按切換 LED，按住一秒結束。

## 取捨

- `value`／`isPressed` 直接讀腳位（跟 gpiozero 一樣），事件狀態另外用 `eventState` 取得；兩者在事件處理完之前可能短暫不同。
- 等待函式用 1 毫秒的輪詢檢查狀態（只讀記憶體，不做系統呼叫）；Lean 4.37 的 `Std.Condvar` 沒有逾時等待，輪詢最簡單可靠。
- 回呼在裝置自己的背景執行緒執行，回呼跑太久會延後該裝置後續事件的處理（事件在核心佇列裡不會遺失）。
- 模擬後端不模擬彈跳與去彈跳，`bounceTime` 只驗證換算。

## 測試

`scripts/test.sh`：59 項通過（P1 的 34 項＋25 項），連跑 3 次穩定；範例 `callbacks` 用模擬後端執行。

- 回呼次數與順序、很短的按壓被 `waitForPressFor` 看到、事件時間戳與 `heldTime`。
- `whenHeld` 只觸發一次、短按不觸發、`holdRepeat` 約每 `holdTime` 秒一次。
- 回呼出錯後仍繼續、回呼裡 `close`、`close` 後不再呼叫。
- `MotionSensor`、`LineSensor`；去彈跳換算；沒開邊緣偵測時 `waitEvent` 出錯。

## 🔧 需要實機驗證

真實的核心事件與時間戳、去彈跳效果（`bounceTime := some 0.05` 時按鈕不會連觸發），見 [hardware-test.md](hardware-test.md) 的 P2 段落。
