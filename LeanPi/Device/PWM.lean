import LeanPi.Core

/-!
# PWM 裝置：`PWMOutputDevice`、`PWMLED`、`TonalBuzzer`、`Servo`、`AngularServo`、`Motor`

```lean
let led ← PWMLED.new 18
led.setValue 0.3                 -- 30% 亮度
led.pulse (fadeInTime := 1) (fadeOutTime := 1)   -- 呼吸燈（背景）

let servo ← AngularServo.new 19
servo.setAngle 45
```

GPIO18、GPIO19 在 `dtoverlay=pwm-2chan` 下用硬體 PWM，其他腳用軟體 PWM。
-/
namespace LeanPi

/-- 限制在 `[lo, hi]`。 -/
def clampF (x lo hi : Float) : Float := if x < lo then lo else if x > hi then hi else x

/-- 漸變的步驟：從 `a` 到 `b`，共 `time` 秒，每秒 `fps` 步。回傳 (值, 這一步停留秒數)。 -/
def fadeSteps (a b time : Float) (fps : Nat := 25) : Array (Float × Float) := Id.run do
  if time ≤ 0 then return #[(b, 0)]
  let n := max 1 (time * fps.toFloat).ceil.toUInt64.toNat
  let dt := time / n.toFloat
  let mut out := #[]
  for i in [1:n+1] do
    out := out.push (a + (b - a) * i.toFloat / n.toFloat, dt)
  return out

/-- `blink` 一個週期的步驟（含漸亮漸暗）：(值, 停留秒數)。 -/
def blinkCycle (onTime offTime fadeInTime fadeOutTime : Float) (fps : Nat := 25) : Array (Float × Float) :=
  let up := if fadeInTime > 0 then fadeSteps 0 1 fadeInTime fps else #[]
  let down := if fadeOutTime > 0 then fadeSteps 1 0 fadeOutTime fps else #[]
  let on := if onTime > 0 then #[(1.0, onTime)] else #[]
  let off := if offTime > 0 then #[(0.0, offTime)] else #[]
  up ++ on ++ down ++ off

/-- 一隻 PWM 輸出腳，值 0.0–1.0（gpiozero 的 `PWMOutputDevice`）。 -/
structure PWMOutputDevice where
  pwm : PWMLine
  activeHigh : Bool
  bg : Background

namespace PWMOutputDevice

def new (pin : Nat) (activeHigh := true) (initialValue := 0.0) (frequency := 100.0)
    (factory : Option Factory := none) : IO PWMOutputDevice := do
  let f ← resolveFactory factory
  let v := clampF initialValue 0 1
  let pwm ← f.pwm pin { frequency, dutyCycle := if activeHigh then v else 1 - v }
  return { pwm, activeHigh, bg := ← Background.new }

def pin (d : PWMOutputDevice) : Nat := d.pwm.pin

def isHardware (d : PWMOutputDevice) : Bool := d.pwm.isHardware

/-- 不停止背景工作，直接設值。 -/
def writeRaw (d : PWMOutputDevice) (v : Float) : IO Unit :=
  let v := clampF v 0 1
  d.pwm.setDutyCycle (if d.activeHigh then v else 1 - v)

/-- 設值（0.0 = 關，1.0 = 全開）；會停止 `blink`、`pulse`。 -/
def setValue (d : PWMOutputDevice) (v : Float) : IO Unit := do
  d.bg.stop
  d.writeRaw v

def value (d : PWMOutputDevice) : IO Float := do
  let dc ← d.pwm.dutyCycle
  return if d.activeHigh then dc else 1 - dc

def on (d : PWMOutputDevice) : IO Unit := d.setValue 1
def off (d : PWMOutputDevice) : IO Unit := d.setValue 0
def isActive (d : PWMOutputDevice) : IO Bool := return (← d.value) > 0

def toggle (d : PWMOutputDevice) : IO Unit := do
  d.setValue (1 - (← d.value))

def frequency (d : PWMOutputDevice) : IO Float := d.pwm.frequency
def setFrequency (d : PWMOutputDevice) (f : Float) : IO Unit := d.pwm.setFrequency f

