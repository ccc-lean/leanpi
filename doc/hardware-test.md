# 實機檢查表

這些項目在雲端機器（x86_64、沒有樹莓派）無法驗證，需要在樹莓派上跑。
接線都用 BCM 編號（排針旁印的 GPIOxx），LED 一定要串 220–330Ω 電阻。

## 仍需實機驗證（v1.0 總表）

v1.0 的所有程式都在模擬後端與假的 sysfs／device-tree 目錄上測過，C 介面層也以 aarch64 交叉編譯過，但下面這些只有真的樹莓派才能確認：

| 項目 | 怎麼驗證 | 對應章節 |
|---|---|---|
| 安裝腳本在乾淨的 Raspberry Pi OS 上裝得起來 | `scripts/install-pi.sh --all` | P8 |
| GPIO chip 自動偵測（Pi 5 的 `pinctrl-rp1`、Pi 4 的 `pinctrl-bcm2711`） | `lake exe leanpi info`、`lake exe blink` | P1、P7 |
| 輸出、輸入、內建上拉、核心去彈跳、事件時間戳 | `lake exe hwtest led button`、`leanpi watch` | P1、P2 |
| 硬體 PWM（sysfs 權限、Pi 5 的通道對應）、軟體 PWM 亮度平滑 | `lake exe hwtest pwm servo`、`lake exe pulse` | P3 |
| I2C 傳輸與 BME280／BMP280 讀值 | `lake exe hwtest i2c`、`leanpi i2cdetect` | P4 |
| SPI 傳輸與 MCP3008 讀值 | `lake exe hwtest spi` | P5 |
| HC-SR04 距離準確度 | `lake exe hwtest distance` | P6 |
| 各型號的 Revision 解讀與排針圖 | `lake exe leanpi info`、`pinout` | P7 |
| 權限不足、腳位被占用、介面沒啟用時的錯誤提示 | 故意不加群組、同一隻腳開兩次、關掉 I2C 再跑 | 各章 |

最快的方式：裝好後照 `lake exe hwtest` 的提示一步一步接線。下面各章是更細的檢查項目。

## P1 GPIO 數位輸出入

1. **chip 偵測**：`ls /dev/gpiochip*` 有東西；執行 `lake exe blink` 不出現「找不到 GPIO chip」或「改用 …」的警告。
   - Pi 5 應選到 label 為 `pinctrl-rp1` 的 chip（新核心是 `gpiochip0`，舊核心是 `gpiochip4`）。
   - Pi 4 應選到 `pinctrl-bcm2711`。
2. **LED**：GPIO17 → 330Ω → LED 長腳，LED 短腳 → GND。`lake exe blink` 應閃 5 次再快閃 3 次。
3. **按鈕**：按鈕一腳接 GPIO2、一腳接 GND。`lake exe button`，按三下，每次按住 LED 亮、終端印出「第 N 次按下」。
4. **權限**：用不在 `gpio` 群組的使用者執行，應看到「權限不足：把使用者加入 gpio…」的提示。
5. **腳位占用**：開兩個終端同時跑 `lake exe blink`，第二個應出現「正被其他程式…使用」。

## P2 邊緣事件與回呼

1. **回呼**：接線同 P1 的按鈕與 LED，`lake exe callbacks`：短按切換 LED，按住一秒程式結束。
2. **去彈跳**：在 `examples/Callbacks.lean` 把 `bounceTime` 改成 `none`，快速按幾下，可能出現一次按壓切換兩次；
   改回 `some 0.02` 後應該不再發生。
3. **短按**：輕點按鈕（不到 0.1 秒），`lake exe button` 仍應每次都印出。

## P3 PWM、伺服馬達、馬達

1. **開啟硬體 PWM**：`/boot/firmware/config.txt` 加 `dtoverlay=pwm-2chan`，重開機後 `ls /sys/class/pwm` 應有 pwmchip。
   - Pi 5：確認 4 通道的 chip（`cat /sys/class/pwm/pwmchip*/npwm` 有 4）就是 RP1 的 PWM。
2. **PWMLED**：LED 接 GPIO18，`lake exe pulse` 應印出「硬體 PWM：true」，亮度三段變化後呼吸兩次。
   沒有 overlay 時應印出 false，仍然可以調光（軟體 PWM）。
3. **軟體 PWM**：`LEANPI_PWM=software lake exe pulse`，亮度變化應平順、看不出明顯閃爍。
4. **伺服馬達**：接 GPIO19（5V 電源最好另外供電，GND 共地），`lake exe servo` 依序轉到 -90°、-45°、0°、45°、90°、0°。
   若轉不到兩端或會頂住，調整 `minPulseWidth`／`maxPulseWidth`。
5. **蜂鳴器**：無源蜂鳴器接 GPIO13，`lake exe melody` 聽得出音階。
6. **馬達**：H 橋（例如 DRV8833）IN1 接 GPIO20、IN2 接 GPIO21，寫一個小程式 `Motor.new 20 21` 呼叫 `forward 0.5`、`backward 0.5`、`stop`，確認正轉、反轉、停止。

## P4 I2C 與 BME280

1. **啟用 I2C**：`sudo raspi-config nonint do_i2c 0`，`ls /dev/i2c-1` 存在。
2. **掃描**：接上 BME280 模組（VCC 3.3V、GND、SDA → GPIO2、SCL → GPIO3），`lake exe weather` 第一行應列出 `0x76`（或 `0x77`），
   與 `i2cdetect -y 1`（`sudo apt install i2c-tools`）的結果相同。
