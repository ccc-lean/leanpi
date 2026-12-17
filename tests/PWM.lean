import LeanPi
import tests.Harness
open LeanPi LeanPi.Test

namespace LeanPi.Test.PWM

/-- 從輸出歷史算高電位的時間比例（從第一次變化到 `endNs`）。 -/
def highFraction (h : Array (Nat × Bool)) (endNs : Nat) : Float := Id.run do
  if h.size < 2 then return 0
  let start := h[0]!.1
  let mut high := 0
  for i in [0:h.size] do
    let (t, v) := h[i]!
    let next := if i + 1 < h.size then h[i+1]!.1 else endNs
    if v then high := high + (next - t)
  return high.toFloat / (endNs - start).toFloat

def run : IO Unit := do
  section_ "純函式：漸變、音名、伺服換算" do
    let s := fadeSteps 0 1 1.0 (fps := 4)
    checkEq "fadeSteps 步數" s.size 4
    checkEq "fadeSteps 最後是 1" (s.back?.map (·.1)) (some 1.0)
    checkNear "fadeSteps 每步 0.25 秒" s[0]!.2 0.25 1e-9
    checkEq "blinkCycle 無漸變" (blinkCycle 1 2 0 0) #[(1.0, 1.0), (0.0, 2.0)]
    checkEq "A4" (Tone.noteToMidi "A4") (some 69)
    checkEq "C4" (Tone.noteToMidi "C4") (some 60)
    checkEq "C#5" (Tone.noteToMidi "C#5") (some 73)
    checkEq "Bb3" (Tone.noteToMidi "Bb3") (some 58)
    checkEq "C-1" (Tone.noteToMidi "C-1") (some 0)
    checkEq "H2 不是音名" (Tone.noteToMidi "H2") none
    checkNear "MIDI 69 = 440 Hz" (Tone.midi 69).frequency 440 1e-9
    checkNear "MIDI 81 = 880 Hz" (Tone.midi 81).frequency 880 1e-9
    checkNear "C4 ≈ 261.63 Hz" (Tone.note "C4").get!.frequency 261.6256 1e-3
    let c : ServoConfig := {}
    checkNear "伺服 -1 → 1ms" (c.pulseWidth (-1)) 0.001 1e-12
    checkNear "伺服 0 → 1.5ms" (c.pulseWidth 0) 0.0015 1e-12
    checkNear "伺服 1 → 2ms" (c.pulseWidth 1) 0.002 1e-12
    checkNear "伺服超出範圍被限制" (c.pulseWidth 3) 0.002 1e-12
    checkNear "伺服 0 的工作週期 7.5%" (c.dutyCycle 0) 0.075 1e-12
    checkNear "工作週期換回值" (c.valueOfDuty (c.dutyCycle 0.3)) 0.3 1e-9
    checkNear "角度 -90 → -1" (AngularServo.valueOfAngle (-90) 90 (-90)) (-1) 1e-12
    checkNear "角度 45 → 0.5" (AngularServo.valueOfAngle (-90) 90 45) 0.5 1e-12
    checkNear "角度 120 被限制到 1" (AngularServo.valueOfAngle (-90) 90 120) 1 1e-12
    checkNear "反向角度範圍" (AngularServo.valueOfAngle 90 (-90) 90) (-1) 1e-12
    checkEq "fmtFloat 6.25" (fmtFloat 6.25) "6.25"
    checkEq "fmtFloat 50" (fmtFloat 50) "50"
    checkEq "fmtFloat -0.5" (fmtFloat (-0.5)) "-0.5"
    checkEq "fmtFloat 0.075 三位" (fmtFloat 0.075 3) "0.075"
    checkEq "fmtFloat 1/3" (fmtFloat (1/3)) "0.33"
    checkNear "值換回角度" (AngularServo.angleOfValue (-90) 90 0.5) 45 1e-9

  section_ "PWMLED（模擬後端）" do
    let b ← MockBoard.new
    let led ← PWMLED.new 18 (factory := some b.factory)
    checkEq "初始 100 Hz、0%" (← b.pwmState 18) (some (100.0, 0.0))
    led.setBrightness 0.3
    checkEq "30%" (← b.pwmState 18) (some (100.0, 0.3))
    checkNear "brightness" (← led.brightness) 0.3 1e-12
    check "isLit" (← led.isLit)
    led.setValue 2
    checkEq "超過 1 被限制" ((← b.pwmState 18).map (·.2)) (some 1.0)
    led.setFrequency 1000
    checkEq "改頻率" ((← b.pwmState 18).map (·.1)) (some 1000.0)
    led.close
    let led2 ← PWMLED.new 18 (activeHigh := false) (factory := some b.factory)
    led2.setValue 0.25
    checkEq "active low 反相" ((← b.pwmState 18).map (·.2)) (some 0.75)
    led2.close

  section_ "PWMLED.pulse（背景）與停止" do
    let b ← MockBoard.new
    let led ← PWMLED.new 12 (factory := some b.factory)
    b.clearHistory 12
    led.pulse (fadeInTime := 0.1) (fadeOutTime := 0.1)
    sleep 0.25
    led.off
    let h ← b.pwmHistory 12
    check "漸變產生很多步" (h.size ≥ 8) s!"{h.size} 步"
    check "值都在 0–1" (h.all fun (_, _, d) => d ≥ 0 && d ≤ 1)
    check "有接近全亮的步" (h.any fun (_, _, d) => d ≥ 0.95)
    let n := (← b.pwmHistory 12).size
    sleep 0.05
    checkEq "off 之後不再改變" (← b.pwmHistory 12).size n
    checkEq "off 之後為 0" ((← b.pwmState 12).map (·.2)) (some 0.0)
    led.close

  section_ "Servo／AngularServo（模擬後端）" do
    let b ← MockBoard.new
    let s ← AngularServo.new 19 (factory := some b.factory)
    match ← b.pwmState 19 with
    | some (f, d) => checkNear "50 Hz" f 50 1e-9; checkNear "置中 7.5%" d 0.075 1e-9
    | none => check "伺服是 PWM 腳" false
    s.setAngle 90
    checkNear "90° → 10%" ((← b.pwmState 19).get!.2) 0.1 1e-9
    checkNear "angle 讀回" (← s.angle).get! 90 1e-9
    s.min
    checkNear "min → 5%" ((← b.pwmState 19).get!.2) 0.05 1e-9
    s.detach
    checkEq "detach → 0%" ((← b.pwmState 19).map (·.2)) (some 0.0)
    checkEq "detach 後值為 none" (← s.value).isNone true
    s.close
    checkThrows "脈寬設定錯誤" (Servo.new 19 (minPulseWidth := 0.002) (maxPulseWidth := 0.001) (factory := some b.factory)) "minPulseWidth"

  section_ "Motor（模擬後端）" do
    let b ← MockBoard.new
    let m ← Motor.new 20 21 (factory := some b.factory)
    m.forward 0.5
    checkEq "前進：forward 腳 50%" ((← b.pwmState 20).map (·.2)) (some 0.5)
    checkEq "前進：backward 腳 0" ((← b.pwmState 21).map (·.2)) (some 0.0)
    m.reverse
    checkEq "反轉：forward 腳 0" ((← b.pwmState 20).map (·.2)) (some 0.0)
    checkEq "反轉：backward 腳 50%" ((← b.pwmState 21).map (·.2)) (some 0.5)
    checkNear "value = -0.5" (← m.value) (-0.5) 1e-12
    m.stop
    checkEq "停止" (← m.isActive) false
    m.close
    checkEq "close 釋放兩腳" ((← b.isClaimed 20) || (← b.isClaimed 21)) false
    -- 第二隻腳申請失敗時要把第一隻放掉
    let l ← LED.new 23 (factory := some b.factory)
    checkThrows "backward 腳被占用" (Motor.new 22 23 (factory := some b.factory)) "已經被使用"
    checkEq "失敗時 forward 腳已釋放" (← b.isClaimed 22) false
    l.close

  section_ "TonalBuzzer（模擬後端）" do
    let b ← MockBoard.new
    let bz ← TonalBuzzer.new 13 (factory := some b.factory)
    bz.playNote "A4"
    checkEq "A4：440 Hz、50%" (← b.pwmState 13) (some (440.0, 0.5))
    bz.stop
    checkEq "stop：0%" ((← b.pwmState 13).map (·.2)) (some 0.0)
    checkThrows "看不懂的音名" (bz.playNote "X9") "音名"
    bz.close

  section_ "軟體 PWM：工作週期" do
    let b ← MockBoard.new
    let out ← b.factory.output 17 {}
    b.clearHistory 17
    let p ← SoftPWM.create out { frequency := 100, dutyCycle := 0.25 }
    check "不是硬體 PWM" !p.isHardware
    sleep 0.4
    let endNs ← IO.monoNanosNow
    let h ← b.history 17
    let frac := highFraction h endNs
    checkNear "高電位比例約 25%" frac 0.25 0.08
    check "約 40 個週期的切換" (h.size ≥ 50 && h.size ≤ 90) s!"{h.size} 次"
    p.setDutyCycle 1
    sleep 0.02
    checkEq "100% → 常高" (← b.level 17) true
    p.setDutyCycle 0
    sleep 0.02
    checkEq "0% → 常低" (← b.level 17) false
    let n := (← b.history 17).size
    sleep 0.05
    checkEq "0% 時沒有背景切換" (← b.history 17).size n
    checkThrows "頻率 0" (p.setFrequency 0) "頻率"
    p.close
    checkEq "close 釋放" (← b.isClaimed 17) false
    checkEq "splitPeriod" (SoftPWM.splitPeriod 100 0.25) (2500000, 7500000)

  section_ "硬體 PWM（假的 sysfs 目錄）" do
    let root ← IO.FS.createTempDir
    IO.FS.createDirAll (root / "pwmchip0")
    IO.FS.writeFile (root / "pwmchip0" / "npwm") "2\n"
    IO.FS.writeFile (root / "pwmchip0" / "export") ""
    IO.FS.writeFile (root / "pwmchip0" / "unexport") ""
    IO.FS.createDirAll (root / "pwmchip2")
    IO.FS.writeFile (root / "pwmchip2" / "npwm") "4\n"
    checkEq "Pi 4：GPIO18 → pwmchip0 通道 0" (← SysfsPWM.locate 18 false root) (some (root / "pwmchip0", 0))
    checkEq "Pi 5：GPIO18 → pwmchip2 通道 2" (← SysfsPWM.locate 18 true root) (some (root / "pwmchip2", 2))
    checkEq "GPIO17 沒有硬體 PWM" (← SysfsPWM.locate 17 false root) none
    checkEq "預設硬體 PWM 腳" (← SysfsPWM.hardwarePins) [18, 19]
    -- 模擬核心：export 寫入後建立 pwm1 目錄
    let chip := root / "pwmchip0"
    let kernel ← IO.asTask (prio := .dedicated) do
      for _ in [0:200] do
        if (← IO.FS.readFile (chip / "export")).trimAscii.toString == "1" then
          IO.FS.createDirAll (chip / "pwm1")
          for f in ["period", "duty_cycle", "enable"] do IO.FS.writeFile (chip / "pwm1" / f) "0"
          return
        IO.sleep 5
    let p ← SysfsPWM.open 19 chip 1 { frequency := 50, dutyCycle := 0.075 }
    discard <| IO.wait kernel
    let rd (f : String) : IO String := return (← IO.FS.readFile (chip / "pwm1" / f)).trimAscii.toString
    check "是硬體 PWM" p.isHardware
    checkEq "period 20ms" (← rd "period") "20000000"
    checkEq "duty_cycle 1.5ms" (← rd "duty_cycle") "1500000"
    checkEq "enable" (← rd "enable") "1"
    p.setFrequency 1000
    checkEq "改頻率：period" (← rd "period") "1000000"
    checkEq "改頻率：duty_cycle 跟著縮" (← rd "duty_cycle") "75000"
    p.setDutyCycle 0.5
    checkEq "改工作週期" (← rd "duty_cycle") "500000"
    p.close
    checkEq "close：enable 0" (← rd "enable") "0"
    checkEq "close：unexport" (← IO.FS.readFile (chip / "unexport")).trimAscii.toString "1"
    IO.FS.removeDirAll root

end LeanPi.Test.PWM
