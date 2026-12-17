# 變更紀錄

每一版對應 [doc/roadmap.md](doc/roadmap.md) 的一個階段，細節與取捨見各階段的 `doc/pN-*.md`。

## v1.0.0：發佈就緒（P9）

- 文件：[doc/api.md](doc/api.md) 涵蓋全部公開裝置與後端；README 整理成完整入門；本變更紀錄。
- 錯誤訊息一致：一律以 `leanpi: `（模擬後端 `leanpi(mock): `）開頭；C 層剩下的英文訊息改成中文；`leanpi` 指令不再重複印出前綴（新增 `errorText`）。
- `scripts/test.sh` 建置範例時不再讀標準輸入。
- [doc/hardware-test.md](doc/hardware-test.md) 開頭加上「仍需實機驗證」總表。

## v0.8.0：樹莓派安裝與專案範本（P8）

- `scripts/install-pi.sh`：安裝 elan＋Lean v4.37.0（lean-lang.org 不通時改從 GitHub 下載），檢查群組與 GPIO／I2C／SPI／PWM 設定；改系統要加旗標；`--dry-run`、`--with-nlake`。
- `scripts/new-project.sh`：建立依賴 leanpi 的新專案。
- `hwtest`：八步互動實機檢查，`--auto` 在模擬板上自動跑完。
- **不相容**：`DistanceSensor.whenInRange`／`whenOutOfRange` 改收 `IO Unit`（原本是 `Option (IO Unit)`），清除改用新的 `clearHandlers`。

## v0.7.0：命令列工具與板子資訊（P7）

- `leanpi` 指令：`info`、`pinout`、`get`、`set`、`watch`、`pwm`、`i2cdetect`、`version`。
- `BoardInfo.detect`、`Revision.decode`（新式與舊式代碼）、`Pinout`（BCM 與實體腳號互換）。

## v0.6.0：常用複合裝置（P6）

- `RGBLED`、`LEDBoard`（跑馬燈）、`LEDBarGraph`、`TrafficLights`。
- `DistanceSensor`（HC-SR04，用核心事件時間戳量回聲脈寬）。
- 模擬後端：輸出腳掛勾 `onOutput`、模擬 HC-SR04。

## v0.5.0：SPI 與類比輸入（P5）

- C 層 spidev；`SPIDevice`；MCP3004／3008／3204／3208（單端、差動）；`AnalogInputDevice`、`Potentiometer`。
- 模擬 SPI 裝置，逐位元模擬 MCP3xxx。

## v0.4.0：I2C 與 BME280／BMP280（P4）

- C 層 `/dev/i2c-N`（`I2C_RDWR`、探測）；`I2CBus`、`I2CDevice`；BME280／BMP280 驅動（Bosch 整數補償公式）。
- 模擬 I2C 裝置 `MockRegisters`、模擬 BME280。

## v0.3.0：PWM、伺服馬達與馬達（P3）

- 硬體 PWM（sysfs，含 Pi 5 RP1 的通道對應）與軟體 PWM。
- `PWMOutputDevice`、`PWMLED`、`TonalBuzzer`、`Servo`、`AngularServo`、`Motor`。

## v0.2.0：邊緣事件與回呼（P2）

- 核心邊緣偵測與時間戳；`whenPressed`／`whenReleased`／`whenHeld`、`holdTime`、`holdRepeat`、去彈跳。
- `MotionSensor`、`LineSensor`。

## v0.1.0：GPIO 數位輸出入（P1）

- C 層：Linux GPIO 字元裝置 v2（不需要 libgpiod，Pi 5 可用）。
- 後端介面 `Factory`、Linux 後端、模擬後端 `MockBoard`。
- `LED`、`Buzzer`、`Button`、`withLED`、`withButton`。
