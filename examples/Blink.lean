import LeanPi
open LeanPi

/-- LED 接 GPIO17（經 330Ω 電阻到 GND），閃 5 次。
沒有樹莓派時：`LEANPI_BACKEND=mock lake exe blink` -/
def main : IO Unit := do
  let led ← LED.new 17
  for _ in [0:5] do
    led.on
    sleep 0.2
    led.off
    sleep 0.2
  -- 背景閃爍，主程式可以做別的事
  led.blink (onTime := 0.1) (offTime := 0.1) (n := some 3) (background := false)
  led.close
  IO.println "完成"
