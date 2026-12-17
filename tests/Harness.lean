/-! 很小的測試框架：`check` 記錄失敗，`run` 印出結果並回傳結束碼。 -/
namespace LeanPi.Test

initialize failures : IO.Ref (Array String) ← IO.mkRef #[]
initialize passed : IO.Ref Nat ← IO.mkRef 0

def check (name : String) (cond : Bool) (detail : String := "") : IO Unit := do
  if cond then passed.modify (· + 1)
  else
    failures.modify (·.push name)
    IO.println s!"  ✗ {name}{if detail.isEmpty then "" else " — " ++ detail}"

def checkEq [BEq α] [Repr α] (name : String) (actual expected : α) : IO Unit :=
  check name (actual == expected) s!"得到 {repr actual}，預期 {repr expected}"

/-- 數值近似相等。 -/
def checkNear (name : String) (actual expected tol : Float) : IO Unit :=
  check name ((actual - expected).abs ≤ tol) s!"得到 {actual}，預期 {expected} ± {tol}"

/-- `act` 應該丟出錯誤，且訊息包含 `needle`。 -/
def checkThrows (name : String) (act : IO α) (needle : String := "") : IO Unit := do
  try
    discard act
    check name false "沒有丟出錯誤"
  catch e =>
    let msg := toString e
    check name (needle.isEmpty || (msg.splitOn needle).length > 1) s!"錯誤訊息：{msg}"

def section_ (title : String) (act : IO Unit) : IO Unit := do
  IO.println s!"▸ {title}"
  try act catch e => check s!"{title}：未預期的錯誤" false (toString e)

def summary : IO UInt32 := do
  let f ← failures.get
  IO.println s!"通過 {← passed.get}，失敗 {f.size}"
  return if f.isEmpty then 0 else 1

end LeanPi.Test

namespace LeanPi.Test

/-- 等到 `cond` 成立，最多 `timeout` 秒；回傳是否成立。 -/
partial def eventually (cond : IO Bool) (timeout : Float := 2.0) : IO Bool := do
  let deadline := (← IO.monoNanosNow) + (timeout * 1e9).toUInt64.toNat
  let rec loop : IO Bool := do
    if ← cond then return true
    if (← IO.monoNanosNow) ≥ deadline then return false
    IO.sleep 1
    loop
  loop

end LeanPi.Test
