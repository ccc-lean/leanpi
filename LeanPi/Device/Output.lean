import LeanPi.Core

/-!
# 數位輸出裝置：`DigitalOutputDevice`、`LED`、`Buzzer`

```lean
let led ← LED.new 17
led.on
sleep 1
led.off
led.blink (onTime := 0.5) (offTime := 0.5)   -- 背景閃爍
```
-/
namespace LeanPi

/-- 一隻數位輸出腳（gpiozero 的 `DigitalOutputDevice`）。 -/
structure DigitalOutputDevice where
  line : OutputLine
  /-- `true`：高電位 = 開；`false`：低電位 = 開（例如 LED 接在 3.3V 與腳之間）。 -/
  activeHigh : Bool
  bg : Background

namespace DigitalOutputDevice

def new (pin : Nat) (activeHigh := true) (initialValue := false) (factory : Option Factory := none) :
    IO DigitalOutputDevice := do
  let f ← resolveFactory factory
  let line ← f.output pin { initial := initialValue == activeHigh }
  return { line, activeHigh, bg := ← Background.new }

def pin (d : DigitalOutputDevice) : Nat := d.line.pin

/-- 不停止背景工作，直接寫邏輯值。 -/
def writeRaw (d : DigitalOutputDevice) (v : Bool) : IO Unit :=
  d.line.write (v == d.activeHigh)

/-- 設成開或關（會停止 `blink`）。 -/
def setValue (d : DigitalOutputDevice) (v : Bool) : IO Unit := do
  d.bg.stop
  d.writeRaw v

def on (d : DigitalOutputDevice) : IO Unit := d.setValue true
def off (d : DigitalOutputDevice) : IO Unit := d.setValue false

/-- 目前是開（`true`）還是關。 -/
def value (d : DigitalOutputDevice) : IO Bool := do
  return (← d.line.read) == d.activeHigh

def isActive (d : DigitalOutputDevice) : IO Bool := d.value

def toggle (d : DigitalOutputDevice) : IO Unit := do
  d.bg.stop
  d.writeRaw (!(← d.value))

/-- 閃爍：開 `onTime` 秒、關 `offTime` 秒，重複 `n` 次（`none` = 一直閃）。
`background := true` 時立刻回傳，在背景閃；呼叫 `on`、`off`、`close` 會停止。 -/
def blink (d : DigitalOutputDevice) (onTime := 1.0) (offTime := 1.0) (n : Option Nat := none)
    (background := true) : IO Unit := do
  let loop (running : IO Bool) : IO Unit := do
    let mut i := 0
    repeat
      if let some k := n then
        if i ≥ k then break
      unless ← running do break
      d.writeRaw true
      unless ← sleepWhile running onTime do break
      d.writeRaw false
      unless ← sleepWhile running offTime do break
      i := i + 1
  d.bg.start loop
  unless background do d.bg.join

/-- 停止背景工作、關掉輸出並釋放腳位。 -/
def close (d : DigitalOutputDevice) : IO Unit := do
  d.bg.stop
  try d.writeRaw false catch _ => pure ()
  d.line.close

end DigitalOutputDevice

/-- 一顆 LED。 -/
structure LED extends DigitalOutputDevice

namespace LED

def new (pin : Nat) (activeHigh := true) (initialValue := false) (factory : Option Factory := none) :
    IO LED := do
  return { toDigitalOutputDevice := ← DigitalOutputDevice.new pin activeHigh initialValue factory }

/-- LED 是不是亮著。 -/
def isLit (l : LED) : IO Bool := l.value

end LED

/-- 有源蜂鳴器（通電就響的那種；要發出不同音高請用 `TonalBuzzer`）。 -/
structure Buzzer extends DigitalOutputDevice

namespace Buzzer

def new (pin : Nat) (activeHigh := true) (initialValue := false) (factory : Option Factory := none) :
    IO Buzzer := do
  return { toDigitalOutputDevice := ← DigitalOutputDevice.new pin activeHigh initialValue factory }

/-- 嗶：響 `onTime` 秒、停 `offTime` 秒，重複 `n` 次。 -/
def beep (b : Buzzer) (onTime := 1.0) (offTime := 1.0) (n : Option Nat := none) (background := true) :
    IO Unit :=
  b.blink onTime offTime n background

end Buzzer

/-- 建立裝置、執行 `act`，結束時（即使出錯）一定 `close`。 -/
def withLED (pin : Nat) (act : LED → IO α) (activeHigh := true) (factory : Option Factory := none) :
    IO α := do
  let led ← LED.new pin activeHigh (factory := factory)
  try act led finally led.close

end LeanPi
