import LeanPi.Device.I2C

/-!
# BME280／BMP280 溫度、氣壓（、濕度）感測器

```lean
let s ← BME280.new                -- 匯流排 1、位址 0x76（SDO 接 VCC 時是 0x77）
let r ← s.read
IO.println s!"{r.temperature} °C, {r.pressure} hPa, {r.humidity} %"
```

補償公式照 Bosch 資料手冊的整數版（溫度 32 位元、氣壓 64 位元、濕度 32 位元），在 Lean 裡用任意精度整數計算，
右移是算術右移、除法是向零截斷，與 C 的結果一致。
-/
namespace LeanPi

namespace BME280

/-- 校正參數（出廠燒在晶片裡）。 -/
structure Calibration where
  t1 : Int
  t2 : Int
  t3 : Int
  p1 : Int
  p2 : Int
  p3 : Int
  p4 : Int
  p5 : Int
  p6 : Int
  p7 : Int
  p8 : Int
  p9 : Int
  h1 : Int := 0
  h2 : Int := 0
  h3 : Int := 0
  h4 : Int := 0
  h5 : Int := 0
  h6 : Int := 0
  deriving Repr, Inhabited, BEq

private def shl (x : Int) (k : Nat) : Int := x * (2 ^ k : Nat)
private def shr (x : Int) (k : Nat) : Int := x >>> k

/-- 解析 0x88–0xA1（26 位元組）與 0xE1–0xE7（7 位元組，BMP280 沒有則給空陣列）。 -/
def parseCalibration (a : ByteArray) (b : ByteArray) : Calibration :=
  let base : Calibration := {
    t1 := u16le a 0, t2 := s16le a 2, t3 := s16le a 4
    p1 := u16le a 6, p2 := s16le a 8, p3 := s16le a 10, p4 := s16le a 12, p5 := s16le a 14
    p6 := s16le a 16, p7 := s16le a 18, p8 := s16le a 20, p9 := s16le a 22 }
  if b.size < 7 then base
  else
    let e4 := s8 (b.get! 3)
    let e5 := (b.get! 4).toNat
    let e6 := s8 (b.get! 5)
    { base with
      h1 := (a.get! 25).toNat
      h2 := s16le b 0
      h3 := (b.get! 2).toNat
      h4 := shl e4 4 + (e5 % 16 : Nat)
      h5 := shl e6 4 + (e5 / 16 : Nat)
      h6 := s8 (b.get! 6) }

/-- 溫度補償：回傳 (t_fine, 溫度 × 100 °C)。 -/
def compensateT (c : Calibration) (adcT : Int) : Int × Int :=
  let var1 := shr ((shr adcT 3 - shl c.t1 1) * c.t2) 11
  let d := shr adcT 4 - c.t1
  let var2 := shr (shr (d * d) 12 * c.t3) 14
  let tFine := var1 + var2
  (tFine, shr (tFine * 5 + 128) 8)

/-- 氣壓補償（64 位元版）：回傳 Pa × 256；校正值異常時回傳 0。 -/
def compensateP (c : Calibration) (tFine adcP : Int) : Int := Id.run do
  let mut var1 := tFine - 128000
  let mut var2 := var1 * var1 * c.p6
  var2 := var2 + shl (var1 * c.p5) 17
  var2 := var2 + shl c.p4 35
  var1 := shr (var1 * var1 * c.p3) 8 + shl (var1 * c.p2) 12
  var1 := shr ((shl 1 47 + var1) * c.p1) 33
  if var1 == 0 then return 0
  let mut p := 1048576 - adcP
  p := Int.tdiv ((shl p 31 - var2) * 3125) var1
  var1 := shr (c.p9 * shr p 13 * shr p 13) 25
  var2 := shr (c.p8 * p) 19
  return shr (p + var1 + var2) 8 + shl c.p7 4

/-- 濕度補償（32 位元版）：回傳 %RH × 1024。 -/
def compensateH (c : Calibration) (tFine adcH : Int) : Int :=
  let x := tFine - 76800
  let a := shr (shl adcH 14 - shl c.h4 20 - c.h5 * x + 16384) 15
  let b := shr (shr (x * c.h6) 10 * (shr (x * c.h3) 11 + 32768)) 10 + 2097152
  let b := shr (b * c.h2 + 8192) 14
  let x := a * b
  let x := x - shr (shr (shr x 15 * shr x 15) 7 * c.h1) 4
  let x := if x < 0 then 0 else if x > 419430400 then 419430400 else x
  shr x 12

