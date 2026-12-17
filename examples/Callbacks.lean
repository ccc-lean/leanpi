import LeanPi
open LeanPi

/-- 按鈕接 GPIO2 與 GND，LED 接 GPIO17。
短按切換 LED；按住 1 秒結束程式。
沒有樹莓派時：`LEANPI_BACKEND=mock lake exe callbacks`（模擬按兩下、再按住）。 -/
def main : IO Unit := do
  let led ← LED.new 17
  let btn ← Button.new 2 (bounceTime := some 0.02) (holdTime := 1.0)
  let quit ← IO.mkRef false
  btn.whenPressed led.toggle
  btn.whenHeld do
    IO.println "按住一秒，結束"
    quit.set true
  if (← IO.getEnv "LEANPI_BACKEND") == some "mock" then
    let board ← mockBoard
    discard <| IO.asTask (prio := .dedicated) do
      for _ in [0:2] do
        sleep 0.1; board.press 2
        sleep 0.1; board.release 2
      sleep 0.1; board.press 2
      sleep 1.2; board.release 2
  IO.println "短按切換 LED，按住一秒結束"
  while !(← quit.get) do
    sleep 0.05
  btn.close
  led.close
