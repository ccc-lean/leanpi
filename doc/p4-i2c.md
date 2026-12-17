# P4：I2C 與 BME280/BMP280（v0.4）

## 做了什麼

- **C 介面層**：`leanpi_dev_open`（打開 `/dev/i2c-N`）、`leanpi_i2c_transfer`（一次 `I2C_RDWR`：寫入後以重複啟動讀取，
  兩段都可省略其一）、`leanpi_i2c_probe`（跟 `i2cdetect` 一樣：0x30–0x37、0x50–0x5F 讀一個位元組，其他用 SMBus quick write；
  位址已被核心驅動程式占用時視為有裝置）。裝置沒回應（ENXIO／EREMOTEIO／EIO）的錯誤會提示檢查接線、位址、電源。
- **後端介面加 `i2c`**：`I2CBusLine`（`transfer`、`probe`、`close`）。Linux 後端開不了 `/dev/i2c-N` 時提示怎麼啟用 I2C。
- **模擬後端**：`MockBoard.addI2C` 接上模擬裝置；`MockRegisters` 是常見的「暫存器指標」型裝置（寫入第一個位元組設定指標、自動遞增），會記錄每筆寫入。
- **裝置層**：`I2CBus`（`scan`）、`I2CDevice`（`writeBytes`、`readBytes`、`writeRead`、`readRegister(s)`、`writeRegister(s)`、`readU16`），位元組工具 `u16le`、`s16le`、`s8`、`hex2`。
- **BME280／BMP280 驅動**（`BME280.new`）：依晶片 ID 自動辨識（0x60 為 BME280，0x56–0x58 為 BMP280），讀校正值（含濕度校正值的 12 位元有號數拆法），
  forced mode 量測並等待狀態位元清除，Bosch 整數補償公式（溫度 32 位元、氣壓 64 位元、濕度 32 位元），`read` 回傳溫度（°C）、氣壓（hPa）、濕度（%，BMP280 為 `none`），另有 `altitudeOf`。
  `MockBoard.addBME280` 是模擬感測器（可改原始值）。
- **範例** `weather`：掃描 I2C 匯流排並讀三次溫溼度。

## 取捨

- 補償公式用 Lean 的任意精度 `Int`：算術右移（`>>>` 向下取整）、除法用 `Int.tdiv`（向零截斷），結果與 C 相同；不會有 C 的溢位問題（Bosch 的公式在有效範圍內本來就不溢位）。
- 每個 `I2CDevice` 各自開一個檔案描述子，同一條匯流排上的多個裝置互不影響（Linux 允許）。
- 只做 7 位元位址。

## 測試

`scripts/test.sh`：189 項通過（新增 47 項）。

- 補償公式用資料手冊範例校正值（adc_T = 519888、adc_P = 415148）：t_fine = 128422、溫度 25.08 °C 完全相符；
  氣壓 64 位元整數版得到 25767233（Q24.8），另以一份獨立的 Python 實作同一組公式得到同樣的值；換算 100653.25 Pa，與資料手冊的 100653.27 Pa（浮點版）相差 0.02 Pa。
- 濕度：整數版與資料手冊浮點版在 4 組原始值下相差 < 0.05 %RH；下限截到 0。
- 校正值、原始值的編碼與解析往返（含負的 H2、H4、H5、H6）。
- 模擬板上的完整驅動流程：辨識晶片、讀校正值、寫 ctrl_hum／ctrl_meas、讀數、改原始值後讀數改變；BMP280 沒有濕度；晶片 ID 錯誤、沒有裝置的錯誤訊息。
- `I2CBus.scan`、關閉後使用、位址範圍檢查、`readU16` 大小端。
- Linux 後端：不存在的匯流排提示啟用 I2C；對 `/dev/null` 做 `I2C_RDWR` 的錯誤；空傳輸；關閉後使用。

## 🔧 需要實機驗證

見 [hardware-test.md](hardware-test.md) 的 P4 段落：真的 `I2C_RDWR`／探測、BME280 讀數合理、BMP280 模組（常被誤標為 BME280）辨識正確。
