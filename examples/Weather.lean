import LeanPi
open LeanPi

/-- BME280／BMP280 模組：VCC → 3.3V、GND → GND、SDA → GPIO2、SCL → GPIO3。
先啟用 I2C：`sudo raspi-config nonint do_i2c 0`。
沒有樹莓派時：`LEANPI_BACKEND=mock lake exe weather`（模擬板上接一個模擬的 BME280）。 -/
def main : IO Unit := do
  if (← IO.getEnv "LEANPI_BACKEND") == some "mock" then
    discard <| (← mockBoard).addBME280
  let bus ← I2CBus.open 1
  IO.println s!"I2C 匯流排 1 上的裝置：{(← bus.scan).map hex2}"
  bus.close
  let s ← BME280.new (address := 0x76)
  for _ in [0:3] do
    let r ← s.read
    let hum := match r.humidity with
      | some h => s!"，濕度 {fmtFloat h 1} %"
      | none => ""
    IO.println s!"溫度 {fmtFloat r.temperature} °C，氣壓 {fmtFloat r.pressure} hPa{hum}"
    sleep 1
  s.close
