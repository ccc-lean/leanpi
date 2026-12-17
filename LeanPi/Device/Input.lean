import LeanPi.Core

/-!
# 數位輸入裝置：`DigitalInputDevice`、`Button`、`MotionSensor`、`LineSensor`

輸入腳一律開啟核心的邊緣偵測。每個輸入裝置有一個背景執行緒讀事件、更新狀態、呼叫回呼，
所以很短的按壓也不會漏掉，回呼也不需要自己輪詢。

```lean
let btn ← Button.new 2 (bounceTime := some 0.05)
btn.whenPressed (IO.println "按下")
btn.whenHeld (IO.println "按住一秒了")
btn.waitForPress
```
-/
namespace LeanPi

/-- 輸入裝置的狀態，由背景執行緒依邊緣事件更新。 -/
structure InputState where
  active : Bool := false
  /-- 進入作用中的次數。 -/
  activations : Nat := 0
  deactivations : Nat := 0
  /-- 最後一次改變的時間（CLOCK_MONOTONIC 奈秒）。 -/
  lastChangeNs : Nat := 0
  /-- 最後一次進入／離開作用中的時間（奈秒）。 -/
  lastActivationNs : Nat := 0
  lastDeactivationNs : Nat := 0
  /-- 這次作用中已經觸發了幾次 `whenHeld`。 -/
  heldFired : Nat := 0
  deriving Inhabited

/-- 回呼。 -/
structure InputHandlers where
  activated : Option (IO Unit) := none
  deactivated : Option (IO Unit) := none
  held : Option (IO Unit) := none
  deriving Inhabited

/-- 一隻數位輸入腳（gpiozero 的 `DigitalInputDevice`）。 -/
structure DigitalInputDevice where
  line : InputLine
  /-- 哪個實體電位代表「作用中」（按下、偵測到）。 -/
  activeState : Bool
  state : IO.Ref InputState
  handlers : IO.Ref InputHandlers
  /-- 按住多久（秒）算 `held`。 -/
  holdTime : IO.Ref Float
  /-- `true` 時按住期間每 `holdTime` 秒觸發一次 `whenHeld`。 -/
  holdRepeat : IO.Ref Bool
  /-- 目前是否正在執行回呼（回呼裡呼叫 `close` 時不等自己結束）。 -/
  inHandler : IO.Ref Bool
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

private def secondsToNs (s : Float) : Nat := (max s 0 * 1e9).toUInt64.toNat

private def runHandler (d : DigitalInputDevice) (h : Option (IO Unit)) : IO Unit := do
  if let some act := h then
    d.inHandler.set true
    try act catch e => IO.eprintln s!"leanpi: GPIO{d.line.pin} 的回呼出錯：{e}"
    d.inHandler.set false

/-- 套用一個（去重後的）電位變化，必要時呼叫回呼。 -/
private def applyLevel (d : DigitalInputDevice) (level : Bool) (ts : Nat) : IO Unit := do
  let active := level == d.activeState
  let st ← d.state.get
  if st.active == active then return
  d.state.set
    { st with active, lastChangeNs := ts, heldFired := 0,
              activations := st.activations + (if active then 1 else 0),
              deactivations := st.deactivations + (if active then 0 else 1),
              lastActivationNs := if active then ts else st.lastActivationNs,
              lastDeactivationNs := if active then st.lastDeactivationNs else ts }
  let hs ← d.handlers.get
  d.runHandler (if active then hs.activated else hs.deactivated)

/-- 檢查是否該觸發 `whenHeld`；回傳距離下一次檢查的毫秒數上限。 -/
private def checkHeld (d : DigitalInputDevice) : IO Nat := do
  let st ← d.state.get
  let hs ← d.handlers.get
  if !st.active || hs.held.isNone then return 20
  let holdNs := secondsToNs (← d.holdTime.get)
  let repeat_ ← d.holdRepeat.get
  if st.heldFired > 0 && !repeat_ then return 20
  let due := st.lastChangeNs + holdNs * (st.heldFired + 1)
  let now ← IO.monoNanosNow
  if now ≥ due then
    d.state.modify fun s => { s with heldFired := s.heldFired + 1 }
    d.runHandler hs.held
    return 1
  return min 20 ((due - now) / 1000000 + 1)

