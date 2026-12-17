import LeanPi
open LeanPi

/-- 倒車雷達：HC-SR04 的 TRIG → GPIO23、ECHO → 分壓（1kΩ／2kΩ）→ GPIO24、VCC → 5V；
五顆 LED 接 GPIO5、6、13、19、26 當長條圖，越近亮越多顆。
`lake exe distance [秒數]`：沒給秒數就一直跑（Ctrl-C 結束）。
沒有樹莓派時：`LEANPI_BACKEND=mock lake exe distance`（模擬東西從 1 公尺靠近到 5 公分）。 -/
def main (args : List String) : IO Unit := do
  let mock := (← IO.getEnv "LEANPI_BACKEND") == some "mock"
  let mut seconds := args.head?.bind (·.toNat?) |>.map (·.toFloat)
  if mock then
    let d ← (← mockBoard).addHCSR04 23 24 (distance := some 1.0)
    seconds := seconds <|> some 2
    discard <| IO.asTask (prio := .dedicated) do
      for i in [0:20] do
        d.set (some (1.0 - i.toFloat * 0.05))
        sleep 0.1
  let sensor ← DistanceSensor.new (echo := 24) (trigger := 23) (maxDistance := 1.0) (samples := 3)
  let bar ← LEDBarGraph.new [5, 6, 13, 19, 26] (pwm := true)
  let start ← IO.monoNanosNow
  repeat
    let m ← sensor.distance
    bar.setValue (1 - m / sensor.maxDistance)
    IO.println s!"距離 {fmtFloat (m * 100) 1} cm"
    if let some s := seconds then
      if (← IO.monoNanosNow) - start ≥ secondsToNs s then break
    sleep 0.1
  bar.close
  sensor.close
