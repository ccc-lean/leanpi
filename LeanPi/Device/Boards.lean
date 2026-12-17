import LeanPi.Device.Output
import LeanPi.Device.PWM

/-!
# 複合輸出裝置：`RGBLED`、`LEDBoard`、`LEDBarGraph`、`TrafficLights`

```lean
let rgb ← RGBLED.new 9 10 11
rgb.setColor (1, 0.5, 0)            -- 橘色
rgb.pulse (onColor := (0, 0, 1))    -- 藍色呼吸燈

let bar ← LEDBarGraph.new [5, 6, 13, 19, 26]
bar.setValue 0.6                    -- 亮前三顆

let lights ← TrafficLights.new 2 3 4
lights.green.on
```
-/
namespace LeanPi

/-- 複合裝置裡的一路輸出：PWM（0.0–1.0）或數位（只能 0 或 1）。 -/
structure OutputChannel where
  pin : Nat
  isPWM : Bool
  /-- 直接寫值，不檢查。 -/
  write : Float → IO Unit
  get : IO Float
  close : IO Unit
  deriving Inhabited

namespace OutputChannel

def new (pin : Nat) (pwm : Bool) (activeHigh : Bool) (initial : Float) (f : Factory) : IO OutputChannel := do
  if pwm then
    let d ← PWMOutputDevice.new pin activeHigh initial (factory := some f)
    return { pin, isPWM := true, write := d.writeRaw, get := d.value, close := d.close }
  else
    let d ← DigitalOutputDevice.new pin activeHigh (initial ≥ 0.5) (factory := some f)
    return { pin, isPWM := false, write := fun v => d.writeRaw (v ≥ 0.5),
             get := return if ← d.value then 1 else 0, close := d.close }

/-- 檢查值：0.0–1.0；沒有 PWM 時只能 0 或 1。 -/
def check (c : OutputChannel) (v : Float) : IO Unit := do
  unless 0 ≤ v && v ≤ 1 do throw <| IO.userError s!"leanpi: GPIO{c.pin} 的值必須在 0.0–1.0（收到 {v}）"
  unless c.isPWM || v == 0 || v == 1 do
    throw <| IO.userError s!"leanpi: GPIO{c.pin} 沒有用 PWM，只能設 0 或 1（收到 {v}；建構時加 pwm := true）"

end OutputChannel

/-- 依序打開多路輸出；中途失敗就關掉已經打開的。 -/
def openChannels (pins : List Nat) (pwm activeHigh : Bool) (initial : Float) (factory : Option Factory) :
    IO (Array OutputChannel) := do
  let f ← resolveFactory factory
  let mut out := #[]
  for p in pins do
    try out := out.push (← OutputChannel.new p pwm activeHigh initial f)
    catch e =>
      for c in out do c.close
      throw e
  return out

/-- 依步驟 `(值, 秒數)` 反覆輸出 `n` 次（`none` = 一直重複）。 -/
def runSteps (bg : Background) (steps : Array (α × Float)) (write : α → IO Unit) (n : Option Nat)
    (background : Bool) : IO Unit := do
  let loop (running : IO Bool) : IO Unit := do
    let mut i := 0
    let mut stop := false
    repeat
      if let some k := n then
        if i ≥ k then break
      for (v, t) in steps do
        unless ← running do stop := true; break
        write v
        unless ← sleepWhile running t do stop := true; break
      if stop then break
      i := i + 1
  bg.start loop
  unless background do bg.join

/-! ## RGBLED -/

/-- 顏色：紅、綠、藍，各 0.0–1.0。 -/
abbrev Color := Float × Float × Float

namespace Color

def lerp (a b : Color) (t : Float) : Color :=
  (a.1 + (b.1 - a.1) * t, a.2.1 + (b.2.1 - a.2.1) * t, a.2.2 + (b.2.2 - a.2.2) * t)

private def hexDigit (c : Char) : Option Nat :=
  if '0' ≤ c && c ≤ '9' then some (c.toNat - '0'.toNat)
  else if 'a' ≤ c && c ≤ 'f' then some (c.toNat - 'a'.toNat + 10)
  else if 'A' ≤ c && c ≤ 'F' then some (c.toNat - 'A'.toNat + 10)
  else none

/-- `"#ff8000"`、`"ff8000"` 或 `"#f80"`。 -/
def ofHex (s : String) : Option Color := do
  let cs := (if s.startsWith "#" then (s.drop 1).toString else s).toList
  let ds ← cs.mapM hexDigit
  match ds with
  | [r1, r2, g1, g2, b1, b2] => some ((r1 * 16 + r2).toFloat / 255, (g1 * 16 + g2).toFloat / 255, (b1 * 16 + b2).toFloat / 255)
  | [r, g, b] => some ((r * 17).toFloat / 255, (g * 17).toFloat / 255, (b * 17).toFloat / 255)
  | _ => none

