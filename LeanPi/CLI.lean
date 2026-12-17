import LeanPi.Core
import LeanPi.Board

/-!
# `leanpi` 命令列工具

```
leanpi info                     板子型號、GPIO chip、I2C／SPI／PWM 裝置
leanpi pinout                   排針腳位圖
leanpi get 17 [--pull up]       讀一隻腳
leanpi set 17 1 [秒數]          設一隻腳（沒給秒數就一直保持，Ctrl-C 結束）
leanpi watch 17 [--pull up] [--count N] [--timeout 秒] [--debounce 毫秒]
                                印出邊緣事件
leanpi pwm 18 0.5 [--freq 100] [秒數]
                                輸出 PWM（工作週期 0–1 或 50%）
leanpi i2cdetect [匯流排]       掃描 I2C（預設 1）
```

腳位可以寫 `17`、`GPIO17`（BCM 編號）或 `BOARD11`（實體腳號）。
所有輸出都經過 `Env.out`，測試時可以收集起來。
-/
namespace LeanPi.CLI

structure Env where
  /-- 讀板子資訊、`/dev`、`/sys` 的根目錄（測試時用假的目錄）。 -/
  root : System.FilePath := "/"
  factory : Option Factory := none
  out : String → IO Unit := IO.println
  err : String → IO Unit := IO.eprintln
  /-- 沒給秒數時要不要一直保持（測試時設成 `false`）。 -/
  holdForever : Bool := true

def usage : String := "leanpi " ++ version ++ "：用 Lean 控制樹莓派

用法：
  leanpi info                       板子型號、GPIO chip、I2C／SPI／PWM 裝置
  leanpi pinout                     排針腳位圖
  leanpi get PIN [--pull up|down|none]
                                    讀一隻腳，印出 0 或 1
  leanpi set PIN 0|1 [秒數]         設一隻腳；沒給秒數就一直保持（Ctrl-C 結束）
  leanpi watch PIN [--pull up|down|none] [--count N] [--timeout 秒] [--debounce 毫秒]
                                    印出邊緣事件
  leanpi pwm PIN 工作週期 [--freq Hz] [秒數]
                                    輸出 PWM；工作週期寫 0.25 或 25%
  leanpi i2cdetect [匯流排]         掃描 I2C 匯流排（預設 1）
  leanpi version                    版本

PIN 可以寫 17、GPIO17（BCM 編號）或 BOARD11（實體腳號）。
沒有樹莓派時：LEANPI_BACKEND=mock leanpi …"

/-- 拆成位置參數與 `--選項 值`（也接受 `--選項=值`）。 -/
def parseArgs (args : List String) : List String × List (String × String) := Id.run do
  let mut pos := #[]
  let mut opts := #[]
  let mut rest := args
  repeat
    match rest with
    | [] => break
    | a :: tl =>
      if a.startsWith "--" then
        let body := (a.drop 2).toString
        match body.splitOn "=" with
        | [k, v] => opts := opts.push (k, v); rest := tl
        | _ =>
          match tl with
          | v :: tl' => opts := opts.push (body, v); rest := tl'
          | [] => opts := opts.push (body, ""); rest := []
      else
        pos := pos.push a; rest := tl
  return (pos.toList, opts.toList)

/-- `17`、`GPIO17`、`BOARD11`。 -/
def parsePin (s : String) : Except String Nat := do
  let u := s.toUpper
  if u.startsWith "BOARD" || u.startsWith "PHYS" then
    let digits : String := String.ofList (u.toList.filter Char.isDigit)
    let some (p : Nat) := digits.toNat? | throw s!"看不懂的腳位：{s}"
    let some (b : Nat) := Pinout.physicalToBCM p
      | throw s!"實體腳 {p} 不是 GPIO（{(Pinout.kindOf p).map Pinout.label |>.getD "不存在"}）"
    return b
  else
    let n : String := if u.startsWith "GPIO" then (u.drop 4).toString else u
    let some (p : Nat) := n.toNat? | throw s!"看不懂的腳位：{s}"
    return p

def parseBias (s : Option String) : Except String Bias :=
  match s with
  | none | some "" => .ok .asIs
  | some "up" => .ok .pullUp
  | some "down" => .ok .pullDown
  | some "none" | some "off" => .ok .disabled
  | some x => .error s!"--pull 只能是 up、down、none（收到 {x}）"

def parseLevel (s : String) : Except String Bool :=
  match s.toLower with
  | "1" | "on" | "high" | "true" => .ok true
  | "0" | "off" | "low" | "false" => .ok false
  | _ => .error s!"值只能是 0 或 1（收到 {s}）"

/-- `0.25`、`25%`。 -/
def parseDuty (s : String) : Except String Float :=
  let (body, pct) := if s.endsWith "%" then ((s.dropEnd 1).toString, true) else (s, false)
  match parseFloat? body with
  | some v =>
    let v := if pct then v / 100 else v
    if 0 ≤ v && v ≤ 1 then .ok v else .error s!"工作週期必須在 0–1（或 0%–100%），收到 {s}"
  | none => .error s!"看不懂的數字：{s}"

