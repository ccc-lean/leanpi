import LeanPi.Backend
import LeanPi.Util

/-!
# 軟體 PWM

沒有硬體 PWM 的腳位用一個背景執行緒切換 GPIO 輸出。時序受作業系統排程影響（樹莓派上抖動約數十微秒），
夠 LED 調光與蜂鳴器用；伺服馬達建議用硬體 PWM（GPIO18／19）。
-/
namespace LeanPi.SoftPWM

/-- 工作週期限制在 0–1。 -/
def clampDuty (d : Float) : Float := if d < 0 then 0 else if d > 1 then 1 else d

/-- 一個週期的高、低電位時間（奈秒）。 -/
def splitPeriod (frequency duty : Float) : Nat × Nat :=
  let period := (1e9 / frequency).toUInt64.toNat
  let high := (period.toFloat * clampDuty duty).toUInt64.toNat
  (high, period - high)

/-- 睡到單調時鐘的 `deadline`（奈秒）。 -/
private def sleepUntil (deadline : Nat) : IO Unit := do
  let now ← IO.monoNanosNow
  if deadline > now then FFI.sleepUs ((deadline - now) / 1000).toUInt64

/-- 在一條輸出線上建立軟體 PWM。 -/
def create (out : OutputLine) (cfg : PWMConfig) : IO PWMLine := do
  if cfg.frequency ≤ 0 then throw <| IO.userError "leanpi: PWM 頻率必須大於 0"
  let freq ← IO.mkRef cfg.frequency
  let duty ← IO.mkRef (clampDuty cfg.dutyCycle)
  let bg ← Background.new
  let restart : IO Unit := do
    let d ← duty.get
    let f ← freq.get
    if d ≤ 0 || d ≥ 1 then
      bg.stop
      out.write (d ≥ 1)
    else
      bg.start fun running => do
        let (hi, lo) := splitPeriod f d
        let mut t ← IO.monoNanosNow
        while ← running do
          out.write true
          t := t + hi
          sleepUntil t
          out.write false
          t := t + lo
          sleepUntil t
          -- 落後太多（例如系統很忙）時不要追趕，從現在重新開始
          let now ← IO.monoNanosNow
          if now > t + (hi + lo) * 4 then t := now
  restart
  return {
    pin := out.pin
    isHardware := false
    setFrequency := fun f => do
      if f ≤ 0 then throw <| IO.userError "leanpi: PWM 頻率必須大於 0"
      freq.set f; restart
    setDutyCycle := fun d => do duty.set (clampDuty d); restart
    frequency := freq.get
    dutyCycle := duty.get
    close := do
      bg.stop
      try out.write false catch _ => pure ()
      out.close
  }

end LeanPi.SoftPWM