/-- 常用顏色名稱（英文）。 -/
def named : List (String × Color) :=
  [("black", (0, 0, 0)), ("off", (0, 0, 0)), ("white", (1, 1, 1)), ("red", (1, 0, 0)), ("green", (0, 1, 0)),
   ("blue", (0, 0, 1)), ("yellow", (1, 1, 0)), ("cyan", (0, 1, 1)), ("magenta", (1, 0, 1)),
   ("orange", (1, 0.5, 0)), ("purple", (0.5, 0, 0.5)), ("pink", (1, 0.75, 0.8))]

/-- 名稱或十六進位。 -/
def parse (s : String) : Option Color :=
  (named.lookup s.toLower) <|> ofHex s

end Color

/-- 三色 LED（gpiozero 的 `RGBLED`）。共陰極（共用腳接 GND）用 `activeHigh := true`，
共陽極（共用腳接 3.3V）用 `activeHigh := false`。 -/
structure RGBLED where
  red : OutputChannel
  green : OutputChannel
  blue : OutputChannel
  bg : Background

namespace RGBLED

def new (red green blue : Nat) (activeHigh := true) (initialColor : Color := (0, 0, 0)) (pwm := true)
    (factory : Option Factory := none) : IO RGBLED := do
  let cs ← openChannels [red, green, blue] pwm activeHigh 0 factory
  let led : RGBLED := { red := cs[0]!, green := cs[1]!, blue := cs[2]!, bg := ← Background.new }
  try
    for (c, v) in [(led.red, initialColor.1), (led.green, initialColor.2.1), (led.blue, initialColor.2.2)] do
      c.check v
      c.write v
  catch e =>
    for c in cs do c.close
    throw e
  return led

def channels (l : RGBLED) : List OutputChannel := [l.red, l.green, l.blue]

private def writeColor (l : RGBLED) (c : Color) : IO Unit := do
  l.red.write c.1; l.green.write c.2.1; l.blue.write c.2.2

def color (l : RGBLED) : IO Color :=
  return (← l.red.get, ← l.green.get, ← l.blue.get)

/-- 設顏色（會停止 `blink`、`pulse`）。 -/
def setColor (l : RGBLED) (c : Color) : IO Unit := do
  l.red.check c.1; l.green.check c.2.1; l.blue.check c.2.2
  l.bg.stop
  l.writeColor c

/-- 用名稱（`"orange"`）或十六進位（`"#ff8000"`）設顏色。 -/
def setColorName (l : RGBLED) (s : String) : IO Unit := do
  let some c := Color.parse s | throw <| IO.userError s!"leanpi: 不認得的顏色 {s}"
  l.setColor c

def on (l : RGBLED) : IO Unit := l.setColor (1, 1, 1)
def off (l : RGBLED) : IO Unit := l.setColor (0, 0, 0)

/-- 每個顏色反過來（`x` 變成 `1 - x`）。 -/
def toggle (l : RGBLED) : IO Unit := do
  let (r, g, b) ← l.color
  l.setColor (1 - r, 1 - g, 1 - b)

def isLit (l : RGBLED) : IO Bool := do
  let (r, g, b) ← l.color
  return r > 0 || g > 0 || b > 0

def setRed (l : RGBLED) (v : Float) : IO Unit := do let (_, g, b) ← l.color; l.setColor (v, g, b)
def setGreen (l : RGBLED) (v : Float) : IO Unit := do let (r, _, b) ← l.color; l.setColor (r, v, b)
def setBlue (l : RGBLED) (v : Float) : IO Unit := do let (r, g, _) ← l.color; l.setColor (r, g, v)

/-- 在 `offColor` 與 `onColor` 之間閃爍，可以漸變（漸變要 PWM）。 -/
def blink (l : RGBLED) (onTime := 1.0) (offTime := 1.0) (fadeInTime := 0.0) (fadeOutTime := 0.0)
    (onColor : Color := (1, 1, 1)) (offColor : Color := (0, 0, 0)) (n : Option Nat := none)
    (background := true) : IO Unit := do
  if (fadeInTime > 0 || fadeOutTime > 0) && !l.red.isPWM then
    throw <| IO.userError "leanpi: 漸變要用 PWM（建構時 pwm := true）"
  for c in [onColor, offColor] do
    l.red.check c.1; l.green.check c.2.1; l.blue.check c.2.2
  let steps := (blinkCycle onTime offTime fadeInTime fadeOutTime).map fun (v, t) => (Color.lerp offColor onColor v, t)
  runSteps l.bg steps l.writeColor n background

