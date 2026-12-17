import LeanPi
import tests.Harness
open LeanPi LeanPi.Test

namespace LeanPi.Test.I2C

open BME280 in
def run : IO Unit := do
  section_ "BME280 補償公式（資料手冊範例）" do
    let c := exampleCalibration
    let (tFine, t100) := compensateT c 519888
    checkEq "t_fine = 128422" tFine 128422
    checkEq "溫度 = 25.08 °C" t100 2508
    let p := compensateP c tFine 415148
    -- 25767233 由另一份獨立的 Python 實作（同一組 64 位元公式）算出；資料手冊的 100653.27 Pa 是浮點版結果
    checkEq "氣壓 Q24.8 = 25767233" p 25767233
    checkNear "氣壓 ≈ 100653.27 Pa" (Float.ofInt p / 256) 100653.27 0.05
    let (tf, pf, hf) := compensateFloat c 519888 415148 30000
    checkNear "浮點版溫度" tf 25.08 0.01
    checkNear "浮點版氣壓" pf 100653.27 0.01
    for adcH in [20000, 30000, 35000, 40000] do
      let hi := Float.ofInt (compensateH c tFine adcH) / 1024
      let (_, _, hf') := compensateFloat c 519888 415148 adcH.toFloat
      checkNear s!"濕度整數版與浮點版一致（adcH={adcH}）" hi hf' 0.05
    check "濕度在 0–100" (hf ≥ 0 && hf ≤ 100) s!"{hf}"
    checkEq "濕度下限 0" (compensateH c tFine 0) 0
    checkNear "海平面氣壓的海拔為 0" (BME280Sensor.altitudeOf 1013.25) 0 1e-9
    checkNear "899 hPa 約 1000 m" (BME280Sensor.altitudeOf 899) 1000 20

  section_ "BME280 位元組編碼" do
    let c := { exampleCalibration with h4 := -300, h5 := -7, h6 := -5, h2 := -2 }
    let (a, b) := encodeCalibration c
    checkEq "校正值長度" (a.length, b.length) (26, 7)
    checkEq "校正值往返" (parseCalibration (ByteArray.mk a.toArray) (ByteArray.mk b.toArray)) c
    let raw := encodeRaw 415148 519888 30000
    checkEq "原始值往返" (parseRaw (ByteArray.mk raw.toArray)) (415148, 519888, 30000)
    checkEq "s16le 負數" (s16le (ByteArray.mk #[0x18, 0xFC]) 0) (-1000)
    checkEq "s8" (s8 0xFF) (-1)

  section_ "模擬的暫存器裝置" do
    let r ← MockRegisters.new [(0x00, 0xAB)]
    let d := r.device
    discard <| d.transfer (ByteArray.mk #[0x10, 1, 2]) 0
    checkEq "寫入自動遞增" ((← r.get 0x10), (← r.get 0x11)) (1, 2)
    checkEq "讀取從指標開始" (← d.transfer (ByteArray.mk #[0x10]) 2).toList [1, 2]
    checkEq "寫入被記錄" (← r.writes.get).size 2

  section_ "BME280（模擬板，完整驅動流程）" do
    let b ← MockBoard.new
    let regs ← b.addBME280
    let s ← BME280.new (factory := some b.factory)
    checkEq "辨識為 BME280" s.chip Chip.bme280
    checkEq "校正值" s.calib exampleCalibration
    let r ← s.read
    checkNear "溫度 25.08 °C" r.temperature 25.08 1e-9
    checkNear "氣壓 1006.53 hPa" r.pressure 1006.5325 1e-3
    check "有濕度" r.humidity.isSome
    checkEq "ctrl_hum 寫入過取樣 ×1" (← regs.get 0xF2) 1
    checkEq "ctrl_meas forced mode" (← regs.get 0xF4) 0x25
    -- 改原始值，讀數跟著變
    regs.setBytes 0xF7 (encodeRaw 415148 530000 30000)
    check "溫度上升" ((← s.temperature) > 25.08)
    s.close

  section_ "BMP280（沒有濕度）與錯誤" do
    let b ← MockBoard.new
    let _ ← b.addBME280 (address := 0x77) (chipId := 0x58)
    let s ← BME280.new (address := 0x77) (factory := some b.factory)
    checkEq "辨識為 BMP280" s.chip Chip.bmp280
    checkEq "沒有濕度" (← s.humidity) none
    checkNear "溫度" (← s.temperature) 25.08 1e-9
    s.close
    let _ ← b.addBME280 (address := 0x76) (chipId := 0x12)
    checkThrows "晶片 ID 不對" (BME280.new (factory := some b.factory)) "晶片 ID"
    checkThrows "沒有裝置" (BME280.new (bus := 3) (factory := some b.factory)) "沒有回應"

  section_ "I2CBus.scan 與 I2CDevice" do
    let b ← MockBoard.new
    let _ ← b.addBME280
    b.addI2C 1 0x3C (← MockRegisters.new).device
    let bus ← I2CBus.open (factory := some b.factory)
    checkEq "掃描" (← bus.scan) [0x3C, 0x76]
    bus.close
    checkThrows "關閉後掃描" bus.scan "已經關閉"
    checkThrows "位址超出範圍" (I2CDevice.new 0x80 (factory := some b.factory)) "0x03–0x77"
    let d ← I2CDevice.new 0x76 (factory := some b.factory)
    checkEq "readRegister" (← d.readRegister 0xD0) 0x60
    checkEq "readU16（小端 T1 = 27504）" (← d.readU16 0x88) 27504
    checkEq "readU16（大端）" (← d.readU16 0x88 (bigEndian := true)) 0x706B
    d.close
    checkEq "hex2" (hex2 0x3c) "0x3c"
    checkEq "hex2 一位數" (hex2 5) "0x05"

  section_ "Linux 後端：I2C 錯誤訊息" do
    let f := Linux.factoryFor "/dev/gpiochip-none"
    checkThrows "不存在的匯流排提示啟用 I2C" (f.i2c 99) "raspi-config"
    let h ← FFI.devOpen "/dev/null"
    checkThrows "對 /dev/null 做 I2C 傳輸" (FFI.i2cTransfer h 0x76 (ByteArray.mk #[0xD0]) 1) "0x76"
    checkThrows "空的傳輸" (FFI.i2cTransfer h 0x76 .empty 0) "至少"
    h.close
    checkThrows "關閉後使用" (FFI.i2cTransfer h 0x76 (ByteArray.mk #[0]) 1) "closed"

end LeanPi.Test.I2C
