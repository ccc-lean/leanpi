import LeanPi
open LeanPi

/-- 伺服馬達：訊號線（橘或黃）接 GPIO19，紅線接 5V，棕線接 GND。
建議用硬體 PWM：`/boot/firmware/config.txt` 加 `dtoverlay=pwm-2chan` 後重開機。
沒有樹莓派時：`LEANPI_BACKEND=mock lake exe servo` -/
def main : IO Unit := do
  let servo ← AngularServo.new 19 (minAngle := -90) (maxAngle := 90)
  for a in [-90.0, -45, 0, 45, 90, 0] do
    IO.println s!"角度 {fmtFloat a}°"
    servo.setAngle a
    sleep 0.5
  servo.detach
  servo.close
