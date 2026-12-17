# leanpi API 參考（v1.0）

所有名稱都在 `namespace LeanPi` 裡，`import LeanPi` 後 `open LeanPi` 即可使用。命令列工具的實作在 `LeanPi.CLI`，要另外 `import LeanPi.CLI`。

## 共通規則

- **腳位**一律用 BCM 編號（排針旁印的 GPIOxx）。實體腳號要換的話用 `Pinout.physicalToBCM`。
- **建構子**都叫 `X.new`，回傳 `IO X`。每個建構子最後都可以加 `(factory := some f)` 指定後端；不給就用 `defaultFactory`。
- **釋放**：每個裝置都有 `close`。關閉後再呼叫其他方法會丟出「已經關閉」的錯誤。`withLED`、`withButton` 會自動關閉。
- **值的範圍**：數位裝置是 `Bool`；PWM 裝置是 `Float` 0.0–1.0；伺服馬達與馬達是 −1.0–1.0；類比輸入是 0.0–1.0。
- **時間**一律是秒（`Float`）。`n : Option Nat` 表示次數，`none` 是一直重複。
- **背景執行**：`blink`、`pulse`、`chase` 等預設 `background := true`，立刻回傳並在背景跑；呼叫 `on`、`off`、`setValue` 或 `close` 會停止。`background := false` 時跑完才回傳（`n` 不能是 `none`，否則不會回傳）。
- **錯誤**：都是 `IO.userError`，訊息以 `leanpi: `（模擬後端是 `leanpi(mock): `）開頭，常見問題附中文提示：權限不足、腳位被占用、I2C／SPI 沒啟用、裝置沒回應。`errorText e` 把任何錯誤整理成這個格式。

## 數位輸出

### `DigitalOutputDevice`、`LED`、`Buzzer`

```lean
DigitalOutputDevice.new (pin : Nat) (activeHigh := true) (initialValue := false)
LED.new    (pin : Nat) (activeHigh := true) (initialValue := false)
Buzzer.new (pin : Nat) (activeHigh := true) (initialValue := false)
```

| 方法 | 說明 |
|---|---|
| `on`、`off`、`toggle` | 開、關、反轉（會停掉背景閃爍） |
| `setValue (v : Bool)`、`value`、`isActive` | 設定、讀取目前狀態（邏輯值，已考慮 `activeHigh`） |
| `blink (onTime := 1) (offTime := 1) (n := none) (background := true)` | 閃爍 |
| `pin` | 腳位編號 |
| `close` | 關掉並釋放腳位 |
| `LED.isLit` | 同 `value` |
| `Buzzer.beep (onTime := 1) (offTime := 1) (n := none) (background := true)` | 同 `blink` |

`withLED pin (fun led => …)`：建立、執行、一定關閉。

## 數位輸入

### `DigitalInputDevice`、`Button`、`MotionSensor`、`LineSensor`

```lean
Button.new (pin : Nat) (pullUp : Option Bool := some true) (activeState : Option Bool := none)
    (bounceTime : Option Float := none) (holdTime := 1.0) (holdRepeat := false)
MotionSensor.new (pin) (pullUp := some false) …    -- 其餘參數同上
LineSensor.new   (pin) (pullUp := some false) …
DigitalInputDevice.new (pin) (pullUp := some false) …
```

- `pullUp := some true` 開內建上拉（按鈕接 GPIO 與 GND），`some false` 開下拉，`none` 不開；`none` 時必須給 `activeState`（高電位算「作用中」就給 `some true`）。
- `bounceTime` 是去彈跳時間（秒），交給核心處理。
- 輸入腳一律開邊緣偵測，事件帶核心時間戳，由裝置自己的背景執行緒處理，所以短按不會漏掉。

| 方法 | 說明 |
|---|---|
| `value`、`isActive` | 目前是否作用中 |
| `waitForActive`、`waitForInactive` | 一直等 |
| `waitForActiveFor s`、`waitForInactiveFor s` | 最多等 `s` 秒，等到回傳 `true` |
| `whenActivated act`、`whenDeactivated act`、`whenHeld act` | 設定回呼（`act : IO Unit`），在背景執行緒執行；出錯只印出 |
| `clearHandlers` | 清掉全部回呼 |
| `setHoldTime s`、`setHoldRepeat b`、`isHeld` | 按住判定；`holdRepeat` 時每 `holdTime` 秒再呼叫一次 `whenHeld` |
| `activeTime`、`inactiveTime` | 已經作用中（不作用）多久；狀態不符時是 `none` |
| `eventState` | 事件計數與時間戳（`InputState`） |
| `pin`、`close` | |

各裝置的別名：

