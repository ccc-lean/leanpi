import LeanPi.Core

/-!
# 超音波測距：`DistanceSensor`（HC-SR04）

```lean
let s ← DistanceSensor.new (echo := 24) (trigger := 23)
IO.println s!"{fmtFloat ((← s.distance) * 100)} cm"
```

接線：VCC → 5V、GND → GND、TRIG → GPIO23、ECHO → **分壓** → GPIO24。
ECHO 輸出 5V，樹莓派的腳只能接 3.3V，一定要分壓：ECHO → 1kΩ → GPIO24 → 2kΩ → GND。

量法：TRIG 送 10 微秒的高電位，感測器發出超音波，ECHO 變高的時間就是來回的時間。
用核心邊緣事件的時間戳量脈寬（不受 Lean 程式排程影響），距離 = 時間 × 音速 ÷ 2。
-/
namespace LeanPi

/-- 從回聲脈寬（奈秒）算距離（公尺）。 -/
def echoDistance (widthNs : Nat) (speedOfSound : Float := 343.26) : Float :=
  widthNs.toFloat * 1e-9 * speedOfSound / 2

/-- 一串數的中位數（空串列回傳 `none`）。 -/
def median (xs : List Float) : Option Float :=
  let a := xs.toArray.qsort (· < ·)
  if a.isEmpty then none
  else if a.size % 2 == 1 then some a[a.size / 2]!
  else some ((a[a.size / 2 - 1]! + a[a.size / 2]!) / 2)

/-- HC-SR04 超音波測距模組（gpiozero 的 `DistanceSensor`）。 -/
structure DistanceSensor where
  trigger : OutputLine
  echo : InputLine
  /-- 最遠距離（公尺）；量不到或更遠都回報這個值。 -/
  maxDistance : Float
  /-- `inRange` 的門檻（公尺）。 -/
  thresholdDistance : Float
  /-- 每次 `distance` 量幾次取中位數。 -/
  samples : Nat
  /-- 兩次量測之間至少隔幾秒（資料手冊建議 60 毫秒以上，避免收到上一次的回聲）。 -/
  measureInterval : Float
  speedOfSound : Float
  inRangeHandler : IO.Ref (Option (IO Unit))
  outOfRangeHandler : IO.Ref (Option (IO Unit))
  bg : Background

namespace DistanceSensor

def new (echo trigger : Nat) (maxDistance := 1.0) (thresholdDistance := 0.3) (samples := 5)
    (measureInterval := 0.06) (speedOfSound := 343.26) (factory : Option Factory := none) : IO DistanceSensor := do
  unless maxDistance > 0 do throw <| IO.userError "leanpi: maxDistance 必須大於 0"
  unless 0 < thresholdDistance && thresholdDistance ≤ maxDistance do
    throw <| IO.userError "leanpi: thresholdDistance 必須在 0 與 maxDistance 之間"
  let f ← resolveFactory factory
  let t ← f.output trigger { initial := false }
  let e ← try f.input echo { bias := .disabled, edges := .both } catch err => do t.close; throw err
  return { trigger := t, echo := e, maxDistance, thresholdDistance, samples := max samples 1, measureInterval,
           speedOfSound, inRangeHandler := ← IO.mkRef none, outOfRangeHandler := ← IO.mkRef none,
           bg := ← Background.new }

/-- 等某個方向的邊緣，最多 `timeoutMs` 毫秒。 -/
private partial def waitEdge (s : DistanceSensor) (e : Edge) (deadline : Nat) : IO (Option LineEvent) := do
  let now ← IO.monoNanosNow
  if now ≥ deadline then return none
  let left := (deadline - now) / 1000000 + 1
  match ← s.echo.waitEvent left with
  | none => return none
  | some ev => if ev.edge == e then return some ev else s.waitEdge e deadline

/-- 量一次（公尺）；收不到回聲時回傳 `none`。 -/
def measure (s : DistanceSensor) : IO (Option Float) := do
  -- 丟掉之前留下的事件
  repeat
    if (← s.echo.waitEvent 0).isNone then break
  s.trigger.write true
  FFI.sleepUs 10
  s.trigger.write false
  let start ← IO.monoNanosNow
  -- 回聲最慢約 0.5 毫秒後開始；量不到東西時脈衝約 38 毫秒
  let some rise ← s.waitEdge .rising (start + 50_000_000) | return none
  let some fall ← s.waitEdge .falling (start + 100_000_000) | return none
  if fall.timestampNs ≤ rise.timestampNs then return none
  return some (echoDistance (fall.timestampNs - rise.timestampNs) s.speedOfSound)

