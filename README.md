# leanpi：像 Python gpiozero 一樣用 Lean 4 控制樹莓派

```lean
import LeanPi
open LeanPi

def main : IO Unit := do
  let led ← LED.new 17
  let btn ← Button.new 2
  btn.waitForPress
  led.blink (onTime := 0.5) (offTime := 0.5) (n := some 3) (background := false)
```

- 裝置名稱與方法沿用 [gpiozero](https://gpiozero.readthedocs.io/)：`LED`、`Button`、`Buzzer`……
- 直接用 Linux 核心的 GPIO 字元裝置（`/dev/gpiochipN`），不需要 libgpiod，**樹莓派 5 也能用**。
- 型別擋掉常見錯誤：輸入腳拿不到寫入函式；同一隻腳被申請兩次會清楚報錯。
- 沒有樹莓派也能開發：設 `LEANPI_BACKEND=mock` 就換成模擬後端。

目前版本 v1.0。完整 API 見 [doc/api.md](doc/api.md)，變更紀錄見 [CHANGELOG.md](CHANGELOG.md)，開發過程見 [doc/roadmap.md](doc/roadmap.md)。

## 在樹莓派上安裝（64 位元 Raspberry Pi OS）

```bash
git clone https://github.com/ccc-lean/leanpi
cd leanpi
scripts/install-pi.sh --all     # 安裝 Lean v4.37.0，加入 gpio／i2c／spi 群組，啟用 I2C、SPI、硬體 PWM
source ~/.profile               # 讓這個終端機找到 lake
```

- 只打 `scripts/install-pi.sh` 時，只在家目錄裝 Lean（不用 sudo），系統設定只檢查、不改動，缺什麼會告訴你要加哪個旗標。
- 加了群組或改了 `config.txt` 要登出再登入、或重開機才生效。
- 想先看會做什麼：`scripts/install-pi.sh --all --dry-run`。要 nlake 加 `--with-nlake`。
- 需要 64 位元系統（`uname -m` 印 `aarch64`）；32 位元的 Raspberry Pi OS 沒有官方 Lean 可用。

裝好後，照 [doc/hardware-test.md](doc/hardware-test.md) 接線，用 `lake exe hwtest` 一步一步檢查 LED、按鈕、PWM、伺服馬達、I2C、SPI、超音波測距（`lake exe hwtest --list` 看全部步驟，`lake exe hwtest led button` 只跑其中幾步）。

### 開一個自己的專案

```bash
scripts/new-project.sh blinky ~/blinky    # 在 ~/blinky 建立依賴 leanpi 的專案
cd ~/blinky && lake exe blinky            # LED 接 GPIO17、按鈕接 GPIO2：按一下切換，按住兩秒結束
```

產生的 `lakefile.lean` 用本機路徑 `require leanpi`；leanpi 放上 GitHub 後可以改用 `--git https://github.com/ccc-lean/leanpi`。

## 接線與範例

腳位一律用 **BCM 編號**（排針旁印的 GPIOxx），不是實體腳號。

| 範例 | 接線 | 執行 |
|---|---|---|
| `blink` | GPIO17 → 330Ω → LED → GND | `lake exe blink` |
| `button` | 按鈕接 GPIO2 與 GND；LED 同上 | `lake exe button` |
| `callbacks` | 同上；短按切換 LED，按住一秒結束 | `lake exe callbacks` |
| `pulse` | LED 接 GPIO18（呼吸燈） | `lake exe pulse` |
| `servo` | 伺服馬達訊號線接 GPIO19，紅線 5V，棕線 GND | `lake exe servo` |
| `melody` | 無源蜂鳴器接 GPIO13 與 GND | `lake exe melody` |
| `weather` | BME280／BMP280：SDA → GPIO2、SCL → GPIO3、3.3V、GND | `lake exe weather` |
| `dimmer` | MCP3008 接 SPI0（CE0），可變電阻接 CH0，LED 接 GPIO18 | `lake exe dimmer` |
| `rgb` | 三色 LED：R → GPIO16、G → GPIO20、B → GPIO21，共用腳接 GND | `lake exe rgb` |
| `traffic` | 紅 → GPIO22、黃 → GPIO27、綠 → GPIO17；按鈕接 GPIO26 與 GND | `lake exe traffic` |
| `distance` | HC-SR04：TRIG → GPIO23、ECHO → 分壓 → GPIO24；LED 長條圖接 GPIO5、6、13、19、26 | `lake exe distance` |

沒有樹莓派時：

```bash
LEANPI_BACKEND=mock lake exe blink
```

## 命令列工具

```bash
lake exe leanpi info              # 型號、GPIO chip、I2C／SPI／PWM 裝置
lake exe leanpi pinout            # 排針腳位圖
lake exe leanpi get 17 --pull up  # 讀一隻腳
lake exe leanpi set 17 1 2        # GPIO17 設成 1，保持 2 秒
lake exe leanpi watch 2 --pull up # 印出邊緣事件
lake exe leanpi pwm 18 25%        # PWM
lake exe leanpi i2cdetect         # 掃描 I2C
```

腳位可以寫 `17`、`GPIO17` 或 `BOARD11`（實體腳號）。

## 裝置一覽

每個方法的參數與預設值見 [doc/api.md](doc/api.md)。

| 裝置 | 主要方法 |
|---|---|
| `DigitalOutputDevice` | `on`、`off`、`toggle`、`value`、`blink`、`close` |
| `LED` | 同上，加 `isLit` |
| `Buzzer` | 同上，加 `beep` |
| `DigitalInputDevice` | `value`、`waitForActive`、`waitForInactive`（加 `For` 可設逾時秒數）、`whenActivated`、`whenDeactivated`、`whenHeld`、`activeTime`、`close` |
| `Button` | `isPressed`、`waitForPress`、`waitForPressFor 5.0`、`whenPressed`、`whenReleased`、`whenHeld`、`heldTime`；建構子可設 `bounceTime`、`holdTime`、`holdRepeat` |
| `MotionSensor` | `motionDetected`、`waitForMotion`、`whenMotion`、`whenNoMotion` |
| `LineSensor` | `lineDetected`、`waitForLine`、`whenLine`、`whenNoLine` |
| `PWMOutputDevice`、`PWMLED` | `setValue 0.3`／`setBrightness`、`on`、`off`、`blink`（可漸變）、`pulse`、`setFrequency`、`isHardware` |
| `TonalBuzzer` | `play`、`playNote "C4"`、`stop`、`playMelody` |
| `Servo` | `setValue (some 0.5)`、`min`、`mid`、`max`、`detach` |
| `AngularServo` | `setAngle 45`、`angle` |
| `Motor` | `forward 0.5`、`backward`、`stop`、`reverse`、`value` |
| `I2CBus` | `scan` |
| `I2CDevice` | `readRegister`、`readRegisters`、`writeRegister`、`writeRead`、`readU16` |
| `BME280.new` | `read`（溫度 °C、氣壓 hPa、濕度 %）、`temperature`、`pressure`、`humidity`；BMP280 自動辨識 |
| `SPIDevice` | `transfer`、`transferList`、`write`、`read` |
| `MCP3008`、`MCP3004`、`MCP3208`、`MCP3204` | `rawValue`、`value`（0.0–1.0）、`voltage`、`toAnalog`；可設 `differential` |
| `AnalogInputDevice`、`Potentiometer` | `value`、`voltage`、`readAverage`、`isActive`、`waitFor` |
| `RGBLED` | `setColor (1, 0.5, 0)`、`setColorName "orange"`、`color`、`on`、`off`、`toggle`、`blink`、`pulse` |
| `LEDBoard` | `on [0, 2]`、`off`、`toggle`、`setValue`、`value`、`blink`、`chase` |
| `LEDBarGraph` | `setValue 0.6`（−1.0–1.0）、`value`、`litCount` |
| `TrafficLights` | `red`、`amber`、`green`（各是 `LED`）、`setLight "red"`、`cycle` |
| `DistanceSensor` | `distance`（公尺）、`measure`、`value`、`inRange`、`waitForInRange`、`whenInRange`、`whenOutOfRange`、`clearHandlers` |

回呼（`whenPressed` 等）在裝置自己的背景執行緒執行；回呼出錯只會印出，不會停掉事件處理。

每個裝置的建構子都可以加 `(factory := some f)` 指定後端；不給就用預設後端。用完記得 `close`，或用 `withLED`、`withButton`。

## 環境變數

| 變數 | 作用 |
|---|---|
| `LEANPI_BACKEND` | `linux`（預設）或 `mock` |
| `LEANPI_GPIOCHIP` | 指定 GPIO chip，例如 `/dev/gpiochip4`（預設自動偵測樹莓派的主 GPIO 控制器） |
| `LEANPI_MOCK_VERBOSE` | 設成 `0` 時模擬板不印出輸出變化 |
| `LEANPI_PWM` | 設成 `software` 時全部用軟體 PWM |
| `LEANPI_PWM_PINS` | 用硬體 PWM 的腳，預設 `18,19` |
| `LEANPI_PWMCHIP` | 指定 pwmchip，例如 `/sys/class/pwm/pwmchip2` |

## I2C

樹莓派的 I2C 在 GPIO2（SDA）、GPIO3（SCL），先啟用：

```bash
sudo raspi-config nonint do_i2c 0
```

```lean
let s ← BME280.new (address := 0x76)
let r ← s.read
IO.println s!"{fmtFloat r.temperature} °C"
```

## SPI 與類比輸入

樹莓派沒有類比輸入，要接 SPI 的 ADC（例如 MCP3008）。SPI0：MOSI = GPIO10、MISO = GPIO9、SCLK = GPIO11，CE0 = GPIO8、CE1 = GPIO7。先啟用：

```bash
sudo raspi-config nonint do_spi 0
```

```lean
let pot ← Potentiometer.new (channel := 0)   -- MCP3008 接在 CE0
IO.println s!"{fmtFloat (← pot.voltage)} V"
```

## PWM

GPIO18、GPIO19 可以用硬體 PWM（時序準，伺服馬達請用這兩隻）：在 `/boot/firmware/config.txt` 加

```
dtoverlay=pwm-2chan
```

重開機即可。沒有這行，或用其他腳時，leanpi 會自動改用軟體 PWM（LED 調光、蜂鳴器夠用）。

## 開發與測試

```bash
scripts/test.sh     # 建置、單元測試（模擬後端）、用模擬後端跑全部範例與 hwtest --auto
```

在一般電腦上能測的都有自動測試；只有實機能驗證的項目列在 [doc/hardware-test.md](doc/hardware-test.md)（開頭有總表）。

目錄：

| 路徑 | 內容 |
|---|---|
| `c/leanpi.c` | C 介面層：GPIO 字元裝置、I2C、SPI 的 ioctl |
| `LeanPi/` | 函式庫：後端（`Backend/`）、裝置（`Device/`）、板子資訊、命令列工具 |
| `cli/` | `leanpi` 指令與 `hwtest` |
| `examples/` | 範例程式 |
| `tests/` | 單元測試（用模擬後端與假的系統目錄） |
| `scripts/` | 測試、樹莓派安裝、新專案範本 |
| `doc/` | 路線圖、各階段說明、API、實機檢查表 |

## 授權

以 MIT 授權釋出，詳見 [LICENSE](LICENSE)。
