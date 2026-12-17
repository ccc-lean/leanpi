import LeanPi
open LeanPi

/-- 呼吸燈：LED 接 GPIO18（經 330Ω 到 GND）。
有 `dtoverlay=pwm-2chan` 時用硬體 PWM，否則用軟體 PWM。
沒有樹莓派時：`LEANPI_BACKEND=mock lake exe pulse` -/
def main : IO Unit := do
  let led ← PWMLED.new 18
  IO.println s!"硬體 PWM：{led.isHardware}"
  for v in [0.1, 0.5, 1.0] do
    led.setBrightness v
    sleep 0.3
  led.pulse (fadeInTime := 0.5) (fadeOutTime := 0.5) (n := some 2) (background := false)
  led.close
