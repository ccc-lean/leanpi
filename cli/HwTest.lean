import LeanPi

/-!
# hwtest：在樹莓派上一步一步檢查 leanpi

```
lake exe hwtest              全部步驟
lake exe hwtest led button   只跑指定的步驟
lake exe hwtest --list       列出步驟
```

每一步先印出接線，接好後按 Enter；需要你看結果的步驟會問 y（對）、n（不對）、s（跳過）。
`LEANPI_BACKEND=mock lake exe hwtest --auto` 用模擬板自動跑完（給測試用）。
-/
open LeanPi

inductive Outcome where
  | pass (note : String := "")
  | fail (why : String)
  | skip (why : String)

structure Ctx where
  auto : Bool
  mock : Option MockBoard

structure Step where
  key : String
  title : String
  wiring : String
  run : Ctx → IO Outcome

def readLine : IO String := do
  return (← (← IO.getStdin).getLine).trimAscii.toString

/-- 問 y／n／s。自動模式一律回答 y。 -/
partial def ask (ctx : Ctx) (q : String) : IO (Option Bool) := do
  IO.print s!"  {q} [y/n/s] "
  if ctx.auto then IO.println "y（自動）"; return some true
  (← IO.getStdout).flush
  match (← readLine).toLower with
  | "y" | "yes" | "" => return some true
  | "n" | "no" => return some false
  | "s" | "skip" => return none
  | _ => ask ctx q

def judged (ctx : Ctx) (q : String) (failWhy : String) : IO Outcome := do
  match ← ask ctx q with
  | some true => return .pass
  | some false => return .fail failWhy
  | none => return .skip "跳過"

def steps : List Step := [
  { key := "info", title := "板子資訊", wiring := "不用接線"
    run := fun ctx => do
      let b ← BoardInfo.detect
      IO.println s!"  型號：{if b.model.isEmpty then "（讀不到）" else b.model}"
      if let some r := b.revision then
        IO.println s!"  {r.model}，{r.soc}，{r.memoryText}"
      let f ← defaultFactory
      IO.println s!"  後端：{f.name}"
      if ctx.mock.isSome then return .pass "模擬板"
      if b.isRaspberryPi then return .pass else return .fail "不是樹莓派" },
  { key := "led", title := "LED 閃爍", wiring := "GPIO17 → 330Ω → LED 長腳，LED 短腳 → GND"
    run := fun ctx => do
      let led ← LED.new 17
      led.blink 0.3 0.3 (n := some 3) (background := false)
      led.close
      judged ctx "LED 閃了三下嗎？" "LED 沒有閃：檢查 LED 方向（長腳接 GPIO）與電阻" },
  { key := "button", title := "按鈕", wiring := "按鈕一腳接 GPIO26，另一腳接 GND（用內建上拉電阻，不必另外接電阻）"
    run := fun ctx => do
      let btn ← Button.new 26
      IO.println "  請在 10 秒內按一下按鈕……"
      if let some b := ctx.mock then
        discard <| IO.asTask (prio := .dedicated) do sleep 0.1; b.press 26; sleep 0.05; b.release 26
      let ok ← btn.waitForPressFor 10
      btn.close
      if ok then IO.println "  收到了"; return .pass
      else return .fail "10 秒內沒收到按下：檢查按鈕是不是接在 GPIO26 與 GND" },
  { key := "pwm", title := "PWM 呼吸燈", wiring := "LED 接 GPIO18（經 330Ω 到 GND）"
    run := fun ctx => do
      let led ← PWMLED.new 18
      IO.println s!"  {if led.isHardware then "硬體" else "軟體"} PWM"
      led.pulse 0.7 0.7 (n := some 2) (background := false)
      led.close
      judged ctx "LED 有慢慢變亮再變暗兩次嗎？" "沒有漸變" },
  { key := "servo", title := "伺服馬達", wiring := "訊號線（橘或黃）→ GPIO19，紅線 → 5V，棕線 → GND"
    run := fun ctx => do
      let s ← Servo.new 19
      IO.println s!"  {if s.pwm.isHardware then "硬體" else "軟體"} PWM（伺服馬達建議用硬體 PWM：dtoverlay=pwm-2chan）"
      for (name, act) in [("最小", s.min), ("中間", s.mid), ("最大", s.max), ("中間", s.mid)] do
        IO.println s!"  轉到{name}"
        act
        sleep (if ctx.auto then 0.05 else 1)
      s.close
      judged ctx "馬達有轉到兩端再回中間嗎？" "伺服馬達沒動：檢查 5V 電源與訊號線" },
  { key := "i2c", title := "I2C（BME280／BMP280）", wiring := "VCC → 3.3V、GND → GND、SDA → GPIO2、SCL → GPIO3（先啟用 I2C）"
    run := fun ctx => do
      if let some b := ctx.mock then discard <| b.addBME280
      let bus ← I2CBus.open 1
      let found ← bus.scan
      bus.close
      IO.println s!"  匯流排 1 上的裝置：{found.map hex2}"
      let some addr := found.find? (fun a => a == 0x76 || a == 0x77)
        | return .fail "沒找到 0x76 或 0x77：檢查接線與 I2C 是否啟用"
      let s ← BME280.new (address := addr)
      let r ← s.read
      s.close
      IO.println s!"  {if s.chip == .bme280 then "BME280" else "BMP280"}：{fmtFloat r.temperature} °C，{fmtFloat r.pressure} hPa{(r.humidity.map fun h => s!"，{fmtFloat h 1} %").getD ""}"
      judged ctx "溫度、氣壓合理嗎？" "讀數不合理" },
  { key := "spi", title := "SPI（MCP3008 + 可變電阻）",
    wiring := "MCP3008：VDD、VREF → 3.3V；AGND、DGND → GND；CLK → GPIO11；DOUT → GPIO9；DIN → GPIO10；CS → GPIO8；可變電阻中間腳 → CH0"
    run := fun ctx => do
      let mockAdc ← match ctx.mock with
        | some b => some <$> b.addMCP3008
        | none => pure none
      let pot ← Potentiometer.new 0
      IO.println "  接下來 5 秒請轉可變電阻："
      let mut lo := 1.0
      let mut hi := 0.0
      for i in [0:10] do
        if let some m := mockAdc then m.setValue 0 (i.toFloat / 9)
        let v ← pot.value
        lo := min lo v
        hi := max hi v
        IO.println s!"    {fmtFloat (v * 100) 0} %  {fmtFloat (v * pot.vref)} V"
        sleep (if ctx.auto then 0.01 else 0.5)
      pot.close
      if hi - lo < 0.1 then return .fail "讀值幾乎沒變：檢查接線、SPI 是否啟用"
      judged ctx "轉動時數值跟著變嗎？" "讀值不對" },
  { key := "distance", title := "超音波測距（HC-SR04）",
    wiring := "VCC → 5V、GND → GND、TRIG → GPIO23、ECHO → 1kΩ → GPIO24 → 2kΩ → GND（ECHO 是 5V，一定要分壓）"
    run := fun ctx => do
      if let some b := ctx.mock then discard <| b.addHCSR04 23 24 (distance := some 0.25)
      let s ← DistanceSensor.new (echo := 24) (trigger := 23) (maxDistance := 2)
      for _ in [0:5] do
        IO.println s!"    {fmtFloat ((← s.distance) * 100) 1} cm"
        sleep (if ctx.auto then 0 else 0.3)
      s.close
      judged ctx "距離跟用尺量的差不多嗎？" "距離不對：檢查分壓電阻與 TRIG／ECHO 有沒有接反" }
]

