import LeanPi.FFI

/-!
# 共用工具：睡眠、背景工作
-/
namespace LeanPi

/-- 睡 `seconds` 秒（可以是小數）。 -/
def sleep (seconds : Float) : IO Unit :=
  if seconds ≤ 0 then pure () else FFI.sleepUs (seconds * 1000000).toUInt64

/-- 單調時鐘，秒。 -/
def monotonic : IO Float := do
  return (← IO.monoNanosNow).toFloat / 1e9

/-- 把小數印成最多 `digits` 位小數、去掉多餘的 0，例如 `fmtFloat 6.25` = `"6.25"`、`fmtFloat 50` = `"50"`。 -/
def fmtFloat (x : Float) (digits : Nat := 2) : String :=
  let neg := x < 0
  let scale := (10 : Float) ^ digits.toFloat
  let n := (x.abs * scale).round.toUInt64.toNat
  let ip := n / (10 ^ digits)
  let fp := n % (10 ^ digits)
  let fs := (toString fp).pushn '0' 0
  let fs := String.ofList (List.replicate (digits - fs.length) '0') ++ fs
  let fs := String.ofList (fs.toList.reverse.dropWhile (· == '0')).reverse
  (if neg && n != 0 then "-" else "") ++ toString ip ++ (if fs.isEmpty then "" else "." ++ fs)

/-- 以兩位十六進位表示，例如 `hex2 0x76` = `"0x76"`。 -/
def hex2 (n : Nat) : String :=
  let d := String.ofList (Nat.toDigits 16 n)
  "0x" ++ (if d.length < 2 then "0" ++ d else d)

/-- 一串位元組的十六進位表示，例如 `"01 80 00"`。 -/
def hexBytes (bs : ByteArray) : String :=
  " ".intercalate (bs.toList.map fun b => (hex2 b.toNat).drop 2 |>.toString)

/-- leanpi 的版本。 -/
def version : String := "1.0.0"

/-- 給使用者看的錯誤訊息：一律以 `leanpi: ` 或 `leanpi(mock): ` 開頭，沒有的補上。 -/
def errorText (e : IO.Error) : String :=
  let m := toString e
  if m.startsWith "leanpi: " || m.startsWith "leanpi(mock): " then m else "leanpi: " ++ m

/-- 解析十進位小數，例如 `"0.5"`、`"-12"`、`"3."`、`".25"`；不支援指數。 -/
def parseFloat? (s : String) : Option Float := do
  let s := s.trimAscii.toString
  let (neg, body) := if s.startsWith "-" then (true, (s.drop 1).toString)
    else if s.startsWith "+" then (false, (s.drop 1).toString) else (false, s)
  let parts := body.splitOn "."
  let (ip, fp) ← match parts with
    | [a] => some (a, "")
    | [a, b] => some (a, b)
    | _ => none
  if ip.isEmpty && fp.isEmpty then none
  unless (ip.toList ++ fp.toList).all Char.isDigit do none
  let iv := (if ip.isEmpty then 0 else ip.toNat!).toFloat
  let fv := if fp.isEmpty then 0 else fp.toNat!.toFloat / (10 ^ fp.length : Nat).toFloat
  let v := iv + fv
  return if neg then -v else v

/-- 秒換成奈秒（負數當 0）。 -/
def secondsToNs (s : Float) : Nat := (max s 0 * 1e9).toUInt64.toNat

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
