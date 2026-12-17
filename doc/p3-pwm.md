# P3：PWM、伺服馬達、馬達（v0.3）

## 做了什麼

- **後端介面加 `pwm`**：`PWMLine`（頻率、工作週期、`isHardware`、`close`），三個後端都實作。
- **硬體 PWM `LeanPi/Backend/SysfsPWM.lean`**：Linux sysfs（`/sys/class/pwm/pwmchipN/export`、`pwmM/period`、`duty_cycle`、`enable`）。
  - export 之後等核心建立 `pwmM` 目錄；剛建立時 udev 可能還沒改好權限，寫入失敗會重試約 1 秒。
  - 改頻率時 `duty_cycle` 不能大於新的 `period`，所以依大小決定先寫哪個。
  - 關閉時 `enable` 寫 0，原本不是我們 export 的通道不 unexport。
  - 腳位對應：Pi 1–4 為 2 通道（GPIO12／18 → 0、GPIO13／19 → 1）；Pi 5 的 RP1 為 4 通道（12 → 0、13 → 1、18 → 2、19 → 3）。
    依 GPIO chip label 判斷是不是 Pi 5，挑通道數相符的 pwmchip；`LEANPI_PWMCHIP` 可指定。
- **軟體 PWM `LeanPi/Backend/SoftPWM.lean`**：專用執行緒切換 GPIO，用絕對時間排程避免累積誤差，落後太多就重新對時。0% 與 100% 不開執行緒，直接輸出常低／常高。
- **哪些腳用硬體 PWM**：`LEANPI_PWM_PINS`（預設 `18,19`，`dtoverlay=pwm-2chan` 的預設腳位），且找得到對應的 pwmchip；其他情況用軟體 PWM。`LEANPI_PWM=software` 全部用軟體。
- **模擬後端**：PWM 腳記錄目前的 (頻率, 工作週期) 與設定歷史（`pwmState`、`pwmHistory`）。
- **裝置**：
  - `PWMOutputDevice`、`PWMLED`：`setValue`／`setBrightness`（0–1）、`on`、`off`、`toggle`、`blink`（可漸亮漸暗）、`pulse`（呼吸燈）、`setFrequency`、`isHardware`。
  - `TonalBuzzer`：`play`、`playNote "C4"`、`stop`、`playMelody`；`Tone.note`、`Tone.midi`（A4 = 440 Hz）。
  - `Servo`：值 -1…1，`min`、`mid`、`max`、`detach`、`pulseWidth`（預設 1–2 毫秒、20 毫秒週期）。
  - `AngularServo`：`setAngle`、`angle`（預設 -90°…90°）。
  - `Motor`：兩腳 H 橋，`forward speed`、`backward speed`、`stop`、`reverse`、`value`；第二腳申請失敗時會放掉第一腳。
- **工具**：`fmtFloat`（把小數印得好看）。
- **範例**：`pulse`、`servo`、`melody`。

## 取捨

- **硬體 PWM 不自動用在所有可用的腳**：腳位要先由 device tree overlay 切到 PWM 功能，使用者程式看不到目前的腳位功能。
  若對所有 12/13/18/19 自動用硬體，可能控制到 overlay 實際接的另一隻腳（例如 GPIO12 與 18 共用通道 0）。
  所以預設只有 overlay 預設的 18、19，其他要用 `LEANPI_PWM_PINS` 明確打開。
- **漸變每秒 25 步**（與 gpiozero 相同）。
- 軟體 PWM 的抖動受作業系統排程影響；LED、蜂鳴器夠用，伺服馬達建議硬體 PWM。

## 測試

`scripts/test.sh`：142 項通過（新增 83 項），連跑 3 次穩定；範例 `pulse`、`servo`、`melody` 用模擬後端執行。

- 純函式：漸變步驟、`blinkCycle`、音名換 MIDI（含升降記號、負八度、錯誤音名）、音高、伺服脈寬與工作週期、角度換算、`fmtFloat`。
- 模擬後端：`PWMLED`（亮度、限制範圍、頻率、active low）、`pulse` 背景與停止、`AngularServo`、`Motor`（含失敗時釋放）、`TonalBuzzer`。
- 軟體 PWM（接在模擬輸出上量）：100 Hz、25% 時高電位比例約 25%、0%／100% 為常低／常高且不開執行緒、頻率 0 報錯、關閉釋放。
- 硬體 PWM（假的 sysfs 目錄，另一個執行緒扮演核心在 export 後建立目錄）：Pi 4／Pi 5 的 chip 與通道對應、period／duty_cycle／enable 的寫入、改頻率時 duty_cycle 跟著縮、關閉時 enable 0 與 unexport。

## 🔧 需要實機驗證

見 [hardware-test.md](hardware-test.md) 的 P3 段落：真的 sysfs PWM（含 Pi 5 的 pwmchip 編號）、LED 亮度、伺服角度、軟體 PWM 的閃爍程度、馬達正反轉。