/-- 距離（公尺）：量 `samples` 次取中位數，限制在 0…`maxDistance`。 -/
def distance (s : DistanceSensor) : IO Float := do
  let mut xs := #[]
  for i in [0:s.samples] do
    if i > 0 then sleep s.measureInterval
    if let some d ← s.measure then xs := xs.push d
  match median xs.toList with
  | some d => return min d s.maxDistance
  | none => return s.maxDistance

/-- 0.0（貼著）–1.0（`maxDistance` 或更遠）。 -/
def value (s : DistanceSensor) : IO Float :=
  return (← s.distance) / s.maxDistance

/-- 有東西比 `thresholdDistance` 近。 -/
def inRange (s : DistanceSensor) : IO Bool :=
  return (← s.distance) < s.thresholdDistance

/-- 等到 `inRange` 變成 `want`；`timeout` 秒內沒等到回傳 `false`。 -/
def waitFor (s : DistanceSensor) (want : Bool) (timeout : Option Float := none) : IO Bool := do
  let start ← IO.monoNanosNow
  repeat
    if (← s.inRange) == want then return true
    if let some t := timeout then
      if (← IO.monoNanosNow) - start ≥ secondsToNs t then return false
    sleep s.measureInterval
  return false

def waitForInRange (s : DistanceSensor) (timeout : Option Float := none) : IO Bool := s.waitFor true timeout
def waitForOutOfRange (s : DistanceSensor) (timeout : Option Float := none) : IO Bool := s.waitFor false timeout

private def runHandler (h : Option (IO Unit)) : IO Unit := do
  if let some act := h then
    try act catch e => IO.eprintln s!"leanpi: DistanceSensor 回呼出錯：{e}"

/-- 有任何回呼時在背景一直量，進出範圍時呼叫回呼。 -/
private def restartWatcher (s : DistanceSensor) : IO Unit := do
  if (← s.inRangeHandler.get).isNone && (← s.outOfRangeHandler.get).isNone then
    s.bg.stop
    return
  s.bg.start fun running => do
    let mut last : Option Bool := none
    while ← running do
      let now ← s.inRange
      unless ← running do break
      if last.isSome && last != some now then
        runHandler (← (if now then s.inRangeHandler else s.outOfRangeHandler).get)
      last := some now
      discard <| sleepWhile running s.measureInterval

/-- 東西靠近到門檻以內時呼叫 `act`（在背景執行緒）。 -/
def whenInRange (s : DistanceSensor) (act : IO Unit) : IO Unit := do
  s.inRangeHandler.set (some act)
  s.restartWatcher

/-- 東西離開門檻時呼叫 `act`（在背景執行緒）。 -/
def whenOutOfRange (s : DistanceSensor) (act : IO Unit) : IO Unit := do
  s.outOfRangeHandler.set (some act)
  s.restartWatcher

/-- 取消所有回呼並停止背景量測。 -/
def clearHandlers (s : DistanceSensor) : IO Unit := do
  s.inRangeHandler.set none
  s.outOfRangeHandler.set none
  s.restartWatcher

def close (s : DistanceSensor) : IO Unit := do
  s.inRangeHandler.set none
  s.outOfRangeHandler.set none
  s.bg.stop
  s.trigger.close
  s.echo.close

end DistanceSensor

/-- 模擬的 HC-SR04：觸發腳變低時，在回聲腳送出對應距離的脈衝（事件時間戳精確）。
回傳的 `IO.Ref` 是目前的距離（公尺）；`none` 表示前方沒東西（約 38 毫秒的脈衝）。 -/
def MockBoard.addHCSR04 (b : MockBoard) (trigger echo : Nat) (distance : Option Float := some 0.5)
    (speedOfSound := 343.26) : IO (IO.Ref (Option Float)) := do
  let d ← IO.mkRef distance
  b.onOutput trigger fun v => do
    unless v do
      let now ← IO.monoNanosNow
      let rise := now + 450_000
      let width := match ← d.get with
        | some m => (m * 2 / speedOfSound * 1e9).toUInt64.toNat
        | none => 38_000_000
      b.drive echo (some true) (timestampNs := some rise)
      b.drive echo (some false) (timestampNs := some (rise + width))
  return d

end LeanPi
