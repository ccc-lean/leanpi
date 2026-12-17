# P7：命令列工具與板子資訊（v0.7）

## 做了什麼

- **`leanpi` 指令**（`lake exe leanpi …`，或把 `.lake/build/bin/leanpi` 放進 PATH）：
  - `info`：型號、Revision 代碼解讀（型號、SoC、記憶體、製造商、版次）、每個 GPIO chip 的 label 與線數（標出樹莓派的主 GPIO）、
    `/dev/i2c-*`、`/dev/spidev*`、`/sys/class/pwm/pwmchip*`（通道數）、目前的後端、leanpi 版本。
  - `pinout`：型號與排針圖（實體腳號、BCM 編號、特殊功能）；最早的 A／B 印 26 針，Compute Module 說明沒有標準排針。
  - `get PIN [--pull up|down|none]`、`set PIN 0|1 [秒數]`（沒給秒數就一直保持，Ctrl-C 結束）。
  - `watch PIN [--pull …] [--count N] [--timeout 秒] [--debounce 毫秒]`：印出邊緣事件與相對時間（核心時間戳，微秒精度）。
  - `pwm PIN 工作週期 [--freq Hz] [秒數]`：工作週期寫 `0.25` 或 `25%`，會說明用的是硬體還是軟體 PWM。
  - `i2cdetect [匯流排]`：跟 `i2cdetect -y` 一樣的表格，加上一行總結。
  - `help`、`version`。腳位寫 `17`、`GPIO17`（BCM）或 `BOARD11`（實體腳號）；寫到電源或 GND 腳會說明那是什麼腳。
- **`LeanPi.Board`**：`BoardInfo.detect`（device-tree 型號 → 沒有就讀 cpuinfo 的 Model；Revision 代碼新式與舊式都會解）、`isPi5`、`isRaspberryPi`、
  `Pinout.header`／`physicalToBCM`／`bcmToPhysical`／`text`、`pinoutText`。
- **`LeanPi.CLI`**：指令的實作，所有輸出經過 `Env.out`／`Env.err`，根目錄與後端可以換，方便測試。
- 工具：`parseFloat?`、`version`。

## 取捨

- 指令邏輯放在函式庫（`LeanPi.CLI.run`），執行檔只是一行 `main`。測試直接呼叫 `run`，給假的根目錄與模擬板，收集輸出比對。
- `set`、`pwm` 沒給秒數時一直保持。GPIO 字元裝置在程式結束時會放掉腳位，之後的電位核心不保證；跟 libgpiod 的 `gpioset` 一樣。
- Revision 代碼最高位元組是保固（超頻）旗標，解碼前先遮掉。認不得的型號回傳 `none`，`info` 就只印 device-tree 的型號。
- 沒有做 gpiozero `pinout` 的彩色板子圖，只印排針，在 SSH 終端機裡最清楚。

## 測試

`scripts/test.sh`：416 項通過（新增 79 項）。

- Revision 代碼：Pi 5 8GB（d04170）、Pi 4 4GB 版次 1.1（c03111）、Pi 3B Embest（a22082）、Zero W、Zero 2 W、含保固旗標的舊式代碼（26 針）、舊式 B+、CM4（沒有排針）、認不得的代碼與型號。
- 板子偵測（假的根目錄）：device-tree 型號去掉 NUL、Pi 5 判斷、沒有 device-tree 時改讀 cpuinfo、什麼都沒有的情況。
- 腳位圖：實體與 BCM 互換、GPIO0–27 往返一致、8 隻 GND、40 針 20 行、26 針 13 行、`pinout` 輸出。
- `info`：型號、代碼解讀、I2C／SPI 依名稱排序、PWM 通道數、讀不到的 gpiochip、後端、沒有裝置的情況。
- `get`（上拉、下拉、`--pull=down` 寫法、實體腳號、用完放掉腳）、`set`、`pwm`（百分比、預設頻率）、`watch`（數到 N 個就停、逾時）。
- `i2cdetect`：表頭、0x3c 與 0x76 的位置、第一行留空、總結、空的匯流排。
- 參數解析與 11 種錯誤（不認得的指令結束碼 2、其他錯誤結束碼 1）。

## 🔧 需要實機驗證

見 [hardware-test.md](hardware-test.md) 的 P7 段落：各型號的 `info` 偵測、`watch` 按按鈕、`i2cdetect` 與系統的 `i2cdetect -y 1` 一致。