| 裝置 | 別名 |
|---|---|
| `Button` | `isPressed`、`waitForPress`、`waitForRelease`、`waitForPressFor`、`waitForReleaseFor`、`whenPressed`、`whenReleased`、`heldTime` |
| `MotionSensor` | `motionDetected`、`waitForMotion`、`waitForNoMotion`、`whenMotion`、`whenNoMotion` |
| `LineSensor` | `lineDetected`、`waitForLine`、`waitForNoLine`、`whenLine`、`whenNoLine` |

`withButton pin (fun b => …)`：建立、執行、一定關閉。

## PWM 輸出

預設只有 GPIO18、19 用硬體 PWM（需要 `dtoverlay=pwm-2chan`，沒有就自動改用軟體 PWM），其他腳用軟體 PWM。環境變數 `LEANPI_PWM`、`LEANPI_PWM_PINS`、`LEANPI_PWMCHIP` 可以調整，見 README。

### `PWMOutputDevice`、`PWMLED`

```lean
PWMOutputDevice.new (pin : Nat) (activeHigh := true) (initialValue := 0.0) (frequency := 100.0)
PWMLED.new          (pin : Nat) (activeHigh := true) (initialValue := 0.0) (frequency := 100.0)
```

| 方法 | 說明 |
|---|---|
| `setValue v`、`value`、`on`、`off`、`toggle`、`isActive` | 工作週期 0.0–1.0 |
| `frequency`、`setFrequency f` | 頻率（Hz） |
| `blink (onTime := 1) (offTime := 1) (fadeInTime := 0) (fadeOutTime := 0) (n := none) (background := true)` | 可漸變的閃爍 |
| `pulse (fadeInTime := 1) (fadeOutTime := 1) (n := none) (background := true)` | 呼吸燈 |
| `isHardware` | 是不是硬體 PWM |
| `PWMLED.brightness`、`setBrightness`、`isLit` | 別名 |

### `TonalBuzzer`、`Tone`

```lean
TonalBuzzer.new (pin : Nat)
```

| 名稱 | 說明 |
|---|---|
| `play (t : Tone)`、`playNote "A4"`、`stop`、`tone` | 發出、停止、目前的音 |
| `playMelody [("C4", 0.5), ("", 0.25), …]` | 依序演奏，`""` 是休止，跑完才回傳 |
| `Tone.note "C#5"`、`Tone.midi 69`、`Tone.noteToMidi "Bb3"` | 音名（可用 `#`、`♯`、`b`、`♭`，可有負八度）與 MIDI 編號換算 |

### `Servo`、`AngularServo`

```lean
Servo.new (pin : Nat) (initialValue : Option Float := some 0) (minPulseWidth := 0.001)
    (maxPulseWidth := 0.002) (frameWidth := 0.02)
AngularServo.new (pin : Nat) (initialAngle : Option Float := some 0) (minAngle := -90.0) (maxAngle := 90.0)
    (minPulseWidth := 0.001) (maxPulseWidth := 0.002) (frameWidth := 0.02)
```

| 方法 | 說明 |
|---|---|
| `setValue (some v)`、`value` | 位置 −1.0–1.0；`none` 表示脫離（不送脈衝） |
| `min`、`mid`、`max`、`detach` | |
| `pulseWidth` | 目前脈寬（秒） |
| `AngularServo.setAngle a`、`angle` | 用角度控制 |
| `ServoConfig.pulseWidth`、`dutyCycle`、`valueOfDuty` | 純函式換算 |

### `Motor`

```lean
Motor.new (forward backward : Nat) (frequency := 100.0)
```

`forward (speed := 1)`、`backward (speed := 1)`、`stop`、`reverse`、`setValue v`（−1.0–1.0）、`value`、`isActive`、`close`。接 L298N、DRV8833 這類 H 橋的兩個輸入腳。

## 複合裝置

### `RGBLED`

```lean
RGBLED.new (red green blue : Nat) (activeHigh := true) (initialColor : Color := (0, 0, 0)) (pwm := true)
```

共陰極 `activeHigh := true`，共陽極 `false`。`pwm := false` 時每個顏色只能 0 或 1。

| 方法 | 說明 |
|---|---|
| `setColor (r, g, b)`、`color` | 各 0.0–1.0 |
| `setColorName "orange"` | 顏色名稱或 `#ff8000`（`Color.parse`） |
| `setRed`、`setGreen`、`setBlue` | 只改一個顏色 |
| `on`（白）、`off`、`toggle`、`isLit` | |
| `blink (onTime) (offTime) (fadeInTime) (fadeOutTime) (onColor := (1,1,1)) (offColor := (0,0,0)) (n) (background)` | 漸變需要 `pwm := true` |
| `pulse (fadeInTime) (fadeOutTime) (onColor) (offColor) (n) (background)` | |

