import LeanPi
import tests.Harness
open LeanPi LeanPi.Test

namespace LeanPi.Test.Composite

def duty (b : MockBoard) (pin : Nat) : IO Float := return ((← b.pwmState pin).getD (0, -1)).2

def run : IO Unit := do
  section_ "RGBLED（PWM）" do
    let b ← MockBoard.new
    let f := some b.factory
    let l ← RGBLED.new 9 10 11 (factory := f)
    checkEq "一開始是黑的" (← l.color) (0, 0, 0)
    l.setColor (1, 0.5, 0.25)
    checkEq "三隻腳的工作週期" ((← duty b 9), (← duty b 10), (← duty b 11)) (1, 0.5, 0.25)
    checkEq "color" (← l.color) (1, 0.5, 0.25)
    check "isLit" (← l.isLit)
    l.toggle
    checkEq "toggle 反相" (← l.color) (0, 0.5, 0.75)
    l.setColorName "orange"
    checkEq "顏色名稱" (← l.color) (1, 0.5, 0)
    l.setColorName "#00ff80"
    checkNear "十六進位顏色" (← l.color).2.2 (128 / 255) 1e-9
    l.setBlue 1
    checkEq "setBlue 只改藍色" (← l.color) (0, 1, 1)
    checkThrows "不認得的顏色" (l.setColorName "chartreuse-ish") "顏色"
    checkThrows "超出範圍" (l.setColor (1.5, 0, 0)) "0.0–1.0"
    l.off
    check "off" !(← l.isLit)
    b.clearHistory 9
    l.blink (onTime := 0.02) (offTime := 0.02) (onColor := (1, 0, 0)) (n := some 2) (background := false)
    checkEq "閃兩次：紅色腳開關四次" ((← b.pwmHistory 9).map (·.2.2)).toList [1, 0, 1, 0]
    checkEq "綠色腳沒亮" (← duty b 10) 0
    l.pulse (fadeInTime := 0.08) (fadeOutTime := 0.08) (onColor := (0, 0, 1)) (n := some 1) (background := false)
    check "呼吸燈有中間亮度" ((← b.pwmHistory 11).any fun (_, _, d) => d > 0.2 && d < 0.8)
    l.blink (onTime := 0.05) (offTime := 0.05)
    sleep 0.02
    l.setColor (0, 1, 0)
    sleep 0.08
    checkEq "setColor 停止背景閃爍" (← l.color) (0, 1, 0)
    l.close
    check "關閉後釋放腳位" (!(← b.isClaimed 9) && !(← b.isClaimed 11))
    let ca ← RGBLED.new 9 10 11 (activeHigh := false) (initialColor := (1, 0, 0)) (factory := f)
    checkEq "共陽極：工作週期反相" ((← duty b 9), (← duty b 10)) (0, 1)
    checkEq "共陽極 color" (← ca.color) (1, 0, 0)
    ca.close

  section_ "RGBLED（數位）與錯誤" do
    let b ← MockBoard.new
    let f := some b.factory
    let l ← RGBLED.new 9 10 11 (pwm := false) (factory := f)
    l.setColor (1, 0, 1)
    checkEq "數位電位" ((← b.level 9), (← b.level 10), (← b.level 11)) (true, false, true)
    checkThrows "數位只能 0 或 1" (l.setColor (0.5, 0, 0)) "只能設 0 或 1"
    checkThrows "數位不能漸變" (l.pulse) "PWM"
    l.close
    let _ ← b.factory.output 10 {}
    checkThrows "腳位衝突" (RGBLED.new 9 10 11 (factory := f)) "已經被使用"
    check "失敗時放掉已申請的腳" !(← b.isClaimed 9)
    checkEq "Color.parse 三位數" (Color.parse "#f00") (some (1, 0, 0))
    checkEq "Color.parse 不分大小寫" (Color.parse "Blue") (some (0, 0, 1))
    checkEq "Color.parse 失敗" (Color.parse "#12") none

  section_ "LEDBoard" do
    let b ← MockBoard.new
    let f := some b.factory
    let board ← LEDBoard.new [5, 6, 13] (factory := f)
    checkEq "大小" (board.size, board.pins) (3, [5, 6, 13])
    board.on [0, 2]
    checkEq "on [0, 2]" (← board.value) [1, 0, 1]
    board.toggle
    checkEq "toggle 全部" (← board.value) [0, 1, 0]
    board.on
    checkEq "on 全部" ((← b.level 5), (← b.level 6), (← b.level 13)) (true, true, true)
    board.off [1]
    checkEq "off [1]" (← board.value) [1, 0, 1]
    checkEq "get" (← board.get 1) 0
    board.setValue [0, 1, 1]
    checkEq "setValue" (← board.value) [0, 1, 1]
    checkThrows "長度不對" (board.setValue [1]) "3 顆"
    checkThrows "索引超出" (board.on [3]) "索引 3"
    checkThrows "數位不能 0.5" (board.setValue [0.5, 0, 0]) "只能設 0 或 1"
    board.off
    for p in [5, 6, 13] do b.clearHistory p
    board.chase (interval := 0.01) (n := some 1) (background := false)
    let ons ← [5, 6, 13].mapM fun p => return ((← b.history p).filter (·.2)).size
    checkEq "跑馬燈每顆亮一次" ons [1, 1, 1]
    let t5 := ((← b.history 5).find? (·.2)).map (·.1) |>.getD 0
    let t13 := ((← b.history 13).find? (·.2)).map (·.1) |>.getD 0
    check "依序亮" (t5 < t13)
    board.blink (onTime := 0.01) (offTime := 0.01) (n := some 1) (background := false)
    check "閃完是暗的" !(← board.isLit)
    board.close
    check "關閉後釋放" !(← b.isClaimed 13)
    let pb ← LEDBoard.new [5, 6] (pwm := true) (factory := f)
    pb.setValue [0.3, 0.7]
    checkEq "PWM LEDBoard" ((← duty b 5), (← duty b 6)) (0.3, 0.7)
    pb.close
    checkThrows "至少一隻腳" (LEDBoard.new [] (factory := f)) "至少"

  section_ "LEDBarGraph" do
    checkEq "數位 0.6" (LEDBarGraph.levels 5 false 0.6) [1, 1, 1, 0, 0]
    checkEq "數位 0.5（只亮滿格）" (LEDBarGraph.levels 5 false 0.5) [1, 1, 0, 0, 0]
    checkEq "PWM 0.5（第三顆半亮）" (LEDBarGraph.levels 5 true 0.5) [1, 1, 0.5, 0, 0]
    checkEq "負值從尾巴亮" (LEDBarGraph.levels 5 false (-0.4)) [0, 0, 0, 1, 1]
    checkEq "1.0 全亮" (LEDBarGraph.levels 4 false 1) [1, 1, 1, 1]
    checkEq "0 全暗" (LEDBarGraph.levels 4 true 0) [0, 0, 0, 0]
    let b ← MockBoard.new
    let g ← LEDBarGraph.new [5, 6, 13, 19, 26] (factory := some b.factory)
    g.setValue 0.6
    checkEq "腳位電位" (← [5, 6, 13, 19, 26].mapM b.level) [true, true, true, false, false]
    checkEq "value" (← g.value) 0.6
    checkNear "litCount" (← g.litCount) 3 1e-9
    g.setValue (-0.2)
    checkEq "負值" (← [5, 6, 13, 19, 26].mapM b.level) [false, false, false, false, true]
    checkThrows "超出範圍" (g.setValue 1.2) "-1.0–1.0"
    g.close
    let pg ← LEDBarGraph.new [5, 6] (pwm := true) (initialValue := 0.75) (factory := some b.factory)
    checkEq "PWM 初始值" ((← duty b 5), (← duty b 6)) (1, 0.5)
    pg.close

  section_ "TrafficLights" do
    let b ← MockBoard.new
    let t ← TrafficLights.new 2 3 4 (factory := some b.factory)
    t.setLight "red"
    checkEq "紅燈" (← t.value) (true, false, false)
    t.setLight "yellow"
    checkEq "黃燈（yellow）" ((← b.level 2), (← b.level 3), (← b.level 4)) (false, true, false)
    t.green.on
    checkEq "直接控制 green" (← t.value) (false, true, true)
    checkThrows "沒有藍燈" (t.setLight "blue") "red、amber"
    b.clearHistory 2
    t.cycle 0.01 0.01 0.01 0.01
    checkEq "一輪結束是綠燈" (← t.value) (false, false, true)
    checkEq "紅燈亮過一次" (((← b.history 2).filter (·.2)).size) 1
    t.off
    checkEq "off" (← t.value) (false, false, false)
    t.close
    check "關閉後釋放" !(← b.isClaimed 4)
    let _ ← b.factory.output 4 {}
    checkThrows "衝突時放掉已申請的腳" (TrafficLights.new 2 3 4 (factory := some b.factory)) "已經被使用"
    check "紅、黃都放掉了" (!(← b.isClaimed 2) && !(← b.isClaimed 3))

  section_ "DistanceSensor 換算" do
    checkNear "1 公尺來回的脈寬" (echoDistance 5826487) 1.0 1e-6
    checkNear "17 公分" (echoDistance 1000000) 0.17163 1e-5
    checkEq "中位數（奇數）" (median [3, 1, 2]) (some 2)
    checkEq "中位數（偶數）" (median [4, 1, 3, 2]) (some 2.5)
    checkEq "空串列" (median []) none

  section_ "DistanceSensor（模擬 HC-SR04）" do
    let b ← MockBoard.new
    let f := some b.factory
    let d ← b.addHCSR04 23 24 (distance := some 0.2)
    let s ← DistanceSensor.new (echo := 24) (trigger := 23) (samples := 3) (measureInterval := 0) (factory := f)
    checkNear "量一次" ((← s.measure).getD 0) 0.2 1e-6
    checkNear "distance" (← s.distance) 0.2 1e-6
    checkNear "value" (← s.value) 0.2 1e-6
    check "在範圍內（< 0.3 m）" (← s.inRange)
    check "觸發腳有脈衝" (((← b.history 23).filter (·.2)).size ≥ 4)
    d.set (some 2.5)
    checkNear "太遠時回報 maxDistance" (← s.distance) 1.0 1e-9
    check "不在範圍內" !(← s.inRange)
    d.set none
    checkNear "前方沒東西（38 毫秒脈衝）" (← s.distance) 1.0 1e-9
    d.set (some 0.8)
    let t ← IO.asTask (prio := .dedicated) do sleep 0.05; d.set (some 0.1)
    check "等到進入範圍" (← s.waitForInRange (timeout := some 2))
    discard <| IO.wait t
    check "等不到離開（逾時）" !(← s.waitForOutOfRange (timeout := some 0.05))
    let hits ← IO.mkRef 0
    s.whenOutOfRange (some (hits.modify (· + 1)))
    sleep 0.05
    d.set (some 0.9)
    check "離開範圍時呼叫回呼" (← eventually (return (← hits.get) == 1))
    s.whenOutOfRange none
    s.close
    check "關閉後釋放" (!(← b.isClaimed 23) && !(← b.isClaimed 24))
    -- 沒接感測器：收不到回聲
    let s2 ← DistanceSensor.new (echo := 24) (trigger := 23) (samples := 1) (maxDistance := 2) (factory := f)
    b.outputHooks.modify (·.erase 23)
    checkEq "沒有回聲" (← s2.measure) none
    checkEq "沒有回聲時回報 maxDistance" (← s2.distance) 2
    s2.close
    checkThrows "門檻大於最遠距離" (DistanceSensor.new 24 23 (maxDistance := 1) (thresholdDistance := 2) (factory := f))
      "thresholdDistance"
    let _ ← b.factory.output 24 {}
    checkThrows "回聲腳被占用" (DistanceSensor.new 24 23 (factory := f)) "已經被使用"
    check "觸發腳也放掉了" !(← b.isClaimed 23)

end LeanPi.Test.Composite