def parseSeconds (s : String) : Except String Float :=
  match parseFloat? s with
  | some v => if v ≥ 0 then .ok v else .error s!"秒數不能是負的：{s}"
  | none => .error s!"看不懂的秒數：{s}"

private def liftE (e : Except String α) : IO α :=
  match e with
  | .ok a => pure a
  | .error m => throw (IO.userError m)

/-- 保持 `seconds` 秒；`none` 時一直保持（`holdForever := false` 時立刻回傳）。 -/
private def hold (env : Env) (seconds : Option Float) : IO Unit := do
  match seconds with
  | some s => sleep s
  | none =>
    if env.holdForever then
      env.out "（保持中，按 Ctrl-C 結束）"
      repeat sleep 3600

private def sortedEntries (dir : System.FilePath) (pre : String) : IO (List String) := do
  unless ← dir.isDir do return []
  let es ← dir.readDir
  let names := es.filter (·.fileName.startsWith pre) |>.map (·.fileName)
  return (names.qsort (· < ·)).toList

/-! ## 指令 -/

def info (env : Env) : IO Unit := do
  let b ← BoardInfo.detect env.root
  env.out s!"型號：{if b.model.isEmpty then "（讀不到）" else b.model}"
  match b.revision with
  | some r =>
    env.out s!"代碼：{String.ofList (Nat.toDigits 16 r.code)}（{r.model}，{r.soc}，{r.memoryText}，{r.manufacturer}，版次 1.{r.pcbRevision}）"
  | none => pure ()
  env.out "GPIO chip："
  let chips ← Linux.listChips (env.root / "dev")
  if chips.isEmpty then env.out "  （沒有）"
  let mut infos := #[]
  for c in chips do
    try
      let i ← FFI.gpioChipInfo c.toString
      infos := infos.push (c, some i)
    catch e =>
      infos := infos.push (c, none)
      env.out s!"  {c}  （讀不到：{e}）"
  let main := Linux.piChipLabels.findSome? fun l => infos.findSome? fun (c, i) =>
    if (i.map (·.label)) == some l then some c else none
  for (c, i) in infos do
    if let some i := i then
      let mark := if some c == main then "  ← 樹莓派的主 GPIO" else ""
      env.out s!"  {c}  {i.label}  {i.lines} 條線{mark}"
  let devs (pre : String) : IO String := do
    let xs ← sortedEntries (env.root / "dev") pre
    return if xs.isEmpty then "（沒有）" else " ".intercalate (xs.map ("/dev/" ++ ·))
  env.out s!"I2C：{← devs "i2c-"}"
  env.out s!"SPI：{← devs "spidev"}"
  let pwmRoot := env.root / "sys/class/pwm"
  let pcs ← sortedEntries pwmRoot "pwmchip"
  let mut pwms := #[]
  for pc in pcs do
    let n ← try pure ((← IO.FS.readFile (pwmRoot / pc / "npwm")).trimAscii.toString) catch _ => pure "?"
    pwms := pwms.push s!"{pc}（{n} 通道）"
  env.out s!"PWM：{if pwms.isEmpty then "（沒有；硬體 PWM 要加 dtoverlay=pwm-2chan）" else " ".intercalate pwms.toList}"
  let backend ← try pure (← resolveFactory env.factory).name catch e => pure s!"（無法使用：{e}）"
  env.out s!"後端：{backend}"
  env.out s!"leanpi {version}"

def pinout (env : Env) : IO Unit := do
  env.out (pinoutText (← BoardInfo.detect env.root))

def get (env : Env) (pos : List String) (opts : List (String × String)) : IO Unit := do
  let [p] := pos | throw (IO.userError "用法：leanpi get PIN [--pull up|down|none]")
  let pin ← liftE (parsePin p)
  let bias ← liftE (parseBias (opts.lookup "pull"))
  let f ← resolveFactory env.factory
  let l ← f.input pin { bias }
  let v ← l.read
  l.close
  env.out (if v then "1" else "0")

def set (env : Env) (pos : List String) : IO Unit := do
  let (p, v, secs) ← match pos with
    | [p, v] => pure (p, v, none)
    | [p, v, s] => pure (p, v, some s)
    | _ => throw (IO.userError "用法：leanpi set PIN 0|1 [秒數]")
  let pin ← liftE (parsePin p)
  let level ← liftE (parseLevel v)
  let secs ← secs.mapM (liftE ∘ parseSeconds)
  let f ← resolveFactory env.factory
  let l ← f.output pin { initial := level }
  env.out s!"GPIO{pin} = {if level then 1 else 0}"
  try hold env secs finally l.close