/-- 背景執行緒：讀事件、更新狀態、呼叫回呼。 -/
private def dispatch (d : DigitalInputDevice) (running : IO Bool) : IO Unit := do
  while ← running do
    let wait ← d.checkHeld
    match ← d.line.waitEvent wait with
    | some e => d.applyLevel (e.edge == .rising) e.timestampNs
    | none => pure ()

def new (pin : Nat) (pullUp : Option Bool := some false) (activeState : Option Bool := none)
    (bounceTime : Option Float := none) (holdTime := 1.0) (holdRepeat := false)
    (factory : Option Factory := none) : IO DigitalInputDevice := do
  let (bias, act) ← IO.ofExcept (resolveActive pullUp activeState)
  let f ← resolveFactory factory
  let line ← f.input pin { bias, edges := .both, debounceUs := bounceUs bounceTime }
  let level ← line.read
  let d : DigitalInputDevice := {
    line, activeState := act
    state := ← IO.mkRef { active := level == act, lastChangeNs := ← IO.monoNanosNow }
    handlers := ← IO.mkRef {}
    holdTime := ← IO.mkRef holdTime
    holdRepeat := ← IO.mkRef holdRepeat
    inHandler := ← IO.mkRef false
    bg := ← Background.new
  }
  d.bg.start d.dispatch
  return d

def pin (d : DigitalInputDevice) : Nat := d.line.pin

/-- 現在是不是作用中（直接讀腳位）。 -/
def value (d : DigitalInputDevice) : IO Bool := return (← d.line.read) == d.activeState

def isActive (d : DigitalInputDevice) : IO Bool := d.value

/-- 依事件更新的狀態（`value` 是直接讀腳位，兩者在事件處理完之前可能短暫不同）。 -/
def eventState (d : DigitalInputDevice) : IO InputState := d.state.get

/-- 作用中已經多久（秒）；不在作用中時為 `none`。 -/
def activeTime (d : DigitalInputDevice) : IO (Option Float) := do
  let st ← d.state.get
  if !st.active then return none
  return some (((← IO.monoNanosNow) - st.lastChangeNs).toFloat / 1e9)

/-- 不在作用中已經多久（秒）。 -/
def inactiveTime (d : DigitalInputDevice) : IO (Option Float) := do
  let st ← d.state.get
  if st.active then return none
  return some (((← IO.monoNanosNow) - st.lastChangeNs).toFloat / 1e9)

/-- 等到值變成 `target`（或開始等之後發生過一次這樣的變化，所以很短的按壓也算）；
`timeout` 秒到了回傳 `false`。 -/
def waitForValue (d : DigitalInputDevice) (target : Bool) (timeout : Option Float := none) : IO Bool := do
  let start ← IO.monoNanosNow
  let changedSince (s : InputState) :=
    (if target then s.lastActivationNs else s.lastDeactivationNs) ≥ start
  let limit := timeout.map secondsToNs
  repeat
    let st ← d.state.get
    if (← d.value) == target || changedSince st then return true
    if let some l := limit then
      if (← IO.monoNanosNow) - start ≥ l then return false
    FFI.sleepUs 1000
  return false

def waitForActive (d : DigitalInputDevice) : IO Unit := discard <| d.waitForValue true none
def waitForInactive (d : DigitalInputDevice) : IO Unit := discard <| d.waitForValue false none

/-- 最多等 `seconds` 秒；等到回傳 `true`，逾時回傳 `false`。 -/
def waitForActiveFor (d : DigitalInputDevice) (seconds : Float) : IO Bool :=
  d.waitForValue true (some seconds)

def waitForInactiveFor (d : DigitalInputDevice) (seconds : Float) : IO Bool :=
  d.waitForValue false (some seconds)

/-- 進入作用中時呼叫（在背景執行緒）。 -/
def whenActivated (d : DigitalInputDevice) (act : IO Unit) : IO Unit :=
  d.handlers.modify fun h => { h with activated := some act }

def whenDeactivated (d : DigitalInputDevice) (act : IO Unit) : IO Unit :=
  d.handlers.modify fun h => { h with deactivated := some act }

/-- 持續作用中 `holdTime` 秒時呼叫；`holdRepeat` 為真時每 `holdTime` 秒重複。 -/
def whenHeld (d : DigitalInputDevice) (act : IO Unit) : IO Unit :=
  d.handlers.modify fun h => { h with held := some act }

def clearHandlers (d : DigitalInputDevice) : IO Unit := d.handlers.set {}