3. **讀數**：溫度接近室溫、氣壓約 1000 hPa 上下（依海拔）、濕度 20–80 %；對感測器呵氣，濕度與溫度應上升。
4. **BMP280**：很多標成 BME280 的便宜模組其實是 BMP280，應印出溫度與氣壓、沒有濕度，不報錯。
5. **沒接裝置**：拔掉模組，應出現「裝置沒有回應：檢查接線…」。

## P5 SPI 與 MCP3008

1. **啟用 SPI**：`sudo raspi-config nonint do_spi 0`，`ls /dev/spidev0.0 /dev/spidev0.1` 存在。
2. **接線**：MCP3008 的 VDD、VREF → 3.3V；AGND、DGND → GND；CLK → GPIO11；DOUT → GPIO9；DIN → GPIO10；CS/SHDN → GPIO8（CE0）。
   可變電阻兩端接 3.3V 與 GND，中間腳接 CH0；LED 接 GPIO18。
3. **讀值**：`lake exe dimmer`，從一端轉到另一端，印出的百分比應從約 0 % 變到約 100 %，電壓從 0 到 3.3 V，LED 跟著變亮。
4. **接地與接 3.3V**：把 CH1 直接接 GND、CH2 接 3.3V，在 `lake env lean --run` 或小程式裡讀 `MCP3008.new 1`、`MCP3008.new 2` 的 `rawValue`，應約為 0 與 1023。
5. **沒接晶片**：拔掉 MCP3008，讀值應固定在 0 或 1023 附近亂跳（MISO 懸空），程式不報錯。這是 SPI 的正常行為，硬體上沒有「沒回應」可偵測。
6. **SPI 沒啟用**：把 `dtparam=spi=on` 拿掉重開機，應出現「SPI 要先啟用：sudo raspi-config nonint do_spi 0…」。

## P6 複合裝置

1. **RGB LED**：R → GPIO16、G → GPIO20、B → GPIO21（各經 220Ω），`lake exe rgb`，顏色依序是紅、綠、藍、黃、青、洋紅、橘、白，最後紅藍漸變。
   顏色全反的話是共陽極的 LED，`RGBLED.new` 加 `activeHigh := false`。
2. **紅綠燈**：紅 → GPIO22、黃 → GPIO27、綠 → GPIO17，按鈕接 GPIO26 與 GND，`lake exe traffic`；綠燈時按按鈕，應換成黃、紅、紅黃，再回到綠，共三輪。
3. **超音波測距**：HC-SR04 的 VCC → 5V、GND → GND、TRIG → GPIO23、ECHO → 1kΩ → GPIO24 → 2kΩ → GND（**一定要分壓**），
   五顆 LED 接 GPIO5、6、13、19、26，`lake exe distance 20`。手放在 10、30、50 公分（用尺量），印出的距離誤差應在 1–2 公分內；手越近亮越多顆。
4. **沒東西**：對著空曠處，應印出 100 cm（`maxDistance`）。
5. **沒接 ECHO**：拔掉 ECHO 線，應印出 100 cm，程式不當掉（每次量約等 0.05 秒逾時）。

## P7 命令列工具

1. **info**：`lake exe leanpi info`。型號與 `cat /proc/device-tree/model` 相同；代碼解讀的記憶體與實際相符（`free -h`）；
   Pi 5 的主 GPIO 是 `pinctrl-rp1`（54 條線），Pi 4 是 `pinctrl-bcm2711`（58 條），Pi 3 以前是 `pinctrl-bcm2835`（54 條）。有 Pi 4、Pi 3、Zero 的話各跑一次。
2. **pinout**：`lake exe leanpi pinout`，跟板子上的排針對照（1 號腳是方形焊墊）。
3. **get／set**：LED 接 GPIO17，`lake exe leanpi set 17 1 2` 亮 2 秒；按鈕接 GPIO2 與 GND，`lake exe leanpi get 2 --pull up` 放開印 1、按著印 0。
4. **watch**：`lake exe leanpi watch 2 --pull up --count 6`，按三下應印出六個事件（下降、上升交替）；加 `--debounce 10` 後彈跳造成的多餘事件應消失。
5. **pwm**：`lake exe leanpi pwm 18 25% 3`，LED 變暗 3 秒；有 `dtoverlay=pwm-2chan` 時應顯示「硬體 PWM」。
6. **i2cdetect**：接 BME280，`lake exe leanpi i2cdetect` 與 `i2cdetect -y 1` 的表格相同。

## P8 安裝與 hwtest

1. **安裝**：在剛燒好的 64 位元 Raspberry Pi OS 上，`git clone` leanpi 後執行 `scripts/install-pi.sh --all`。應裝好 Lean v4.37.0、最後印出 `leanpi info`；
   `source ~/.profile` 後 `lean --version` 印 4.37.0。重開機後再跑一次 `scripts/install-pi.sh`，檢查項目應全部打勾。
2. **只檢查**：再跑一次不加旗標的 `scripts/install-pi.sh`，不應改動任何系統設定（`/boot/firmware/config.txt` 的修改時間不變）。
3. **新專案**：`scripts/new-project.sh blinky ~/blinky && cd ~/blinky && lake exe blinky`。LED 接 GPIO17、按鈕接 GPIO2：按一下切換，按住兩秒結束。
4. **hwtest**：照每一步印出的接線接好，`lake exe hwtest` 跑完八步，應全部通過（沒有的零件按 `s` 跳過）。故意把 LED 反接，LED 步驟回答 `n`，結果應顯示失敗與原因，結束碼為 1。
