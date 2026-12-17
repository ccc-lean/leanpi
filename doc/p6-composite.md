# P6：常用複合裝置（v0.6）

## 做了什麼

- **`RGBLED`**：三色 LED，PWM（預設）或數位。`setColor (r, g, b)`、`setColorName "orange"`／`"#ff8000"`、`color`、`on`、`off`、
  `toggle`（每色 `1 - x`）、`setRed`／`setGreen`／`setBlue`、`blink`（兩個顏色之間，可漸變）、`pulse`。共陽極用 `activeHigh := false`。
  `Color`：`lerp`、`ofHex`、`parse`（英文名稱或十六進位）。
- **`LEDBoard`**：一排 LED。`on`／`off`／`toggle` 可給索引（空串列 = 全部）、`setValue`（每顆的值）、`value`、`get`、`blink`、`chase`（跑馬燈）。
- **`LEDBarGraph`**：長條圖，值 −1.0–1.0；正值從第一顆往後亮、負值從最後一顆往前亮。PWM 時最後一顆亮部分亮度，數位時只亮滿格（跟 gpiozero 一樣）。`litCount`。
- **`TrafficLights`**：`red`、`amber`（`yellow`）、`green` 三個 `LED` 欄位，`setLight "red"`、`value`、`setValue`、`cycle`（英國順序：綠、黃、紅、紅黃）。
- **`DistanceSensor`**（HC-SR04）：`measure`（量一次）、`distance`（`samples` 次取中位數，限制在 `maxDistance`）、`value`、`inRange`、
  `waitForInRange`／`waitForOutOfRange`、`whenInRange`／`whenOutOfRange`（有回呼時在背景一直量）、`clearHandlers`。工具函式 `echoDistance`、`median`。
- **共用**：`OutputChannel`（PWM 或數位的一路輸出）、`openChannels`（中途失敗會放掉已申請的腳）、`runSteps`（背景步驟播放）。
- **模擬後端**：`MockBoard.onOutput`（輸出腳電位改變時呼叫的模擬電路）、`drive` 可指定事件時間戳；`MockBoard.addHCSR04` 是模擬的超音波模組，
  觸發腳變低時在回聲腳送出對應距離的脈衝（事件時間戳精確，前方沒東西時約 38 毫秒）。
- **範例**：`rgb`（顏色與漸變）、`traffic`（行人按鈕紅綠燈）、`distance`（倒車雷達：超音波 + LED 長條圖）。

## 取捨

- 測距用核心邊緣事件的時間戳量脈寬，不是在 Lean 裡忙等讀腳位，所以不受執行緒排程與 GC 影響；精度取決於核心的時間戳（微秒等級，約 0.2 mm）。
- `distance` 每次量 `samples` 次（預設 5 次，間隔 60 毫秒，約 0.3 秒）取中位數，排除偶發的錯誤回聲。gpiozero 是在背景不停量、取佇列的中位數；
  這裡只有設了回呼才在背景量，平常不占 CPU。要更快就把 `samples` 設成 1。
- 收不到回聲或太遠都回報 `maxDistance`（跟 gpiozero 一樣），要分辨的話用 `measure`，它會回傳 `none`。
- 範例的腳位避開了 I2C（2、3）與 SPI（7–11），這樣可以跟感測器一起接。gpiozero 文件裡的紅綠燈用 2、3、4，會跟 I2C 衝突。
- `TrafficLights` 的 `show` 在 Lean 是關鍵字，所以叫 `setLight`。

## 測試

`scripts/test.sh`：337 項通過（新增 86 項），連跑三次都通過。

- RGBLED：三隻腳的工作週期、`color`、`toggle`、顏色名稱與十六進位、單色設定、範圍檢查、閃兩次的開關紀錄、呼吸燈有中間亮度、
  `setColor` 會停止背景閃爍、關閉後放掉腳、共陽極反相；數位模式的電位、只能 0 或 1、不能漸變；腳位衝突時放掉已申請的腳；`Color.parse`。
- LEDBoard：各別與全部的 `on`／`off`／`toggle`、`setValue`、長度與索引檢查、跑馬燈每顆亮一次而且依序、`blink`、PWM 版本。
- LEDBarGraph：`levels` 的六種情況（數位、PWM、負值、全亮、全暗）、腳位電位、`litCount`、範圍檢查、PWM 初始值。
- TrafficLights：`setLight`、直接控制 `green`、錯誤的燈名、`cycle` 一輪的紀錄、衝突時放掉已申請的腳。
- DistanceSensor：脈寬換算（1 公尺來回 = 5826487 奈秒）、中位數；模擬模組 0.2 m 量得 0.2 m（誤差 < 1 µm）、太遠與沒東西回報 `maxDistance`、
  `waitForInRange`、逾時、離開範圍的回呼、沒接模組時 `measure` 回傳 `none`、參數檢查、回聲腳被占用時放掉觸發腳。

## 🔧 需要實機驗證

見 [hardware-test.md](hardware-test.md) 的 P6 段落：RGB 顏色正確、長條圖、紅綠燈按鈕、超音波距離與尺量的結果相符。
