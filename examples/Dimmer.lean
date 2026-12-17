import LeanPi
open LeanPi

/-- 用可變電阻調 LED 亮度。
- MCP3008：VDD、VREF → 3.3V；AGND、DGND → GND；CLK → GPIO11；DOUT → GPIO9；DIN → GPIO10；CS → GPIO8（CE0）。
- 可變電阻：兩端接 3.3V 與 GND，中間腳接 MCP3008 的 CH0。
- LED 接 GPIO18（經 330Ω 到 GND）。
先啟用 SPI：`sudo raspi-config nonint do_spi 0`。
`lake exe dimmer [秒數]`：沒給秒數就一直跑（Ctrl-C 結束）。
沒有樹莓派時：`LEANPI_BACKEND=mock lake exe dimmer`（模擬的可變電阻會自己慢慢轉）。 -/
def main (args : List String) : IO Unit := do
  let mock := (← IO.getEnv "LEANPI_BACKEND") == some "mock"
  let mut seconds := args.head?.bind (·.toNat?) |>.map (·.toFloat)
  if mock then
    let adc ← (← mockBoard).addMCP3008
    seconds := seconds <|> some 2
    -- 模擬有人在 2 秒內把可變電阻從 0 轉到底
    discard <| IO.asTask (prio := .dedicated) do
      for i in [0:21] do
        adc.setValue 0 (i.toFloat / 20)
        sleep 0.1
  let pot ← Potentiometer.new (channel := 0)
  let led ← PWMLED.new 18
  let start ← IO.monoNanosNow
  let mut last := -1.0
  repeat
    let v ← pot.readAverage 4
    led.setBrightness v
    if (v - last).abs ≥ 0.05 then
      IO.println s!"可變電阻 {fmtFloat (v * 100) 0} %，{fmtFloat (v * pot.vref)} V"
      last := v
    if let some s := seconds then
      if (← IO.monoNanosNow) - start ≥ secondsToNs s then break
    sleep 0.05
  led.close
  pot.close