/-- 呼吸燈：在 `offColor` 與 `onColor` 之間漸變。 -/
def pulse (l : RGBLED) (fadeInTime := 1.0) (fadeOutTime := 1.0) (onColor : Color := (1, 1, 1))
    (offColor : Color := (0, 0, 0)) (n : Option Nat := none) (background := true) : IO Unit :=
  l.blink 0 0 fadeInTime fadeOutTime onColor offColor n background

def close (l : RGBLED) : IO Unit := do
  l.bg.stop
  for c in l.channels do c.close

end RGBLED

/-! ## LEDBoard -/

/-- 一排 LED，一起或各別控制（gpiozero 的 `LEDBoard`）。 -/
structure LEDBoard where
  leds : Array OutputChannel
  bg : Background

namespace LEDBoard

def new (pins : List Nat) (pwm := false) (activeHigh := true) (initialValue := 0.0)
    (factory : Option Factory := none) : IO LEDBoard := do
  if pins.isEmpty then throw <| IO.userError "leanpi: LEDBoard 至少要一隻腳"
  return { leds := ← openChannels pins pwm activeHigh initialValue factory, bg := ← Background.new }

def size (b : LEDBoard) : Nat := b.leds.size
def pins (b : LEDBoard) : List Nat := b.leds.toList.map (·.pin)

/-- 每顆 LED 的值（數位時是 0 或 1）。 -/
def value (b : LEDBoard) : IO (List Float) := b.leds.toList.mapM (·.get)

private def writeAll (b : LEDBoard) (vs : List Float) : IO Unit := do
  for (c, v) in b.leds.toList.zip vs do c.write v

/-- 一次設全部（會停止 `blink`）。長度要等於 LED 數。 -/
def setValue (b : LEDBoard) (vs : List Float) : IO Unit := do
  unless vs.length == b.size do
    throw <| IO.userError s!"leanpi: LEDBoard 有 {b.size} 顆 LED，收到 {vs.length} 個值"
  for (c, v) in b.leds.toList.zip vs do c.check v
  b.bg.stop
  b.writeAll vs

private def indexCheck (b : LEDBoard) (is : List Nat) : IO Unit := do
  for i in is do
    unless i < b.size do throw <| IO.userError s!"leanpi: LEDBoard 只有 {b.size} 顆 LED（索引 {i}）"

/-- 打開 `indices` 這幾顆（從 0 開始）；空串列 = 全部。 -/
def on (b : LEDBoard) (indices : List Nat := []) : IO Unit := do
  b.indexCheck indices
  b.bg.stop
  for (c, i) in b.leds.toList.zipIdx do
    if indices.isEmpty || indices.contains i then c.write 1

def off (b : LEDBoard) (indices : List Nat := []) : IO Unit := do
  b.indexCheck indices
  b.bg.stop
  for (c, i) in b.leds.toList.zipIdx do
    if indices.isEmpty || indices.contains i then c.write 0

def toggle (b : LEDBoard) (indices : List Nat := []) : IO Unit := do
  b.indexCheck indices
  b.bg.stop
  for (c, i) in b.leds.toList.zipIdx do
    if indices.isEmpty || indices.contains i then c.write (1 - (← c.get))

/-- 第 `i` 顆的值。 -/
def get (b : LEDBoard) (i : Nat) : IO Float := do
  b.indexCheck [i]
  b.leds[i]!.get

def isLit (b : LEDBoard) : IO Bool := return (← b.value).any (· > 0)

/-- 全部一起閃。 -/
def blink (b : LEDBoard) (onTime := 1.0) (offTime := 1.0) (fadeInTime := 0.0) (fadeOutTime := 0.0)
    (n : Option Nat := none) (background := true) : IO Unit := do
  if (fadeInTime > 0 || fadeOutTime > 0) && !b.leds[0]!.isPWM then
    throw <| IO.userError "leanpi: 漸變要用 PWM（建構時 pwm := true）"
  let k := b.size
  let steps := (blinkCycle onTime offTime fadeInTime fadeOutTime).map fun (v, t) => (List.replicate k v, t)
  runSteps b.bg steps b.writeAll n background

/-- 跑馬燈：一次亮一顆，每顆 `interval` 秒，`n` 輪。 -/
def chase (b : LEDBoard) (interval := 0.2) (n : Option Nat := none) (background := true) : IO Unit := do
  let k := b.size
  let steps := (Array.range k).map fun i => ((List.range k).map fun j => if i == j then 1.0 else 0.0, interval)
  runSteps b.bg steps b.writeAll n background

def close (b : LEDBoard) : IO Unit := do
  b.bg.stop
  for c in b.leds do c.close

end LEDBoard

/-! ## LEDBarGraph -/

