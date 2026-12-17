import LeanPi
import tests.Harness
open LeanPi LeanPi.Test

namespace LeanPi.Test.Events

def run : IO Unit := do
  section_ "回呼：whenPressed／whenReleased 的次數與順序" do
    let b ← MockBoard.new
    let btn ← Button.new 2 (factory := some b.factory)
    let log ← IO.mkRef (#[] : Array String)
    btn.whenPressed (log.modify (·.push "按"))
    btn.whenReleased (log.modify (·.push "放"))
    for _ in [0:3] do
      b.press 2; sleep 0.005
      b.release 2; sleep 0.005
    check "收到 6 個回呼" (← eventually (return (← log.get).size == 6))
    checkEq "順序" (← log.get) #["按", "放", "按", "放", "按", "放"]
    let st ← btn.eventState
    checkEq "activations" st.activations 3
    checkEq "deactivations" st.deactivations 3
    btn.close

  section_ "很短的按壓不會漏掉" do
    let b ← MockBoard.new
    let btn ← Button.new 3 (factory := some b.factory)
    let waiter ← IO.asTask (prio := .dedicated) (btn.waitForPressFor 2)
    sleep 0.02
    b.press 3; b.release 3     -- 中間沒有間隔
    match ← IO.wait waiter with
    | .ok r => checkEq "waitForPressFor 看到按壓" r true
    | .error e => check "waitForPressFor 出錯" false (toString e)
    btn.close

  section_ "事件時間戳" do
    let b ← MockBoard.new
    let btn ← Button.new 4 (factory := some b.factory)
    let t0 ← IO.monoNanosNow
    b.press 4
    check "狀態更新" (← eventually (return (← btn.eventState).active))
    let st ← btn.eventState
    check "時間戳在按下之後" (st.lastChangeNs ≥ t0 && st.lastChangeNs ≤ (← IO.monoNanosNow))
    sleep 0.03
    match ← btn.heldTime with
    | some t => check "heldTime 約 30ms 以上" (t ≥ 0.03 && t < 1.0) s!"{t}"
    | none => check "heldTime 應有值" false
    b.release 4
    check "放開後 heldTime 為 none" (← eventually (return (← btn.heldTime).isNone))
    btn.close

  section_ "whenHeld：只觸發一次" do
    let b ← MockBoard.new
    let btn ← Button.new 5 (holdTime := 0.05) (factory := some b.factory)
    let n ← IO.mkRef 0
    btn.whenHeld (n.modify (· + 1))
    b.press 5
    sleep 0.2
    checkEq "按住 0.2 秒觸發 1 次" (← n.get) 1
    check "isHeld" (← btn.isHeld)
    b.release 5
    sleep 0.02
    b.press 5; sleep 0.02; b.release 5
    sleep 0.08
    checkEq "短按不觸發" (← n.get) 1
    btn.close

  section_ "whenHeld：holdRepeat" do
    let b ← MockBoard.new
    let btn ← Button.new 6 (holdTime := 0.05) (holdRepeat := true) (factory := some b.factory)
    let n ← IO.mkRef 0
    btn.whenHeld (n.modify (· + 1))
    b.press 6
    sleep 0.23
    b.release 6
    let k ← n.get
    check "按住 0.23 秒、每 0.05 秒一次 → 約 4 次" (k ≥ 3 && k ≤ 5) s!"{k} 次"
    btn.close

  section_ "回呼出錯不會停掉事件處理" do
    let b ← MockBoard.new
    let btn ← Button.new 7 (factory := some b.factory)
    let n ← IO.mkRef 0
    btn.whenPressed do
      n.modify (· + 1)
      throw <| IO.userError "故意的錯誤（測試）"
    b.press 7; sleep 0.01; b.release 7; sleep 0.01; b.press 7
    check "兩次按下都呼叫到" (← eventually (return (← n.get) == 2))
    btn.close

  section_ "在回呼裡 close 不會卡住" do
    let b ← MockBoard.new
    let btn ← Button.new 8 (factory := some b.factory)
    let done ← IO.mkRef false
    btn.whenPressed do
      btn.close
      done.set true
    b.press 8
    check "回呼執行完" (← eventually done.get)
    check "腳位已釋放" (← eventually (return !(← b.isClaimed 8)))

  section_ "close 之後不再呼叫回呼" do
    let b ← MockBoard.new
    let btn ← Button.new 9 (factory := some b.factory)
    let n ← IO.mkRef 0
    btn.whenPressed (n.modify (· + 1))
    btn.close
    b.press 9
    sleep 0.03
    checkEq "沒有呼叫" (← n.get) 0

  section_ "MotionSensor／LineSensor（高電位作用）" do
    let b ← MockBoard.new
    let pir ← MotionSensor.new 14 (factory := some b.factory)
    let line ← LineSensor.new 15 (factory := some b.factory)
    let motions ← IO.mkRef 0
    pir.whenMotion (motions.modify (· + 1))
    checkEq "沒有移動" (← pir.motionDetected) false
    b.drive 14 (some true)
    checkEq "偵測到移動" (← pir.motionDetected) true
    check "whenMotion" (← eventually (return (← motions.get) == 1))
    b.drive 15 (some true)
    checkEq "偵測到線" (← line.lineDetected) true
    pir.close; line.close

  section_ "去彈跳參數" do
    checkEq "0.05 秒 → 50000 微秒" (DigitalInputDevice.bounceUs (some 0.05)) 50000
    checkEq "none → 0" (DigitalInputDevice.bounceUs none) 0
    checkEq "負數 → 0" (DigitalInputDevice.bounceUs (some (-1))) 0

  section_ "沒開邊緣偵測就等事件會出錯" do
    let b ← MockBoard.new
    let l ← b.factory.input 10 {}
    checkThrows "waitEvent" (l.waitEvent 1) "邊緣偵測"
    l.close

end LeanPi.Test.Events
