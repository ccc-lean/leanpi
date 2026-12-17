# 實機檢查表

這些項目在雲端機器（x86_64、沒有樹莓派）無法驗證，需要在樹莓派上跑。
接線都用 BCM 編號（排針旁印的 GPIOxx），LED 一定要串 220–330Ω 電阻。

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