def setHoldTime (d : DigitalInputDevice) (seconds : Float) : IO Unit := d.holdTime.set seconds
def setHoldRepeat (d : DigitalInputDevice) (b : Bool) : IO Unit := d.holdRepeat.set b

/-- 是否已經按住超過 `holdTime`。 -/
def isHeld (d : DigitalInputDevice) : IO Bool := do
  match ← d.activeTime with
  | some t => return t ≥ (← d.holdTime.get)
  | none => return false

/-- 停止背景執行緒並釋放腳位。可以在回呼裡呼叫。 -/
def close (d : DigitalInputDevice) : IO Unit := do
  d.clearHandlers
  if ← d.inHandler.get then
    d.bg.generation.modify (· + 1)   -- 自己的執行緒：只要求停止，不等待
  else
    d.bg.stop
  d.line.close

end DigitalInputDevice

/-- 按鈕。預設一腳接 GPIO、一腳接 GND，用內部上拉電阻。 -/
structure Button extends DigitalInputDevice

namespace Button

def new (pin : Nat) (pullUp : Option Bool := some true) (activeState : Option Bool := none)
    (bounceTime : Option Float := none) (holdTime := 1.0) (holdRepeat := false)
    (factory : Option Factory := none) : IO Button := do
  return { toDigitalInputDevice :=
    ← DigitalInputDevice.new pin pullUp activeState bounceTime holdTime holdRepeat factory }

def isPressed (b : Button) : IO Bool := b.value

/-- 等到按下。 -/
def waitForPress (b : Button) : IO Unit := b.waitForActive
def waitForRelease (b : Button) : IO Unit := b.waitForInactive

/-- 最多等 `seconds` 秒；按下回傳 `true`，逾時回傳 `false`。 -/
def waitForPressFor (b : Button) (seconds : Float) : IO Bool := b.waitForActiveFor seconds
def waitForReleaseFor (b : Button) (seconds : Float) : IO Bool := b.waitForInactiveFor seconds

def whenPressed (b : Button) (act : IO Unit) : IO Unit := b.whenActivated act
def whenReleased (b : Button) (act : IO Unit) : IO Unit := b.whenDeactivated act

/-- 按住多久了（秒）。 -/
def heldTime (b : Button) : IO (Option Float) := b.activeTime

end Button

/-- PIR 人體移動感測器（輸出高電位表示偵測到）。 -/
structure MotionSensor extends DigitalInputDevice

namespace MotionSensor

def new (pin : Nat) (pullUp : Option Bool := some false) (activeState : Option Bool := none)
    (factory : Option Factory := none) : IO MotionSensor := do
  return { toDigitalInputDevice := ← DigitalInputDevice.new pin pullUp activeState (factory := factory) }

def motionDetected (m : MotionSensor) : IO Bool := m.value
def waitForMotion (m : MotionSensor) : IO Unit := m.waitForActive
def waitForNoMotion (m : MotionSensor) : IO Unit := m.waitForInactive
def whenMotion (m : MotionSensor) (act : IO Unit) : IO Unit := m.whenActivated act
def whenNoMotion (m : MotionSensor) (act : IO Unit) : IO Unit := m.whenDeactivated act

end MotionSensor

/-- 循跡感測器（例如 TCRT5000 模組；預設高電位表示偵測到線）。 -/
structure LineSensor extends DigitalInputDevice

namespace LineSensor

def new (pin : Nat) (pullUp : Option Bool := some false) (activeState : Option Bool := none)
    (factory : Option Factory := none) : IO LineSensor := do
  return { toDigitalInputDevice := ← DigitalInputDevice.new pin pullUp activeState (factory := factory) }

def lineDetected (l : LineSensor) : IO Bool := l.value
def waitForLine (l : LineSensor) : IO Unit := l.waitForActive
def waitForNoLine (l : LineSensor) : IO Unit := l.waitForInactive
def whenLine (l : LineSensor) (act : IO Unit) : IO Unit := l.whenActivated act
def whenNoLine (l : LineSensor) (act : IO Unit) : IO Unit := l.whenDeactivated act

end LineSensor

def withButton (pin : Nat) (act : Button → IO α) (pullUp : Option Bool := some true)
    (factory : Option Factory := none) : IO α := do
  let b ← Button.new pin pullUp (factory := factory)
  try act b finally b.close

end LeanPi