/-- 資料手冊的浮點版公式（拿來和整數版互相驗證）。回傳 (°C, Pa, %RH)。 -/
def compensateFloat (c : Calibration) (adcT adcP adcH : Float) : Float × Float × Float :=
  let f (i : Int) : Float := Float.ofInt i
  let v1 := (adcT / 16384.0 - f c.t1 / 1024.0) * f c.t2
  let v2 := ((adcT / 131072.0 - f c.t1 / 8192.0) * (adcT / 131072.0 - f c.t1 / 8192.0)) * f c.t3
  let tFine := v1 + v2
  let t := tFine / 5120.0
  let q1 := tFine / 2.0 - 64000.0
  let q2 := q1 * q1 * f c.p6 / 32768.0
  let q2 := q2 + q1 * f c.p5 * 2.0
  let q2 := q2 / 4.0 + f c.p4 * 65536.0
  let q1 := (f c.p3 * q1 * q1 / 524288.0 + f c.p2 * q1) / 524288.0
  let q1 := (1.0 + q1 / 32768.0) * f c.p1
  let p := if q1 == 0 then 0 else
    let p := 1048576.0 - adcP
    let p := (p - q2 / 4096.0) * 6250.0 / q1
    let r1 := f c.p9 * p * p / 2147483648.0
    let r2 := p * f c.p8 / 32768.0
    p + (r1 + r2 + f c.p7) / 16.0
  let h := tFine - 76800.0
  let h := (adcH - (f c.h4 * 64.0 + f c.h5 / 16384.0 * h)) *
    (f c.h2 / 65536.0 * (1.0 + f c.h6 / 67108864.0 * h * (1.0 + f c.h3 / 67108864.0 * h)))
  let h := h * (1.0 - f c.h1 * h / 524288.0)
  let h := if h > 100 then 100 else if h < 0 then 0 else h
  (t, p, h)

/-- 原始資料（0xF7–0xFE）拆成 (adcP, adcT, adcH)。 -/
def parseRaw (d : ByteArray) : Int × Int × Int :=
  let b (i : Nat) : Nat := (d.get! i).toNat
  let adcP := b 0 * 4096 + b 1 * 16 + b 2 / 16
  let adcT := b 3 * 4096 + b 4 * 16 + b 5 / 16
  let adcH := if d.size ≥ 8 then b 6 * 256 + b 7 else 0
  (adcP, adcT, adcH)

/-- 把 adc 值編回 8 個原始位元組（模擬感測器用）。 -/
def encodeRaw (adcP adcT adcH : Nat) : List UInt8 :=
  [ (adcP / 4096).toUInt8, (adcP / 16 % 256).toUInt8, (adcP % 16 * 16).toUInt8,
    (adcT / 4096).toUInt8, (adcT / 16 % 256).toUInt8, (adcT % 16 * 16).toUInt8,
    (adcH / 256).toUInt8, (adcH % 256).toUInt8 ]

inductive Chip where
  | bme280
  | bmp280
  deriving Repr, BEq, Inhabited

end BME280

/-- 一次量測結果。 -/
structure BME280Reading where
  /-- 攝氏溫度。 -/
  temperature : Float
  /-- 氣壓（hPa）。 -/
  pressure : Float
  /-- 相對濕度（%）；BMP280 沒有濕度，為 `none`。 -/
  humidity : Option Float
  deriving Repr, Inhabited

/-- BME280（溫度、氣壓、濕度）或 BMP280（溫度、氣壓），自動辨識。 -/
structure BME280Sensor where
  dev : I2CDevice
  chip : BME280.Chip
  calib : BME280.Calibration
  /-- 過取樣設定 1–5（×1、×2、×4、×8、×16）。 -/
  oversampling : Nat

namespace BME280Sensor

open BME280

def chipIdReg : Nat := 0xD0

/-- 連上感測器：檢查晶片 ID、讀校正值、設定過取樣。 -/
def new (bus : Nat := 1) (address : Nat := 0x76) (oversampling := 1) (factory : Option Factory := none) :
    IO BME280Sensor := do
  let dev ← I2CDevice.new address bus factory
  try
    let id ← dev.readRegister chipIdReg
    let chip ← match id.toNat with
      | 0x60 => pure Chip.bme280
      | 0x56 | 0x57 | 0x58 => pure Chip.bmp280
      | other => throw <| IO.userError s!"leanpi: {hex2 address} 的晶片 ID 是 {hex2 other}，不是 BME280（0x60）或 BMP280（0x58）"
    let a ← dev.readRegisters 0x88 26
    let b ← if chip == .bme280 then dev.readRegisters 0xE1 7 else pure .empty
    let os := max 1 (min 5 oversampling)
    if chip == .bme280 then dev.writeRegister 0xF2 os.toUInt8      -- ctrl_hum
    dev.writeRegister 0xF5 0                                       -- config：不濾波
    return { dev, chip, calib := parseCalibration a b, oversampling := os }
  catch e =>
    dev.close
    throw e