def main (args : List String) : IO UInt32 := do
  let auto := args.contains "--auto"
  if args.contains "--list" then
    for s in steps do IO.println s!"{s.key}\t{s.title}"
    return 0
  let wanted := args.filter (!·.startsWith "--")
  for w in wanted do
    unless steps.any (·.key == w) do
      IO.eprintln s!"hwtest：沒有 {w} 這個步驟（用 --list 看全部）"
      return 2
  let isMock := (← IO.getEnv "LEANPI_BACKEND") == some "mock"
  if auto && !isMock then
    IO.eprintln "hwtest：--auto 只能配合模擬後端（LEANPI_BACKEND=mock）使用"
    return 2
  let mock ← if isMock then some <$> mockBoard else pure none
  let ctx : Ctx := { auto, mock }
  let todo := if wanted.isEmpty then steps else steps.filter (wanted.contains ·.key)
  IO.println s!"leanpi {version} 實機檢查，共 {todo.length} 步"
  let mut results := #[]
  for (s, i) in todo.zipIdx do
    IO.println s!"\n[{i + 1}/{todo.length}] {s.title}"
    IO.println s!"  接線：{s.wiring}"
    let go ← if ctx.auto then pure true else do
      IO.print "  接好後按 Enter（輸入 s 跳過）："
      (← IO.getStdout).flush
      pure ((← readLine).toLower != "s")
    let r ← if !go then pure (Outcome.skip "跳過") else
      try s.run ctx catch e => pure (Outcome.fail s!"{e}")
    match r with
    | .pass note => IO.println s!"  ✓ 通過{if note.isEmpty then "" else "（" ++ note ++ "）"}"
    | .fail why => IO.println s!"  ✗ {why}"
    | .skip _ => IO.println "  − 跳過"
    results := results.push (s, r)
  let count (p : Outcome → Bool) := (results.filter (p ·.2)).size
  let passed := count fun | .pass _ => true | _ => false
  let failed := count fun | .fail _ => true | _ => false
  let skipped := count fun | .skip _ => true | _ => false
  IO.println s!"\n結果：通過 {passed}，失敗 {failed}，跳過 {skipped}"
  for (s, r) in results do
    if let .fail why := r then IO.println s!"  ✗ {s.title}：{why}"
  return if failed > 0 then 1 else 0
