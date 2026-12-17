import LeanPi
import tests.Harness
open LeanPi LeanPi.Test

namespace LeanPi.Test.Gpio

def run : IO Unit := do
  section_ "模擬後端：輸出" do
    let b ← MockBoard.new
    let f := b.factory
    let led ← LED.new 17 (factory := some f)
    checkEq "初始為關" (← led.isLit) false
    checkEq "初始電位低" (← b.level 17) false
    led.on
    checkEq "on 之後亮" (← led.isLit) true
    checkEq "on 之後電位高" (← b.level 17) true
    led.toggle
    checkEq "toggle 之後關" (← led.isLit) false
    led.close
    checkEq "close 之後腳位釋放" (← b.isClaimed 17) false

  section_ "模擬後端：active low" do
    let b ← MockBoard.new
    let led ← LED.new 18 (activeHigh := false) (factory := some b.factory)
    checkEq "active low 初始電位為高（關）" (← b.level 18) true
    led.on
    checkEq "active low 亮時電位低" (← b.level 18) false
    led.close

  section_ "模擬後端：同一腳不能申請兩次" do
    let b ← MockBoard.new
    let led ← LED.new 17 (factory := some b.factory)
    checkThrows "重複申請" (Button.new 17 (factory := some b.factory)) "已經被使用"
    checkThrows "不存在的腳" (LED.new 99 (factory := some b.factory)) "不存在"
    led.close
    let led2 ← LED.new 17 (factory := some b.factory)
    led.close   -- 關掉舊的 handle 不影響新的申請
    checkEq "舊 handle 重複 close 不影響新申請" (← b.isClaimed 17) true
    led2.close

  section_ "模擬後端：關閉後不能再寫" do
    let b ← MockBoard.new
    let led ← LED.new 5 (factory := some b.factory)
    led.close
    checkThrows "關閉後寫入" (led.writeRaw true) "已經關閉"

  section_ "blink（前景，3 次）" do
    let b ← MockBoard.new
    let led ← LED.new 17 (factory := some b.factory)
    b.clearHistory 17
    led.blink (onTime := 0.02) (offTime := 0.02) (n := some 3) (background := false)
    let h ← b.history 17
    checkEq "寫入序列" (h.map (·.2)) #[true, false, true, false, true, false]
    let onNs := h[1]!.1 - h[0]!.1
    check "亮的時間約 20ms" (onNs ≥ 19000000 && onNs < 80000000) s!"{onNs} ns"
    led.close

  section_ "blink（背景）可被 off 停止" do
    let b ← MockBoard.new
    let led ← LED.new 17 (factory := some b.factory)
    led.blink (onTime := 0.01) (offTime := 0.01)
    sleep 0.1
    led.off
    let n ← (·.size) <$> b.history 17
    sleep 0.05
    checkEq "off 之後不再改變" ((← b.history 17).size) n
    checkEq "off 之後是關" (← led.isLit) false
    led.close

  section_ "Button：上拉、按下、放開" do
    let b ← MockBoard.new
    let btn ← Button.new 2 (factory := some b.factory)
    checkEq "放開時電位高（上拉）" (← b.level 2) true
    checkEq "沒按" (← btn.isPressed) false
    b.press 2
    checkEq "按下" (← btn.isPressed) true
    b.release 2
    checkEq "放開" (← btn.isPressed) false
    checkEq "waitForPress 逾時回傳 false" (← btn.waitForPressFor 0.02) false
    let t ← IO.asTask (prio := .dedicated) do sleep 0.03; b.press 2
    checkEq "waitForPress 等到按下" (← btn.waitForPressFor 2) true
    discard <| IO.wait t
    btn.close

  section_ "DigitalInputDevice：下拉與浮接" do
    let b ← MockBoard.new
    let d ← DigitalInputDevice.new 4 (factory := some b.factory)
    checkEq "下拉預設不作用" (← d.value) false
    b.drive 4 (some true)
    checkEq "拉高後作用" (← d.value) true
    d.close
    checkThrows "浮接未指定 activeState" (DigitalInputDevice.new 4 (pullUp := none) (factory := some b.factory)) "activeState"
    checkEq "resolveActive 浮接" (DigitalInputDevice.resolveActive none (some true) |>.toOption) (some (Bias.disabled, true))

  section_ "Linux 後端：沒有 GPIO chip 時的錯誤" do
    let chips ← Linux.listChips
    if chips.isEmpty then
      checkThrows "找不到 chip 有清楚訊息" Linux.findChip "LEANPI_BACKEND=mock"
    checkThrows "開不存在的 chip" (FFI.gpioChipInfo "/dev/gpiochip-nonexistent") "gpiochip-nonexistent"
    checkThrows "申請不存在的 chip 的線" (FFI.gpioRequestLine "/dev/gpiochip-nonexistent" 17 1 0 0 0 0 0 "t") "gpiochip-nonexistent"
    checkThrows "不是 GPIO chip 的裝置（ioctl 失敗）" (FFI.gpioChipInfo "/dev/null") "GPIO_GET_CHIPINFO_IOCTL"
    checkEq "事件解碼：逾時" (Linux.decodeEvent 0) none
    checkEq "事件解碼：上升" (Linux.decodeEvent (((123 : UInt64) <<< 2) ||| 1)) (some { edge := .rising, timestampNs := 123 })
    checkEq "事件解碼：下降" (Linux.decodeEvent (((456 : UInt64) <<< 2) ||| 2)) (some { edge := .falling, timestampNs := 456 })

  section_ "sleep 精度" do
    let t0 ← IO.monoNanosNow
    sleep 0.05
    let dt := (← IO.monoNanosNow) - t0
    check "sleep 0.05 約 50ms" (dt ≥ 50000000 && dt < 150000000) s!"{dt} ns"

end LeanPi.Test.Gpio
