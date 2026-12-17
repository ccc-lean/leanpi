# leanpi 路線圖

**使用說明見 [README.md](../README.md)。**

目標：讓 Lean 4 可以像 Python 的 [gpiozero](https://gpiozero.readthedocs.io/) 一樣，用幾行程式就控制樹莓派的 GPIO 與周邊（LED、按鈕、PWM、伺服馬達、I2C／SPI 感測器），而且型別幫你擋掉常見錯誤（例如把輸入腳當輸出用）。

## 原則

- **像 gpiozero 一樣好上手**：裝置名稱與方法沿用 gpiozero（`LED.on`、`Button.waitForPress`、`Servo.setAngle`……），初學者照 Python 教材就能寫。
- **直接用 Linux 核心介面，不依賴額外的 C 函式庫**：GPIO 用核心的 GPIO 字元裝置 v2 介面（`/dev/gpiochipN` 的 ioctl，libgpiod v2 底下用的就是它），PWM 用 sysfs（`/sys/class/pwm`），I2C 用 `/dev/i2c-N`，SPI 用 `/dev/spidevB.C`。只需要核心標頭檔，樹莓派 5 也能用（舊的 `/sys/class/gpio` 與 RPi.GPIO 在 Pi 5 上不能用）。
- **沒有硬體也能開發與測試**：每一層都有模擬後端（mock），範例與測試在一般電腦上就能跑。
- **資源一定會釋放**：每個裝置都有 `close`，也有 `withX` 包裝；忘了關的話，C 層的 finalizer 會關掉檔案描述子，程式結束時核心也會收回。
- **每個階段都要能驗證**：在這台雲端機器（x86_64、沒有樹莓派）能測的就附自動測試；只有真硬體能驗的，明確標記 🔧，列入 [hardware-test.md](hardware-test.md) 的實機檢查表。

## 基準與工作方式

- 工具鏈：`leanprover/lean4:v4.37.0`（與 ccc-lean 其他專案一致）。
- 目錄：工作副本 `~/work/leanpi`，同步到共用資料夾 `/mnt/project-files/leanpi`（git repo，之後推到 `ccc-lean/leanpi`）。
- 建置：`lake build`；測試：`scripts/test.sh`（建置＋`lake exe tests`＋用模擬後端跑全部範例）。
- commit：`vX.Y-by Claude Opus 5.5: …`，從 v0.1 起，每個階段一個小版號，每版一個 commit。
- 中途的取捨自己決定，寫進各階段的 `doc/pN-*.md`。

## 架構

```
裝置層   LED  Button  PWMLED  Servo  Motor  BME280  MCP3008 …   (LeanPi/Device/*)
           │      │       │       │                │       │
後端介面 Factory: output / input / pwm / i2c / spi              (LeanPi/Backend.lean)
           │                                   │
   Linux 後端（C 介面層 c/leanpi.c + sysfs）   模擬後端（Mock，記錄與注入訊號）
```

裝置只跟 `Factory` 介面打交道，所以同一支程式換成 `LEANPI_BACKEND=mock` 就能在沒有硬體的電腦上跑。

## P1 GPIO 數位輸出入＋模擬後端（v0.1）✓

完成，說明與測試見 [p1-gpio.md](p1-gpio.md)。等待改用核心事件留到 P2。

- C 介面層 `c/leanpi.c`：GPIO 字元裝置 v2（chip 資訊、申請一條線為輸入或輸出、讀寫值、偏壓、驅動方式），檔案描述子包成 Lean 的 external object（有 finalizer）。
- Lean 後端介面 `Factory`、`OutputLine`、`InputLine`；Linux 後端（自動找樹莓派的 GPIO chip）；模擬後端（可從測試注入外部訊號、記錄輸出歷史、同一腳不能重複申請）。
- 裝置：`DigitalOutputDevice`、`LED`、`Buzzer`（on/off/toggle/blink）、`DigitalInputDevice`、`Button`（isPressed、waitForPress、waitForRelease）。
- 範例 `blink`、`button`；測試 `lake exe tests`。
- 完成標準：x86_64 上編譯通過，測試通過，範例用模擬後端可執行；Linux 後端在沒有 `/dev/gpiochip*` 時給出清楚錯誤。🔧 實機：LED 會亮、按鈕讀得到。

## P2 邊緣事件與回呼（v0.2）✓

完成，見 [p2-events.md](p2-events.md)。

- 核心邊緣事件（上升／下降／兩者），事件帶核心時間戳（CLOCK_MONOTONIC，奈秒）。
- 去彈跳（核心的 debounce 屬性，`bounceTime`）。
- `whenPressed`、`whenReleased`、`whenHeld`（`holdTime`、`holdRepeat`）、`waitForPress (timeout)` 改用事件，不再輪詢。
- `MotionSensor`（PIR）、`LineSensor`。
- 完成標準：模擬後端注入事件，測試回呼次數、順序、時間戳、hold；🔧 實機：按鈕回呼、去彈跳效果。

## P3 PWM、伺服馬達、馬達（v0.3）✓

完成，見 [p3-pwm.md](p3-pwm.md)。硬體 PWM 預設只用在 GPIO18／19（`LEANPI_PWM_PINS` 可改）。

- 硬體 PWM（sysfs `/sys/class/pwm/pwmchipN`），樹莓派各型號 GPIO 與 PWM 通道對照；軟體 PWM（背景工作切換 GPIO）作為退路。
- `PWMOutputDevice`、`PWMLED`（brightness、pulse、blink 漸變）、`TonalBuzzer`、`Servo`、`AngularServo`、`Motor`（兩腳 H 橋，速度用 PWM）。
- 完成標準：sysfs 後端對「假的 sysfs 目錄」測試寫入的 period／duty_cycle／enable；Servo 角度與脈寬換算測試；軟體 PWM 用模擬後端量工作週期；🔧 實機：LED 亮度、伺服角度、硬體 PWM overlay 設定。

## P4 I2C 與 BME280/BMP280 感測器（v0.4）✓

完成，見 [p4-i2c.md](p4-i2c.md)。氣壓的整數版結果是 100653.25 Pa（Q24.8 = 25767233，另以獨立的 Python 實作驗證），與資料手冊浮點版的 100653.27 Pa 相差 0.02 Pa。

- C 介面層：`/dev/i2c-N`、`I2C_RDWR`（寫後重複啟動讀）、位址探測。
- `I2CBus`／`I2CDevice`（SMBus 風格的讀寫暫存器）、`scan`。
- 驅動：`BME280`／`BMP280`（溫度、氣壓、濕度，Bosch 整數補償公式）。
- 模擬 I2C 裝置（暫存器表），含模擬 BME280。
- 完成標準：以 Bosch 資料手冊的範例校正值驗證溫度 25.08 °C、氣壓 100653.27 Pa；整數版與浮點版濕度公式互相驗證；不存在的匯流排錯誤清楚；🔧 實機：讀到合理的溫溼度。

## P5 SPI 與 MCP3008 類比輸入（v0.5）✓

完成，見 [p5-spi.md](p5-spi.md)。模擬的 MCP3xxx 照資料手冊逐位元模擬（起始位元、null bit、高阻抗位元），另加 MCP3004／MCP3204。

- C 介面層：`/dev/spidevB.C`（模式、位元數、速度、全雙工傳輸）。
- `SPIDevice`；驅動 `MCP3008`（8 通道 10 位元 ADC）、`MCP3208`（12 位元）；`AnalogInputDevice`、`Potentiometer`。
- 模擬 SPI 裝置（回呼），含模擬 MCP3008。
- 完成標準：傳送位元組與解碼測試；🔧 實機：轉可變電阻讀值變化。

## P6 常用複合裝置（v0.6）✓

完成，見 [p6-composite.md](p6-composite.md)。另加 `LEDBoard.chase`、`TrafficLights.cycle`、`RGBLED.setColorName`；紅綠燈的 `show` 因為是 Lean 關鍵字改叫 `setLight`。

- `RGBLED`（PWM 三色）、`LEDBoard`、`LEDBarGraph`、`TrafficLights`、`DistanceSensor`（HC-SR04，用事件時間戳量脈寬）。
- 完成標準：模擬後端測試各裝置的腳位狀態；距離換算測試；🔧 實機：超音波測距。

## P7 命令列工具與板子資訊（v0.7）✓

完成，見 [p7-cli.md](p7-cli.md)。另加 Revision 代碼解讀（SoC、記憶體、製造商）與 `BOARD11` 實體腳號寫法。

- `leanpi` 指令：`info`（型號、GPIO chip）、`pinout`、`get`、`set`、`watch`（印出邊緣事件）、`pwm`、`i2cdetect`。
- 從 `/proc/device-tree/model` 讀型號；GPIO chip 自動偵測（Pi 5 的 `pinctrl-rp1`、Pi 4 的 `pinctrl-bcm2711`、更早的 `pinctrl-bcm2835`），可用 `LEANPI_GPIOCHIP` 指定。
- 完成標準：用模擬後端與假的 device-tree／sysfs 目錄測試各指令輸出；🔧 實機：各型號偵測正確。

## P8 樹莓派安裝與專案範本（v0.8）✓

- `scripts/install-pi.sh`：在 64 位元 Raspberry Pi OS 安裝 elan＋Lean v4.37.0（lean-lang.org 連不上時改從 GitHub 下載），選用 nlake；檢查並提示 `gpio`／`i2c`／`spi` 群組、啟用 I2C/SPI 的方法（加旗標才改系統設定）。
- `scripts/new-project.sh`：建立一個依賴 leanpi 的新專案（含 blink 範例）。
- `hwtest`：實機互動檢查程式，照 [hardware-test.md](hardware-test.md) 一步一步驗證。
- 完成標準：腳本在這台機器以 `--dry-run` 跑過、`shellcheck`（若有）無錯；C 介面層以 aarch64 目標編譯通過（若工具可取得）；新專案範本可建置。🔧 實機：在真的樹莓派上跑一次安裝腳本與 `hwtest`。

## P9 發佈就緒（v1.0）✓

- 完整 README、API 文件 `doc/api.md`、CHANGELOG、實機檢查表。
- 錯誤訊息一致（腳位被占用、權限不足、介面未啟用都有提示）。
- 完成標準：所有測試與範例通過；文件涵蓋所有公開裝置；列出仍需實機驗證的項目。
