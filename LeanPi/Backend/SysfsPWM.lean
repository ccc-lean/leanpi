import LeanPi.Backend
import LeanPi.Util

/-!
# 硬體 PWM：Linux sysfs（`/sys/class/pwm`）

要先在 `/boot/firmware/config.txt` 加 `dtoverlay=pwm-2chan`（GPIO18、GPIO19）並重開機。

- 樹莓派 1–4：`pwmchip0`，GPIO12／18 → 通道 0，GPIO13／19 → 通道 1。
- 樹莓派 5（RP1）：4 通道的 pwmchip，GPIO12 → 0、GPIO13 → 1、GPIO18 → 2、GPIO19 → 3。

`root` 參數讓測試可以用一個假的目錄代替 `/sys/class/pwm`。
-/
namespace LeanPi.SysfsPWM

open System

/-- 樹莓派各型號的 GPIO → PWM 通道。`fourChannel` 為 Pi 5 的 RP1。 -/
def channelOf (fourChannel : Bool) (pin : Nat) : Option Nat :=
  if fourChannel then
    match pin with | 12 => some 0 | 13 => some 1 | 18 => some 2 | 19 => some 3 | _ => none
  else
    match pin with | 12 => some 0 | 18 => some 0 | 13 => some 1 | 19 => some 1 | _ => none

/-- 頻率與工作週期換成 sysfs 的 period／duty_cycle（奈秒）。 -/
def periodNs (frequency : Float) : Nat := (1e9 / frequency + 0.5).toUInt64.toNat
def dutyNs (period : Nat) (duty : Float) : Nat :=
  let d := if duty < 0 then 0 else if duty > 1 then 1 else duty
  (period.toFloat * d + 0.5).toUInt64.toNat

private def readNat (p : FilePath) : IO Nat := do
  match (← IO.FS.readFile p).trimAscii.toString.toNat? with
  | some n => return n
  | none => throw <| IO.userError s!"leanpi: 無法解析 {p}"

/-- 寫 sysfs 檔案；剛 export 時 udev 可能還沒改好權限，失敗會重試約 1 秒。 -/
private partial def writeRetry (p : FilePath) (v : String) (tries : Nat := 50) : IO Unit := do
  try IO.FS.writeFile p v
  catch e =>
    if tries == 0 then throw <| IO.userError s!"leanpi: 寫入 {p} 失敗：{e}"
    IO.sleep 20
    writeRetry p v (tries - 1)

/-- 哪些腳用硬體 PWM：`LEANPI_PWM=software` 時一律用軟體；否則 `LEANPI_PWM_PINS`（逗號分隔，預設 `18,19`，
也就是 `dtoverlay=pwm-2chan` 的預設腳位）。腳位要先由 overlay 切到 PWM 功能，所以不在清單裡的腳不會自動用硬體。 -/
def hardwarePins : IO (List Nat) := do
  if (← IO.getEnv "LEANPI_PWM") == some "software" then return []
  match ← IO.getEnv "LEANPI_PWM_PINS" with
  | some s => return (s.splitOn ",").filterMap (·.trimAscii.toString.toNat?)
  | none => return [18, 19]

/-- 列出 `root` 下的 pwmchip：(路徑, 通道數)。 -/
def listChips (root : FilePath := "/sys/class/pwm") : IO (Array (FilePath × Nat)) := do
  unless ← root.isDir do return #[]
  let mut out := #[]
  for e in ← root.readDir do
    if e.fileName.startsWith "pwmchip" then
      let n ← try readNat (e.path / "npwm") catch _ => pure 0
      out := out.push (e.path, n)
  return out.qsort (fun a b => a.1.toString < b.1.toString)

/-- 依 pin 找 (pwmchip, 通道)。`LEANPI_PWMCHIP` 可指定 chip（例如 `/sys/class/pwm/pwmchip2`）。
`fourChannel`：是否為 Pi 5（偏好 4 通道的 chip）。 -/
def locate (pin : Nat) (fourChannel : Bool) (root : FilePath := "/sys/class/pwm") :
    IO (Option (FilePath × Nat)) := do
  let some ch := channelOf fourChannel pin | return none
  if let some c ← IO.getEnv "LEANPI_PWMCHIP" then
    return some (c, ch)
  let chips ← listChips root
  let want := if fourChannel then 4 else 2
  match chips.find? (·.2 == want) with
  | some (c, _) => return some (c, ch)
  | none => return none

/-- 打開 `chip` 的通道 `ch` 當硬體 PWM。 -/
def «open» (pin : Nat) (chip : FilePath) (ch : Nat) (cfg : PWMConfig) : IO PWMLine := do
  if cfg.frequency ≤ 0 then throw <| IO.userError "leanpi: PWM 頻率必須大於 0"
  let dir := chip / s!"pwm{ch}"
  let exported ← dir.isDir
  unless exported do
    writeRetry (chip / "export") (toString ch)
    -- 等核心建立 pwmN 目錄
    let mut ok := false
    for _ in [0:100] do
      if ← dir.isDir then ok := true; break
      IO.sleep 10
    unless ok do throw <| IO.userError s!"leanpi: export 之後沒有出現 {dir}"
  let freq ← IO.mkRef cfg.frequency
  let duty ← IO.mkRef cfg.dutyCycle
  let curPeriod ← IO.mkRef (← try readNat (dir / "period") catch _ => pure 0)
  let curDuty ← IO.mkRef (← try readNat (dir / "duty_cycle") catch _ => pure 0)
  -- 改 period 時 duty_cycle 不能大於 period，所以依大小決定先寫哪個
  let apply : IO Unit := do
    let p := periodNs (← freq.get)
    let d := dutyNs p (← duty.get)
    if p != (← curPeriod.get) then
      if (← curDuty.get) > p then
        writeRetry (dir / "duty_cycle") (toString d); curDuty.set d
      writeRetry (dir / "period") (toString p); curPeriod.set p
    if d != (← curDuty.get) then
      writeRetry (dir / "duty_cycle") (toString d); curDuty.set d
  apply
  writeRetry (dir / "enable") "1"
  return {
    pin
    isHardware := true
    setFrequency := fun f => do
      if f ≤ 0 then throw <| IO.userError "leanpi: PWM 頻率必須大於 0"
      freq.set f; apply
    setDutyCycle := fun d => do duty.set d; apply
    frequency := freq.get
    dutyCycle := duty.get
    close := do
      try writeRetry (dir / "enable") "0" 1 catch _ => pure ()
      unless exported do
        try writeRetry (chip / "unexport") (toString ch) 1 catch _ => pure ()
  }

end LeanPi.SysfsPWM