/-- 觸發一次量測（forced mode）並等它完成。 -/
def measure (s : BME280Sensor) : IO ByteArray := do
  let os := s.oversampling.toUInt8
  s.dev.writeRegister 0xF4 ((os <<< 5) ||| (os <<< 2) ||| 1)      -- ctrl_meas：forced mode
  -- 最長量測時間約 1.25 + 2.3 × 3 × 16 ≈ 112 ms
  let mut ok := false
  for _ in [0:150] do
    if (← s.dev.readRegister 0xF3) &&& 0x08 == 0 then ok := true; break
    sleep 0.001
  unless ok do throw <| IO.userError "leanpi: BME280 量測逾時"
  s.dev.readRegisters 0xF7 (if s.chip == .bme280 then 8 else 6)

def read (s : BME280Sensor) : IO BME280Reading := do
  let raw ← s.measure
  let (adcP, adcT, adcH) := parseRaw raw
  let (tFine, t100) := compensateT s.calib adcT
  let p256 := compensateP s.calib tFine adcP
  let hum := if s.chip == .bme280 then some (Float.ofInt (compensateH s.calib tFine adcH) / 1024) else none
  return { temperature := Float.ofInt t100 / 100, pressure := Float.ofInt p256 / 25600, humidity := hum }

def temperature (s : BME280Sensor) : IO Float := return (← s.read).temperature
def pressure (s : BME280Sensor) : IO Float := return (← s.read).pressure
def humidity (s : BME280Sensor) : IO (Option Float) := return (← s.read).humidity

/-- 由氣壓估計海拔（公尺），`seaLevel` 是當地海平面氣壓（hPa）。 -/
def altitudeOf (pressure : Float) (seaLevel := 1013.25) : Float :=
  44330.0 * (1.0 - Float.pow (pressure / seaLevel) 0.1903)

def close (s : BME280Sensor) : IO Unit := s.dev.close

end BME280Sensor

/-- 連上 BME280／BMP280（同 `BME280Sensor.new`）。 -/
def BME280.new (bus : Nat := 1) (address : Nat := 0x76) (oversampling := 1) (factory : Option Factory := none) :
    IO BME280Sensor :=
  BME280Sensor.new bus address oversampling factory

/-- 資料手冊的範例校正值（BMP280 資料手冊 3.12 節），加上一組典型的濕度校正值。 -/
def BME280.exampleCalibration : BME280.Calibration :=
  { t1 := 27504, t2 := 26435, t3 := -1000,
    p1 := 36477, p2 := -10685, p3 := 3024, p4 := 2855, p5 := 140, p6 := -7,
    p7 := 15500, p8 := -14600, p9 := 6000,
    h1 := 75, h2 := 362, h3 := 0, h4 := 313, h5 := 50, h6 := 30 }

/-- 把校正值編回暫存器內容：(0x88 起 26 位元組, 0xE1 起 7 位元組)。 -/
def BME280.encodeCalibration (c : BME280.Calibration) : List UInt8 × List UInt8 :=
  let le (v : Int) : List UInt8 :=
    let u := if v < 0 then (v + 65536).toNat else v.toNat
    [(u % 256).toUInt8, (u / 256 % 256).toUInt8]
  let byte (v : Int) : UInt8 := (if v < 0 then (v + 256).toNat else v.toNat).toUInt8
  let a := le c.t1 ++ le c.t2 ++ le c.t3 ++ le c.p1 ++ le c.p2 ++ le c.p3 ++ le c.p4 ++ le c.p5 ++
    le c.p6 ++ le c.p7 ++ le c.p8 ++ le c.p9 ++ [0, byte c.h1]
  let h4 := if c.h4 < 0 then (c.h4 + 4096).toNat else c.h4.toNat
  let h5 := if c.h5 < 0 then (c.h5 + 4096).toNat else c.h5.toNat
  let b := le c.h2 ++ [byte c.h3, (h4 / 16).toUInt8, (h4 % 16 + (h5 % 16) * 16).toUInt8,
    (h5 / 16).toUInt8, byte c.h6]
  (a, b)

/-- 一個模擬的 BME280（或 BMP280），接到模擬板的 I2C 匯流排上。回傳它的暫存器，測試可以改原始值。 -/
def MockBoard.addBME280 (b : MockBoard) (bus : Nat := 1) (address : Nat := 0x76)
    (calib : BME280.Calibration := BME280.exampleCalibration) (adcT : Nat := 519888) (adcP : Nat := 415148)
    (adcH : Nat := 30000) (chipId : UInt8 := 0x60) : IO MockRegisters := do
  let regs ← MockRegisters.new [(0xD0, chipId)]
  let (a, c) := BME280.encodeCalibration calib
  regs.setBytes 0x88 a
  regs.setBytes 0xE1 c
  regs.setBytes 0xF7 (BME280.encodeRaw adcP adcT adcH)
  b.addI2C bus address regs.device
  return regs

end LeanPi