/-- 依步驟反覆輸出 `n` 次（`none` = 一直重複）。 -/
def runCycle (d : PWMOutputDevice) (steps : Array (Float × Float)) (n : Option Nat) (background : Bool) :
    IO Unit := do
  let loop (running : IO Bool) : IO Unit := do
    let mut i := 0
    let mut stop := false
    repeat
      if let some k := n then
        if i ≥ k then break
      for (v, t) in steps do
        unless ← running do stop := true; break
        d.writeRaw v
        unless ← sleepWhile running t do stop := true; break
      if stop then break
      i := i + 1
  d.bg.start loop
  unless background do d.bg.join

/-- 閃爍，可以有漸亮 `fadeInTime`、漸暗 `fadeOutTime`（秒）。 -/
def blink (d : PWMOutputDevice) (onTime := 1.0) (offTime := 1.0) (fadeInTime := 0.0) (fadeOutTime := 0.0)
    (n : Option Nat := none) (background := true) : IO Unit :=
  d.runCycle (blinkCycle onTime offTime fadeInTime fadeOutTime) n background

/-- 呼吸燈：漸亮 `fadeInTime` 秒、漸暗 `fadeOutTime` 秒。 -/
def pulse (d : PWMOutputDevice) (fadeInTime := 1.0) (fadeOutTime := 1.0) (n : Option Nat := none)
    (background := true) : IO Unit :=
  d.blink 0 0 fadeInTime fadeOutTime n background

def close (d : PWMOutputDevice) : IO Unit := do
  d.bg.stop
  try d.writeRaw 0 catch _ => pure ()
  d.pwm.close

end PWMOutputDevice

/-- 可調亮度的 LED。 -/
structure PWMLED extends PWMOutputDevice

namespace PWMLED

def new (pin : Nat) (activeHigh := true) (initialValue := 0.0) (frequency := 100.0)
    (factory : Option Factory := none) : IO PWMLED := do
  return { toPWMOutputDevice := ← PWMOutputDevice.new pin activeHigh initialValue frequency factory }

def isLit (l : PWMLED) : IO Bool := l.isActive
def brightness (l : PWMLED) : IO Float := l.value
def setBrightness (l : PWMLED) (v : Float) : IO Unit := l.setValue v

end PWMLED

/-- 一個音高（Hz）。 -/
structure Tone where
  frequency : Float
  deriving Repr, Inhabited

namespace Tone

/-- MIDI 音符編號（A4 = 69 = 440 Hz）。 -/
def midi (n : Nat) : Tone := { frequency := 440 * Float.pow 2 ((n.toFloat - 69) / 12) }

/-- 音名換成 MIDI 編號，例如 `"A4"` → 69、`"C#5"` → 73、`"Bb3"` → 58。 -/
def noteToMidi (s : String) : Option Nat := do
  let cs := s.toList
  let letter ← cs.head?
  let base ← match letter.toUpper with
    | 'C' => some 0 | 'D' => some 2 | 'E' => some 4 | 'F' => some 5
    | 'G' => some 7 | 'A' => some 9 | 'B' => some 11 | _ => none
  let rest := cs.drop 1
  let (shift, rest) : Int × List Char := match rest with
    | '#' :: r => (1, r)
    | '♯' :: r => (1, r)
    | 'b' :: r => (-1, r)
    | '♭' :: r => (-1, r)
    | r => (0, r)
  let (neg, digits) := match rest with
    | '-' :: r => (true, r)
    | r => (false, r)
  let oct ← (String.ofList digits).toNat?
  let octave : Int := if neg then -(oct : Int) else oct
  let m : Int := 12 * (octave + 1) + base + shift
  if m < 0 then none else some m.toNat

/-- 音名換成音高，例如 `Tone.note "A4"`。 -/
def note (s : String) : Option Tone := (noteToMidi s).map midi

end Tone

/-- 無源蜂鳴器：可以發出不同音高（gpiozero 的 `TonalBuzzer`）。 -/
structure TonalBuzzer extends PWMOutputDevice where
  playing : IO.Ref (Option Tone)