`Color` 是 `Float × Float × Float`，有 `Color.lerp`、`Color.ofHex`、`Color.named`、`Color.parse`。

### `LEDBoard`、`LEDBarGraph`

```lean
LEDBoard.new    (pins : List Nat) (pwm := false) (activeHigh := true) (initialValue := 0.0)
LEDBarGraph.new (pins : List Nat) (pwm := false) (activeHigh := true) (initialValue := 0.0)
```

| 方法 | 說明 |
|---|---|
| `LEDBoard.on [0, 2]`、`off`、`toggle` | 不給索引就是全部 |
| `setValue [1, 0, 0.5]`、`value`、`get i`、`isLit` | 每顆的值 |
| `blink …`、`chase (interval := 0.2) (n) (background)` | 一起閃、跑馬燈 |
| `size`、`pins` | |
| `LEDBarGraph.setValue v`、`value` | −1.0–1.0，負值從另一端亮起；`pwm := true` 時最後一顆亮一部分 |
| `LEDBarGraph.litCount` | 亮了幾顆（可有小數） |

### `TrafficLights`

```lean
TrafficLights.new (red amber green : Nat) (activeHigh := true)
```

`red`、`amber`（`yellow`）、`green` 各是 `LED`；`setLight "red"`、`setValue (r, a, g)`、`value`、`on`、`off`、`cycle (greenTime) (amberTime) (redTime) (redAmberTime)`、`close`。

### `DistanceSensor`（HC-SR04）

```lean
DistanceSensor.new (echo trigger : Nat) (maxDistance := 1.0) (thresholdDistance := 0.3) (samples := 5)
    (measureInterval := 0.06) (speedOfSound := 343.26)
```

ECHO 是 5V，**一定要用電阻分壓**再接到 GPIO（例如 1kΩ／2kΩ）。

| 方法 | 說明 |
|---|---|
| `distance` | 公尺，量 `samples` 次取中位數，最大是 `maxDistance` |
| `measure` | 量一次，沒有回聲時 `none` |
| `value` | `distance / maxDistance`（0.0–1.0） |
| `inRange` | 距離小於 `thresholdDistance` |
| `waitForInRange (timeout)`、`waitForOutOfRange (timeout)` | |
| `whenInRange act`、`whenOutOfRange act`、`clearHandlers` | 背景執行緒每 `measureInterval` 秒量一次 |

純函式：`echoDistance widthNs`、`median`。

## I2C

先啟用：`sudo raspi-config nonint do_i2c 0`。樹莓派的 I2C1 在 GPIO2（SDA）、GPIO3（SCL）。

### `I2CBus`

`I2CBus.open (bus := 1)`、`scan (first := 0x08) (last := 0x77)`（回傳有回應的位址）、`close`。

### `I2CDevice`

```lean
I2CDevice.new (address : Nat) (bus := 1)
```

| 方法 | 說明 |
|---|---|
| `writeBytes bs`、`readBytes n`、`writeRead bs n` | 原始傳輸；`writeRead` 寫完以重複啟動讀 |
| `readRegister r`、`readRegisters r n` | 暫存器讀取 |
| `writeRegister r v`、`writeRegisters r [..]` | 暫存器寫入 |
| `readU16 r (bigEndian := false)` | 16 位元暫存器 |

工具：`u16le`、`s16le`、`s8`、`hex2`、`hexBytes`。

### `BME280`（BME280／BMP280）

```lean
BME280.new (bus := 1) (address := 0x76) (oversampling := 1)   -- 回傳 BME280Sensor
```

自動辨識 BME280（有濕度）與 BMP280（沒有濕度）。`read` 回傳 `BME280Reading`（`temperature` °C、`pressure` hPa、`humidity : Option Float` %）；
`temperature`、`pressure`、`humidity`、`chip`、`close`；`BME280Sensor.altitudeOf pressure (seaLevel := 1013.25)` 估海拔（公尺）。

## SPI 與類比輸入

先啟用：`sudo raspi-config nonint do_spi 0`。SPI0 的 CE0 是 `device := 0`、CE1 是 `device := 1`。

### `SPIDevice`

```lean
SPIDevice.new (bus := 0) (device := 0) (mode := 0) (speedHz := 1_000_000) (bitsPerWord := 8)
```

`transfer (tx : ByteArray)`（全雙工，回傳等長的接收資料，一次最多 4096 位元組）、`transferList`、`write`、`read n (fill := 0)`、`bus`、`device`、`config`、`close`。

### `MCP3xxx`、`MCP3008`、`MCP3004`、`MCP3208`、`MCP3204`

```lean
MCP3008.new (channel := 0) (differential := false) (bus := 0) (device := 0) (vref := 3.3) (speedHz := 1_000_000)
MCP3xxx.new (chip : MCPChip) (channel := 0) …
```

