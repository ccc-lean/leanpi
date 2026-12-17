# P5：SPI 與 MCP3008 類比輸入（v0.5）

## 做了什麼

- **C 介面層**：`leanpi_spi_configure`（`SPI_IOC_WR_MODE`、`SPI_IOC_WR_BITS_PER_WORD`、`SPI_IOC_WR_MAX_SPEED_HZ`）、
  `leanpi_spi_transfer`（一次 `SPI_IOC_MESSAGE(1)` 全雙工傳輸，最多 4096 位元組，也就是 spidev 預設的 bufsiz；空傳輸直接回傳空陣列）。
  `/dev/spidevB.C` 用 P4 的 `leanpi_dev_open` 打開。
- **後端介面加 `spi`**：`SPIConfig`（模式 0–3、每字位元數、時脈）與 `SPIConfig.validate`、`SPILine`（`transfer`、`close`）。
  Linux 後端開不了 spidev 時提示怎麼啟用：SPI0 用 `raspi-config nonint do_spi 0`，SPI1 以上用 `dtoverlay=spiN-Mcs`。
- **模擬後端**：`MockBoard.addSPI` 接上模擬裝置（`MockSPIDevice`，收到設定與送出的位元組，回傳收到的）；
  `MockBoard.spiLog` 記錄每筆傳輸；沒接裝置的晶片選擇讀到全 0（MISO 沒人驅動）。
- **裝置層**：`SPIDevice`（`transfer`、`transferList`、`write`、`read`）。
- **ADC 驅動**：`MCP3xxx`（`MCP3004`、`MCP3008`、`MCP3204`、`MCP3208`，單端或差動），`rawValue`、`value`（0.0–1.0）、`voltage`。
- **類比輸入抽象**：`AnalogInputDevice`（`value`、`voltage`、`readAverage`、`isActive`、`waitFor`），`MCP3xxx.toAnalog` 轉過來；
  `Potentiometer.new` 是接在 MCP3008（可選其他晶片）上的可變電阻。
- **模擬 MCP3xxx**：`MockBoard.addMCP3008`／`addMCP3xxx`，逐位元模擬晶片時序（見下）。
- **範例** `dimmer`：用可變電阻調 GPIO18 上 LED 的亮度。
- 工具：`hexBytes`。

## 取捨

- 模擬的 MCP3xxx 不是查表，而是照資料手冊逐位元跑：在 MOSI 上找起始位元，接下來是單端／差動位元與 3 位元通道碼，
  起始位元後第 6 個時脈輸出 null bit（0），然後最高位元先送出讀值；在那之前 DOUT 是高阻抗，模擬成讀到 1。
  所以驅動程式沒遮好高位元就會讀錯，跟真的晶片一樣；起始位元放在其他位置的送法也能正確回應。
- 讀值公式照資料手冊：`⌊2^位元數 × Vin / Vref⌋`，限制在 0…最大值；差動模式為負時讀到 0。
- `MCP3xxx.new` 固定用 SPI 模式 0、預設 1 MHz（MCP3008 在 3.3V 時最高約 1.35 MHz）。可用 `speedHz` 調低，長線或麵包板接觸不良時有幫助。
- 每個 `MCP3xxx` 通道各自打開一次 spidev；Linux 允許同一個 spidev 被打開多次，核心會把傳輸排隊。
- 沒有另外做 gpiozero 的 `LightSensor`（那是用電容充電時間量光敏電阻，不需要 ADC）；光敏電阻接 MCP3008 時用 `AnalogInputDevice` 就好。
- 模擬後端不占用 SPI 的 GPIO 腳（7–11）：真的樹莓派上這些腳在 SPI 啟用後由核心使用，申請 GPIO 會得到 EBUSY，那是真的硬體才會有的情況。

## 測試

`scripts/test.sh`：251 項通過（新增 62 項）。

- 指令編碼：MCP3008／MCP3208 單端、差動的三個位元組；解碼會遮掉高阻抗位元。
- 模擬晶片的位元時序：讀值 0、1023、0x2A5 的完整回應位元組（例如 1023 → `FF FB FF`）、MCP3208 的 0xABC → `FF EA BC`；
  起始位元在第二個位元組也能讀；沒有起始位元時全是高阻抗；四種晶片、每個通道、多個讀值都能往返。
- 驅動：讀值、value、voltage；超過參考電壓與負電壓的限制；不同通道；差動（正負兩個方向）；5V 參考電壓；MCP3208；
  通道與 vref 檢查；沒接晶片讀到 0；關閉後讀取的錯誤；送出的指令有記錄。
- `AnalogInputDevice`／`Potentiometer`：名稱、平均、門檻、`waitFor` 逾時與等到。
- `SPIDevice`：回送裝置、`read` 的填充位元組、設定、紀錄、空傳輸、模式／位元數／時脈檢查、裝置回傳長度不對時補齊。
- Linux 後端：不存在的 spidev 提示啟用 SPI（SPI0 與 SPI1 不同提示）；對 `/dev/null` 設定與傳輸的錯誤；太長的傳輸；關閉後使用。

## 🔧 需要實機驗證

見 [hardware-test.md](hardware-test.md) 的 P5 段落：真的 `SPI_IOC_MESSAGE` 傳輸、轉可變電阻讀值跟著變。