namespace TonalBuzzer

def new (pin : Nat) (factory : Option Factory := none) : IO TonalBuzzer := do
  return { toPWMOutputDevice := ← PWMOutputDevice.new pin (frequency := 440) (factory := factory),
           playing := ← IO.mkRef none }

/-- 發出 `t` 的聲音（工作週期 50%）。 -/
def play (b : TonalBuzzer) (t : Tone) : IO Unit := do
  b.bg.stop
  b.pwm.setFrequency t.frequency
  b.writeRaw 0.5
  b.playing.set (some t)

/-- 用音名發聲，例如 `b.playNote "C4"`。 -/
def playNote (b : TonalBuzzer) (s : String) : IO Unit := do
  match Tone.note s with
  | some t => b.play t
  | none => throw <| IO.userError s!"leanpi: 看不懂的音名 {s}"

def stop (b : TonalBuzzer) : IO Unit := do
  b.writeRaw 0
  b.playing.set none

def tone (b : TonalBuzzer) : IO (Option Tone) := b.playing.get

/-- 依序演奏 (音名, 秒數)；音名 `""` 表示休止。 -/
def playMelody (b : TonalBuzzer) (notes : List (String × Float)) : IO Unit := do
  for (n, t) in notes do
    if n.isEmpty then b.stop else b.playNote n
    sleep t
  b.stop

end TonalBuzzer

/-- 伺服馬達的設定與換算（純函式，方便測試）。 -/
structure ServoConfig where
  /-- 最小脈寬（秒），對應值 -1。 -/
  minPulseWidth : Float := 0.001
  /-- 最大脈寬（秒），對應值 1。 -/
  maxPulseWidth : Float := 0.002
  /-- 一個週期（秒），一般伺服是 20 毫秒（50 Hz）。 -/
  frameWidth : Float := 0.02
  deriving Repr, Inhabited

namespace ServoConfig

/-- 值 -1…1 對應的脈寬（秒）。 -/
def pulseWidth (c : ServoConfig) (v : Float) : Float :=
  c.minPulseWidth + (clampF v (-1) 1 + 1) / 2 * (c.maxPulseWidth - c.minPulseWidth)

/-- 值 -1…1 對應的工作週期。 -/
def dutyCycle (c : ServoConfig) (v : Float) : Float := c.pulseWidth v / c.frameWidth

/-- 工作週期換回值。 -/
def valueOfDuty (c : ServoConfig) (d : Float) : Float :=
  (d * c.frameWidth - c.minPulseWidth) / (c.maxPulseWidth - c.minPulseWidth) * 2 - 1

end ServoConfig

/-- 伺服馬達，值 -1（一端）…0（中間）…1（另一端）。 -/
structure Servo where
  pwm : PWMLine
  config : ServoConfig
  /-- `none` 表示已脫離（不送脈衝，伺服可以用手轉動）。 -/
  current : IO.Ref (Option Float)

namespace Servo

def new (pin : Nat) (initialValue : Option Float := some 0) (minPulseWidth := 0.001)
    (maxPulseWidth := 0.002) (frameWidth := 0.02) (factory : Option Factory := none) : IO Servo := do
  if minPulseWidth ≥ maxPulseWidth then
    throw <| IO.userError "leanpi: Servo 的 minPulseWidth 必須小於 maxPulseWidth"
  if maxPulseWidth ≥ frameWidth then
    throw <| IO.userError "leanpi: Servo 的 maxPulseWidth 必須小於 frameWidth"
  let config : ServoConfig := { minPulseWidth, maxPulseWidth, frameWidth }
  let f ← resolveFactory factory
  let duty := match initialValue with | some v => config.dutyCycle v | none => 0
  let pwm ← f.pwm pin { frequency := 1 / frameWidth, dutyCycle := duty }
  return { pwm, config, current := ← IO.mkRef (initialValue.map (clampF · (-1) 1)) }

def pin (s : Servo) : Nat := s.pwm.pin