`rawValue`（10 位元 0–1023、12 位元 0–4095）、`value`（0.0–1.0）、`voltage`、`maxRaw`、`close`、`toAnalog (threshold := 0.5)`。`differential := true` 時讀兩個通道的差（見資料手冊的通道配對）。

### `AnalogInputDevice`、`Potentiometer`

`Potentiometer.new (channel := 0) (chip := .mcp3008) (bus := 0) (device := 0) (vref := 3.3)`。

`AnalogInputDevice` 的方法：`rawValue`、`value`、`voltage`、`readAverage (samples := 8)`、`isActive`（超過 `threshold`）、`waitFor (above := true) (timeout) (interval := 0.01)`、`close`。
任何類比來源都可以自己填 `readRaw`、`maxRaw`、`vref` 做成 `AnalogInputDevice`。

## 板子資訊

| 名稱 | 說明 |
|---|---|
| `BoardInfo.detect (root := "/")` | 讀 device-tree 型號與 `/proc/cpuinfo` 的 Revision |
| `BoardInfo.model`、`revision`、`isRaspberryPi`、`isPi5`、`headerPins` | |
| `Revision.decode "d04170"` | 型號、SoC、記憶體、製造商、版次、排針數（新式與舊式代碼） |
| `Pinout.header`、`kindOf`、`physicalToBCM`、`bcmToPhysical`、`label`、`text` | 40 針排針 |
| `pinoutText b` | 型號加排針圖（`leanpi pinout` 的輸出） |

## 後端

| 名稱 | 說明 |
|---|---|
| `Factory` | 後端介面：`output`、`input`、`pwm`、`i2c`、`spi`，加上 `name` |
| `defaultFactory` | 第一次呼叫時看 `LEANPI_BACKEND`（`linux` 預設、`mock`） |
| `setDefaultFactory f` | 換掉預設後端 |
| `Linux.factory` | 真的硬體（GPIO 字元裝置、sysfs PWM、`/dev/i2c-N`、`/dev/spidevB.C`）；`LEANPI_GPIOCHIP` 指定 GPIO chip |
| `mockBoard` | 全域模擬板（`LEANPI_BACKEND=mock` 時用的就是它） |

### `MockBoard`（模擬後端）

```lean
let b ← MockBoard.new (numPins := 28) (verbose := false)
let led ← LED.new 17 (factory := some b.factory)
```

| 方法 | 說明 |
|---|---|
| `level pin`、`history pin`、`clearHistory pin` | 讀輸出電位與變化紀錄（時間戳奈秒） |
| `pwmState pin`、`pwmHistory pin` | PWM 的（頻率、工作週期） |
| `isClaimed pin` | 腳位是否被占用 |
| `drive pin (some true/false | none) (timestampNs)` | 從外面驅動輸入腳（`none` 表示放開，回到偏壓） |
| `press pin`、`release pin` | 模擬接 GND 的按鈕 |
| `onOutput pin h` | 輸出腳變化時呼叫 `h`（做模擬電路） |
| `addI2C bus addr dev`、`removeI2C`、`MockRegisters.new` | 模擬 I2C 裝置 |
| `addSPI bus device dev`、`removeSPI` | 模擬 SPI 裝置 |
| `addBME280`、`addMCP3008`、`addMCP3xxx`、`addHCSR04 trigger echo (distance)` | 現成的模擬感測器 |

## 工具函式

`sleep s`、`monotonic`、`fmtFloat x (digits := 2)`、`hex2`、`hexBytes`、`parseFloat?`、`secondsToNs`、`clampF`、`version`、`errorText`；
`Background`（`new`、`start`、`stop`、`join`）與 `sleepWhile`：裝置內部用的背景工作，自己寫裝置時可以用。

## 命令列工具 `leanpi`

`info`、`pinout`、`get PIN [--pull up|down|none]`、`set PIN 0|1 [秒數]`、`watch PIN [--pull …] [--count N] [--timeout 秒] [--debounce 毫秒]`、
`pwm PIN 工作週期 [--freq Hz] [秒數]`、`i2cdetect [匯流排]`、`help`、`version`。腳位可寫 `17`、`GPIO17` 或 `BOARD11`。
結束碼：成功 0、錯誤 1、不認得的指令 2。程式裡可以呼叫 `LeanPi.CLI.run env args`。

## 實機檢查程式 `hwtest`

`lake exe hwtest [步驟…]`、`--list`、`--auto`（只能配合 `LEANPI_BACKEND=mock`）。步驟：`info`、`led`、`button`、`pwm`、`servo`、`i2c`、`spi`、`distance`。有失敗時結束碼 1。
