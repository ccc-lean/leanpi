import LeanPi.Backend
import LeanPi.Backend.Linux
import LeanPi.Backend.Mock

/-!
# 預設後端、時間工具、背景工作

- `defaultFactory`：裝置沒指定 `factory` 時用的後端。
  環境變數 `LEANPI_BACKEND`：`linux`（預設）或 `mock`（模擬，沒有硬體時用）。
- `sleep`：以秒為單位睡眠（跟 Python 的 `time.sleep` 一樣）。
- `Background`：`blink`、`pulse`、回呼等背景工作的啟動與停止。
-/
namespace LeanPi

initialize defaultFactoryRef : IO.Ref (Option Factory) ← IO.mkRef none
initialize globalMockRef : IO.Ref (Option MockBoard) ← IO.mkRef none

/-- 全域的模擬板（`LEANPI_BACKEND=mock` 時預設後端用的就是它）。
預設會印出每次輸出變化；設 `LEANPI_MOCK_VERBOSE=0` 可關掉。 -/
def mockBoard : IO MockBoard := do
  if let some b ← globalMockRef.get then return b
  let verbose := (← IO.getEnv "LEANPI_MOCK_VERBOSE") != some "0"
  let b ← MockBoard.new (verbose := verbose)
  globalMockRef.set (some b)
  return b

/-- 改變預設後端（gpiozero 的 `Device.pin_factory = …`）。 -/
def setDefaultFactory (f : Factory) : IO Unit := defaultFactoryRef.set (some f)

/-- 取得預設後端；第一次呼叫時依 `LEANPI_BACKEND` 決定。 -/
def defaultFactory : IO Factory := do
  if let some f ← defaultFactoryRef.get then return f
  let f ← match (← IO.getEnv "LEANPI_BACKEND") with
    | some "mock" => return (← mockBoard).factory
    | none | some "" | some "linux" => Linux.factory
    | some other => throw <| IO.userError s!"leanpi: 不認得的 LEANPI_BACKEND={other}（可用 linux、mock）"
  defaultFactoryRef.set (some f)
  return f

/-- 裝置建構子的 `factory` 參數：沒給就用預設後端。 -/
def resolveFactory : Option Factory → IO Factory
  | some f => pure f
  | none => defaultFactory

/-- 睡 `seconds` 秒（可以是小數）。 -/
def sleep (seconds : Float) : IO Unit :=
  if seconds ≤ 0 then pure () else FFI.sleepUs (seconds * 1000000).toUInt64

/-- 單調時鐘，秒。 -/
def monotonic : IO Float := do
  return (← IO.monoNanosNow).toFloat / 1e9

/-- 一個可以中途停止的背景工作（每個裝置最多一個）。 -/
structure Background where
  generation : IO.Ref Nat
  task : IO.Ref (Option (Task (Except IO.Error Unit)))

namespace Background

def new : IO Background := do
  return { generation := ← IO.mkRef 0, task := ← IO.mkRef none }

/-- 停止目前的背景工作並等它結束。 -/
def stop (b : Background) : IO Unit := do
  b.generation.modify (· + 1)
  if let some t ← b.task.get then
    b.task.set none
    match ← IO.wait t with
    | .ok () => pure ()
    | .error e => IO.eprintln s!"leanpi: 背景工作出錯：{e}"

/-- 停掉舊的，啟動新的背景工作。`act` 拿到一個 `running` 檢查函式，應該常常檢查它。 -/
def start (b : Background) (act : (running : IO Bool) → IO Unit) : IO Unit := do
  b.stop
  let g ← b.generation.get
  let running : IO Bool := return (← b.generation.get) == g
  let t ← IO.asTask (act running) (prio := .dedicated)
  b.task.set (some t)

/-- 等目前的背景工作自己結束（例如 `blink (n := some 3)`）。 -/
def join (b : Background) : IO Unit := do
  if let some t ← b.task.get then
    discard <| IO.wait t

end Background

/-- 睡 `seconds` 秒，但每 10 毫秒檢查一次 `running`；被停止時回傳 `false`。 -/
def sleepWhile (running : IO Bool) (seconds : Float) : IO Bool := do
  let deadline := (← IO.monoNanosNow) + (max seconds 0 * 1e9).toUInt64.toNat
  repeat
    unless ← running do return false
    let now ← IO.monoNanosNow
    if now ≥ deadline then break
    let left := deadline - now
    FFI.sleepUs (min left 10000000 / 1000).toUInt64
  running

end LeanPi
