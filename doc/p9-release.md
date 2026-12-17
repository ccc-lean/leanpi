# P9：發佈就緒（v1.0）

## 做了什麼

- **[api.md](api.md)**：所有公開裝置、後端、模擬板、工具函式、`leanpi` 指令與 `hwtest` 的參數與預設值，照實際程式碼逐一核對。
- **[CHANGELOG.md](../CHANGELOG.md)**：v0.1 到 v1.0 每版的重點；v0.8 的不相容變更（`DistanceSensor` 回呼型別）特別標出。
- **錯誤訊息一致**：
  - 函式庫丟出的錯誤一律以 `leanpi: ` 開頭，模擬後端是 `leanpi(mock): `，一看就知道是真硬體還是模擬板。
  - C 層剩下的三個英文訊息改成中文（裝置已關閉、核心沒回傳檔案描述子、讀到不完整的事件）。
  - `leanpi` 指令原本會印出「leanpi：leanpi: …」，改用新的 `errorText`：已經有前綴就照印，沒有才補上（例如指令用法錯誤）。
  - 權限不足、腳位被占用、裝置不存在、參數不被核心接受都有中文提示（P1 起）；I2C／SPI 沒啟用時說明怎麼開（P4、P5）。
- **README**：版本 v1.0、API 與變更紀錄的連結、目錄說明、授權待補的提醒。
- **[hardware-test.md](hardware-test.md)**：開頭加上「仍需實機驗證」總表，每一項都對應到 `hwtest` 步驟或 `leanpi` 指令。
- `scripts/test.sh`：迴圈裡建置範例時接上 `</dev/null`，避免 `lake` 讀走範例清單。

## 取捨

- 沒有自己挑授權：授權是作者的決定，README 註明放上 GitHub 前要補 LICENSE。
- 沒有推到 GitHub：`ccc-lean/leanpi` 還不存在，程式碼留在共用資料夾的 git repo。
- API 文件用手寫的表格而不是 doc-gen4：doc-gen4 要另外下載很多依賴，這台機器連不上 lean-lang.org；手寫的版本也比較適合初學者照著用。

## 測試

- `scripts/test.sh` 連跑三次：420 項單元測試通過；13 個執行檔（11 個範例、`leanpi`、`hwtest --auto`）用模擬後端跑完。
- 新增 4 項：模擬後端錯誤不重複前綴、指令用法錯誤補前綴、`errorText` 兩種情況。
- `c/leanpi.c` 用 `aarch64-linux-gnu-gcc -Wall -Wextra` 編譯成 aarch64 目的檔，沒有警告。
- `shellcheck scripts/*.sh`：沒有警告。
- 在沒有 GPIO 的機器上執行 `leanpi get 17`：只印一次前綴，提示改用模擬後端。

## 🔧 需要實機

見 [hardware-test.md](hardware-test.md) 開頭的總表。