/-- LED 長條圖（gpiozero 的 `LEDBarGraph`）：值 0.0–1.0 從第一顆往後亮，負值從最後一顆往前亮。 -/
structure LEDBarGraph extends LEDBoard where
  current : IO.Ref Float

namespace LEDBarGraph

/-- 值 `v`（−1.0–1.0）時每顆 LED 的值。PWM 時最後一顆亮部分亮度；數位時只亮滿格的。 -/
def levels (count : Nat) (pwm : Bool) (v : Float) : List Float :=
  let a := v.abs
  let vals := (List.range count).map fun i =>
    if pwm then clampF (count.toFloat * a - i.toFloat) 0 1
    else if a * count.toFloat ≥ (i + 1).toFloat - 1e-9 then 1 else 0
  if v < 0 then vals.reverse else vals

def new (pins : List Nat) (pwm := false) (activeHigh := true) (initialValue := 0.0)
    (factory : Option Factory := none) : IO LEDBarGraph := do
  unless -1 ≤ initialValue && initialValue ≤ 1 do
    throw <| IO.userError "leanpi: LEDBarGraph 的值必須在 -1.0–1.0"
  let b ← LEDBoard.new pins pwm activeHigh 0 factory
  let g : LEDBarGraph := { toLEDBoard := b, current := ← IO.mkRef 0 }
  for (c, v) in b.leds.toList.zip (levels b.size pwm initialValue) do c.write v
  g.current.set initialValue
  return g

def value (g : LEDBarGraph) : IO Float := g.current.get

def setValue (g : LEDBarGraph) (v : Float) : IO Unit := do
  unless -1 ≤ v && v ≤ 1 do throw <| IO.userError s!"leanpi: LEDBarGraph 的值必須在 -1.0–1.0（收到 {v}）"
  g.bg.stop
  let isPWM := g.leds[0]!.isPWM
  for (c, x) in g.leds.toList.zip (levels g.size isPWM v) do c.write x
  g.current.set v

/-- 亮了幾顆（PWM 時可以有小數）。 -/
def litCount (g : LEDBarGraph) : IO Float :=
  return (← g.value).abs * g.size.toFloat

def close (g : LEDBarGraph) : IO Unit := g.toLEDBoard.close

end LEDBarGraph

/-! ## TrafficLights -/

/-- 紅綠燈（gpiozero 的 `TrafficLights`）：`red`、`amber`、`green` 三顆 LED。 -/
structure TrafficLights where
  red : LED
  amber : LED
  green : LED

namespace TrafficLights

def new (red amber green : Nat) (activeHigh := true) (factory : Option Factory := none) : IO TrafficLights := do
  let r ← LED.new red activeHigh (factory := factory)
  let a ← try LED.new amber activeHigh (factory := factory) catch e => do r.close; throw e
  let g ← try LED.new green activeHigh (factory := factory) catch e => do r.close; a.close; throw e
  return { red := r, amber := a, green := g }

/-- 黃燈（`amber` 的別名）。 -/
def yellow (t : TrafficLights) : LED := t.amber

/-- (紅, 黃, 綠) 是否亮。 -/
def value (t : TrafficLights) : IO (Bool × Bool × Bool) :=
  return (← t.red.value, ← t.amber.value, ← t.green.value)

def setValue (t : TrafficLights) (v : Bool × Bool × Bool) : IO Unit := do
  t.red.setValue v.1; t.amber.setValue v.2.1; t.green.setValue v.2.2

/-- 只亮一顆：`"red"`、`"amber"`（或 `"yellow"`）、`"green"`。 -/
def setLight (t : TrafficLights) (light : String) : IO Unit := do
  match light with
  | "red" => t.setValue (true, false, false)
  | "amber" | "yellow" => t.setValue (false, true, false)
  | "green" => t.setValue (false, false, true)
  | _ => throw <| IO.userError s!"leanpi: 紅綠燈只有 red、amber（yellow）、green（收到 {light}）"

def off (t : TrafficLights) : IO Unit := t.setValue (false, false, false)
def on (t : TrafficLights) : IO Unit := t.setValue (true, true, true)

/-- 照英國的順序走一輪：綠 → 黃 → 紅 → 紅黃 → 綠，每段秒數可設。 -/
def cycle (t : TrafficLights) (greenTime := 3.0) (amberTime := 1.0) (redTime := 3.0) (redAmberTime := 1.0) :
    IO Unit := do
  t.setValue (false, false, true); sleep greenTime
  t.setValue (false, true, false); sleep amberTime
  t.setValue (true, false, false); sleep redTime
  t.setValue (true, true, false); sleep redAmberTime
  t.setValue (false, false, true)

def close (t : TrafficLights) : IO Unit := do
  t.red.close; t.amber.close; t.green.close

end TrafficLights

end LeanPi