/-- 設定位置 -1…1；`none` 表示脫離。 -/
def setValue (s : Servo) (v : Option Float) : IO Unit := do
  match v with
  | some x =>
    let x := clampF x (-1) 1
    s.pwm.setDutyCycle (s.config.dutyCycle x)
    s.current.set (some x)
  | none =>
    s.pwm.setDutyCycle 0
    s.current.set none

def value (s : Servo) : IO (Option Float) := s.current.get

def min (s : Servo) : IO Unit := s.setValue (some (-1))
def mid (s : Servo) : IO Unit := s.setValue (some 0)
def max (s : Servo) : IO Unit := s.setValue (some 1)
def detach (s : Servo) : IO Unit := s.setValue none

/-- 目前的脈寬（秒）；脫離時為 `none`。 -/
def pulseWidth (s : Servo) : IO (Option Float) := do
  return (← s.current.get).map s.config.pulseWidth

def close (s : Servo) : IO Unit := do
  try s.pwm.setDutyCycle 0 catch _ => pure ()
  s.pwm.close

end Servo

/-- 以角度控制的伺服馬達（預設 -90°…90°）。 -/
structure AngularServo extends Servo where
  minAngle : Float
  maxAngle : Float

namespace AngularServo

/-- 角度換成伺服值 -1…1。 -/
def valueOfAngle (minAngle maxAngle a : Float) : Float :=
  (clampF a (Min.min minAngle maxAngle) (Max.max minAngle maxAngle) - minAngle) / (maxAngle - minAngle) * 2 - 1

def angleOfValue (minAngle maxAngle v : Float) : Float :=
  minAngle + (v + 1) / 2 * (maxAngle - minAngle)

def new (pin : Nat) (initialAngle : Option Float := some 0) (minAngle := -90.0) (maxAngle := 90.0)
    (minPulseWidth := 0.001) (maxPulseWidth := 0.002) (frameWidth := 0.02)
    (factory : Option Factory := none) : IO AngularServo := do
  if minAngle == maxAngle then throw <| IO.userError "leanpi: minAngle 與 maxAngle 不能相同"
  let s ← Servo.new pin (initialAngle.map (valueOfAngle minAngle maxAngle ·)) minPulseWidth maxPulseWidth
    frameWidth factory
  return { toServo := s, minAngle, maxAngle }

def setAngle (s : AngularServo) (a : Float) : IO Unit :=
  s.setValue (some (valueOfAngle s.minAngle s.maxAngle a))

def angle (s : AngularServo) : IO (Option Float) := do
  return (← s.value).map (angleOfValue s.minAngle s.maxAngle ·)

end AngularServo

/-- 直流馬達（接 H 橋，例如 L298N、DRV8833）：`forward`、`backward` 兩腳。 -/
structure Motor where
  fwd : PWMOutputDevice
  bwd : PWMOutputDevice

namespace Motor

def new (forward backward : Nat) (frequency := 100.0) (factory : Option Factory := none) : IO Motor := do
  let fwd ← PWMOutputDevice.new forward (frequency := frequency) (factory := factory)
  let bwd ← try PWMOutputDevice.new backward (frequency := frequency) (factory := factory)
    catch e => fwd.close; throw e
  return { fwd, bwd }

/-- 速度 -1（全速後退）…0（停）…1（全速前進）。 -/
def setValue (m : Motor) (v : Float) : IO Unit := do
  let v := clampF v (-1) 1
  if v ≥ 0 then
    m.bwd.setValue 0; m.fwd.setValue v
  else
    m.fwd.setValue 0; m.bwd.setValue (-v)

def value (m : Motor) : IO Float := do
  return (← m.fwd.value) - (← m.bwd.value)

def forward (m : Motor) (speed := 1.0) : IO Unit := m.setValue (clampF speed 0 1)
def backward (m : Motor) (speed := 1.0) : IO Unit := m.setValue (-(clampF speed 0 1))
def stop (m : Motor) : IO Unit := m.setValue 0
def reverse (m : Motor) : IO Unit := do m.setValue (-(← m.value))
def isActive (m : Motor) : IO Bool := return (← m.value) != 0

def close (m : Motor) : IO Unit := do
  m.fwd.close
  m.bwd.close

end Motor

end LeanPi