def watch (env : Env) (pos : List String) (opts : List (String × String)) : IO Unit := do
  let [p] := pos | throw (IO.userError "用法：leanpi watch PIN [--pull up|down|none] [--count N] [--timeout 秒]")
  let pin ← liftE (parsePin p)
  let bias ← liftE (parseBias (opts.lookup "pull"))
  let count ← (opts.lookup "count").mapM fun s => match s.toNat? with
    | some n => pure n
    | none => throw (IO.userError s!"--count 要是整數（收到 {s}）")
  let timeout ← (opts.lookup "timeout").mapM (liftE ∘ parseSeconds)
  let debounceMs ← match opts.lookup "debounce" with
    | none => pure 0
    | some s => match parseFloat? s with
      | some v => if v ≥ 0 then pure v else throw (IO.userError "--debounce 不能是負的")
      | none => throw (IO.userError s!"看不懂的 --debounce：{s}")
  let f ← resolveFactory env.factory
  let l ← f.input pin { bias, edges := .both, debounceUs := (debounceMs * 1000).toUInt64.toNat }
  try
    env.out s!"GPIO{pin} 目前 = {if ← l.read then 1 else 0}，等待邊緣事件……"
    let start ← IO.monoNanosNow
    let deadline := timeout.map fun t => start + secondsToNs t
    let mut n := 0
    let mut first : Option Nat := none
    repeat
      if let some c := count then
        if n ≥ c then break
      let now ← IO.monoNanosNow
      if let some d := deadline then
        if now ≥ d then break
      let waitMs := match deadline with
        | some d => min 1000 ((d - now) / 1000000 + 1)
        | none => 1000
      match ← l.waitEvent waitMs with
      | none => pure ()
      | some ev =>
        let t0 := first.getD ev.timestampNs
        first := some t0
        let dt := (ev.timestampNs - t0).toFloat / 1e9
        let kind := match ev.edge with | .rising => "上升 ↑" | .falling => "下降 ↓"
        env.out s!"+{fmtFloat dt 6} s  GPIO{pin} {kind}"
        n := n + 1
    env.out s!"共 {n} 個事件"
  finally l.close

def pwm (env : Env) (pos : List String) (opts : List (String × String)) : IO Unit := do
  let (p, d, secs) ← match pos with
    | [p, d] => pure (p, d, none)
    | [p, d, s] => pure (p, d, some s)
    | _ => throw (IO.userError "用法：leanpi pwm PIN 工作週期 [--freq Hz] [秒數]")
  let pin ← liftE (parsePin p)
  let duty ← liftE (parseDuty d)
  let freq ← match opts.lookup "freq" with
    | none => pure 100.0
    | some s => match parseFloat? s with
      | some v => if v > 0 then pure v else throw (IO.userError "--freq 必須大於 0")
      | none => throw (IO.userError s!"看不懂的頻率：{s}")
  let secs ← secs.mapM (liftE ∘ parseSeconds)
  let f ← resolveFactory env.factory
  let l ← f.pwm pin { frequency := freq, dutyCycle := duty }
  env.out s!"GPIO{pin} PWM {fmtFloat freq} Hz，工作週期 {fmtFloat (duty * 100)}%（{if l.isHardware then "硬體" else "軟體"} PWM）"
  try hold env secs finally l.close

/-- `i2cdetect -y` 格式的表格。`found` 是有回應的位址。 -/
def i2cTable (found : List Nat) : String := Id.run do
  let hexd (n : Nat) := String.ofList (Nat.toDigits 16 n)
  let mut lines := #["   " ++ String.join ((List.range 16).map fun i => s!"  {hexd i}")]
  for row in [0:8] do
    let mut line := s!"{hexd row}0:"
    for col in [0:16] do
      let a := row * 16 + col
      let cell := if a < 0x08 || a > 0x77 then "   "
        else if found.contains a then " " ++ ((hex2 a).drop 2).toString else " --"
      line := line ++ cell
    lines := lines.push line.trimAsciiEnd.toString
  return "\n".intercalate lines.toList

def i2cdetect (env : Env) (pos : List String) : IO Unit := do
  let bus ← match pos with
    | [] => pure 1
    | [b] => match b.toNat? with
      | some n => pure n
      | none => throw (IO.userError s!"匯流排要是整數（收到 {b}）")
    | _ => throw (IO.userError "用法：leanpi i2cdetect [匯流排]")
  let f ← resolveFactory env.factory
  let line ← f.i2c bus
  let mut found := #[]
  try
    for a in [0x08:0x78] do
      if ← line.probe a then found := found.push a
  finally line.close
  env.out (i2cTable found.toList)
  env.out s!"I2C 匯流排 {bus}：找到 {found.size} 個裝置{if found.isEmpty then "" else "：" ++ ", ".intercalate (found.toList.map hex2)}"

/-- 執行一個指令；回傳結束碼。 -/
def run (env : Env) (args : List String) : IO UInt32 := do
  let (pos, opts) := parseArgs args
  try
    match pos with
    | [] | ["help"] => env.out usage
    | ["version"] => env.out s!"leanpi {version}"
    | ["info"] => info env
    | ["pinout"] => pinout env
    | "get" :: rest => get env rest opts
    | "set" :: rest => set env rest
    | "watch" :: rest => watch env rest opts
    | "pwm" :: rest => pwm env rest opts
    | "i2cdetect" :: rest => i2cdetect env rest
    | cmd :: _ =>
      env.err s!"leanpi：不認得的指令 {cmd}\n\n{usage}"
      return 2
    return 0
  catch e =>
    env.err s!"leanpi：{e}"
    return 1

end LeanPi.CLI
