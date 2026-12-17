import LeanPi.Core

/-!
# 數位輸入裝置：`DigitalInputDevice`、`Button`

```lean
let btn ← Button.new 2          -- 按鈕一腳接 GPIO2，一腳接 GND（內部上拉）
btn.waitForPress
IO.println "按下了"
```
-/
namespace LeanPi

/-- 一隻數位輸入腳（gpiozero 的 `DigitalInputDevice`）。 -/
structure DigitalInputDevice where
  line : InputLine
  /-- 哪個實體電位代表「作用中」（按下、偵測到）。 -/
  activeState : Bool
  bg : Background

namespace DigitalInputDevice

/-- 決定偏壓與作用電位：
- `pullUp := some true`：內部上拉，低電位 = 作用中（按鈕接 GND）。
- `pullUp := some false`：內部下拉，高電位 = 作用中。
- `pullUp := none`：不設內部電阻（外部自己接），此時必須給 `activeState`。 -/
def resolveActive (pullUp : Option Bool) (activeState : Option Bool) : Except String (Bias × Bool) :=
  match pullUp, activeState with
  | some up, none => .ok (if up then .pullUp else .pullDown, !up)
  | some up, some a => .ok (if up then .pullUp else .pullDown, a)
  | none, some a => .ok (.disabled, a)
  | none, none => .error "leanpi: pullUp 為 none（浮接）時必須指定 activeState"

/-- 去彈跳秒數換成微秒。 -/
def bounceUs (bounceTime : Option Float) : Nat :=
  match bounceTime with
  | some t => if t ≤ 0 then 0 else (t * 1e6).toUInt64.toNat
  | none => 0

def new (pin : Nat) (pullUp : Option Bool := some false) (activeState : Option Bool := none)
    (bounceTime : Option Float := none) (factory : Option Factory := none) : IO DigitalInputDevice := do
  let (bias, act) ← IO.ofExcept (resolveActive pullUp activeState)
  let f ← resolveFactory factory
  let line ← f.input pin { bias, debounceUs := bounceUs bounceTime }
  return { line, activeState := act, bg := ← Background.new }

def pin (d : DigitalInputDevice) : Nat := d.line.pin

/-- 現在是不是作用中。 -/
def value (d : DigitalInputDevice) : IO Bool := do
  return (← d.line.read) == d.activeState

def isActive (d : DigitalInputDevice) : IO Bool := d.value

/-- 等到值變成 `target`；`timeout`（秒）到了回傳 `false`。 -/
def waitForValue (d : DigitalInputDevice) (target : Bool) (timeout : Option Float := none) : IO Bool := do
  let start ← IO.monoNanosNow
  let limit := timeout.map fun t => (max t 0 * 1e9).toUInt64.toNat
  repeat
    if (← d.value) == target then return true
    if let some l := limit then
      if (← IO.monoNanosNow) - start ≥ l then return false
    FFI.sleepUs 1000
  return false

/-- 等到作用中。 -/
def waitForActive (d : DigitalInputDevice) : IO Unit := discard <| d.waitForValue true none

def waitForInactive (d : DigitalInputDevice) : IO Unit := discard <| d.waitForValue false none

/-- 最多等 `seconds` 秒；等到回傳 `true`，逾時回傳 `false`。 -/
def waitForActiveFor (d : DigitalInputDevice) (seconds : Float) : IO Bool :=
  d.waitForValue true (some seconds)

def waitForInactiveFor (d : DigitalInputDevice) (seconds : Float) : IO Bool :=
  d.waitForValue false (some seconds)

def close (d : DigitalInputDevice) : IO Unit := do
  d.bg.stop
  d.line.close

end DigitalInputDevice

/-- 按鈕。預設一腳接 GPIO、一腳接 GND，用內部上拉電阻。 -/
structure Button extends DigitalInputDevice

namespace Button

def new (pin : Nat) (pullUp : Option Bool := some true) (activeState : Option Bool := none)
    (bounceTime : Option Float := none) (factory : Option Factory := none) : IO Button := do
  return { toDigitalInputDevice := ← DigitalInputDevice.new pin pullUp activeState bounceTime factory }

def isPressed (b : Button) : IO Bool := b.value

/-- 等到按下。 -/
def waitForPress (b : Button) : IO Unit := b.waitForActive

def waitForRelease (b : Button) : IO Unit := b.waitForInactive

/-- 最多等 `seconds` 秒；按下回傳 `true`，逾時回傳 `false`。 -/
def waitForPressFor (b : Button) (seconds : Float) : IO Bool := b.waitForActiveFor seconds

def waitForReleaseFor (b : Button) (seconds : Float) : IO Bool := b.waitForInactiveFor seconds

end Button

def withButton (pin : Nat) (act : Button → IO α) (pullUp : Option Bool := some true)
    (factory : Option Factory := none) : IO α := do
  let b ← Button.new pin pullUp (factory := factory)
  try act b finally b.close

end LeanPi
