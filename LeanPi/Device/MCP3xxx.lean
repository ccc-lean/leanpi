import LeanPi.Device.SPI

/-!
# 類比輸入：`MCP3008`、`MCP3208`、`AnalogInputDevice`、`Potentiometer`

樹莓派沒有類比輸入腳，要接一顆 SPI 的 ADC（類比數位轉換器）。最常見的是 MCP3008（8 通道、10 位元）。

```lean
let pot ← Potentiometer.new (channel := 0)    -- MCP3008 接在 SPI0 CE0，可變電阻接 CH0
IO.println (← pot.value)                       -- 0.0 … 1.0
IO.println (← pot.voltage)                     -- 0.0 … 3.3 V
```

接線（MCP3008 → 樹莓派）：VDD、VREF → 3.3V；AGND、DGND → GND；CLK → GPIO11；DOUT → GPIO9；
DIN → GPIO10；CS/SHDN → GPIO8（CE0）。

支援的晶片：MCP3004、MCP3008（10 位元）、MCP3204、MCP3208（12 位元）。
-/
namespace LeanPi

/-- 一個讀得到 0…`maxRaw` 數值的類比輸入。`value` 換算成 0.0–1.0，`voltage` 換算成伏特。 -/
structure AnalogInputDevice where
  name : String
  /-- 最大的原始讀值（10 位元是 1023，12 位元是 4095）。 -/
  maxRaw : Nat
  /-- 參考電壓（伏特）；讀值 `maxRaw` 約等於這個電壓。 -/
  vref : Float
  /-- `isActive` 的門檻（0.0–1.0）。 -/
  threshold : Float := 0.5
  readRaw : IO Nat
  close : IO Unit

namespace AnalogInputDevice

def rawValue (a : AnalogInputDevice) : IO Nat := a.readRaw

/-- 0.0–1.0。 -/
def value (a : AnalogInputDevice) : IO Float :=
  return (← a.readRaw).toFloat / a.maxRaw.toFloat

/-- 伏特。 -/
def voltage (a : AnalogInputDevice) : IO Float :=
  return (← a.value) * a.vref

/-- 讀 `samples` 次取平均（0.0–1.0），用來壓低雜訊。 -/
def readAverage (a : AnalogInputDevice) (samples : Nat := 8) : IO Float := do
  let n := max samples 1
  let mut sum := 0
  for _ in [0:n] do sum := sum + (← a.readRaw)
  return sum.toFloat / n.toFloat / a.maxRaw.toFloat

/-- 讀值是否超過門檻。 -/
def isActive (a : AnalogInputDevice) : IO Bool :=
  return (← a.value) > a.threshold

/-- 等到讀值超過（`above := true`）或低於門檻；`timeout` 秒內沒等到回傳 `false`。 -/
def waitFor (a : AnalogInputDevice) (above := true) (timeout : Option Float := none)
    (interval : Float := 0.01) : IO Bool := do
  let deadline := timeout.map fun t => secondsToNs t
  let start ← IO.monoNanosNow
  repeat
    if (← a.isActive) == above then return true
    if let some d := deadline then
      if (← IO.monoNanosNow) - start ≥ d then return false
    sleep interval
  return false

end AnalogInputDevice

/-- MCP3xxx 系列晶片。 -/
inductive MCPChip where
  | mcp3004 | mcp3008 | mcp3204 | mcp3208
  deriving Repr, Inhabited, BEq, DecidableEq

namespace MCPChip

def channels : MCPChip → Nat
  | .mcp3004 | .mcp3204 => 4
  | .mcp3008 | .mcp3208 => 8

def bits : MCPChip → Nat
  | .mcp3004 | .mcp3008 => 10
  | .mcp3204 | .mcp3208 => 12

def maxRaw (c : MCPChip) : Nat := 2 ^ c.bits - 1

def name : MCPChip → String
  | .mcp3004 => "MCP3004" | .mcp3008 => "MCP3008"
  | .mcp3204 => "MCP3204" | .mcp3208 => "MCP3208"

/-- 要送出的三個位元組：起始位元、單端／差動、通道號碼。
10 位元晶片：`[0x01, (單端<<7)|(通道<<4), 0]`；12 位元：`[0x04|(單端<<1)|(通道>>2), (通道&3)<<6, 0]`。 -/
def request (c : MCPChip) (channel : Nat) (differential := false) : ByteArray :=
  let sgl := if differential then 0 else 1
  let ch := channel % 8
  if c.bits == 10 then
    ByteArray.mk #[0x01, (sgl * 128 + ch * 16).toUInt8, 0]
  else
    ByteArray.mk #[(4 + sgl * 2 + ch / 4).toUInt8, ((ch % 4) * 64).toUInt8, 0]

/-- 從收到的三個位元組取出讀值。10 位元：`((r1 & 3) << 8) | r2`；12 位元：`((r1 & 0x0F) << 8) | r2`。 -/
def decode (c : MCPChip) (rx : ByteArray) : Nat :=
  let mask : UInt8 := if c.bits == 10 then 0x03 else 0x0F
  (rx.get! 1 &&& mask).toNat * 256 + (rx.get! 2).toNat

end MCPChip

/-- 一顆 MCP3xxx 的一個通道。 -/
structure MCP3xxx where
  spi : SPIDevice
  chip : MCPChip
  channel : Nat
  /-- 差動模式：通道 0 = CH0−CH1、1 = CH1−CH0、2 = CH2−CH3 …… -/
  differential : Bool
  vref : Float

namespace MCP3xxx

/-- 打開 `chip` 的通道 `channel`（接在 `/dev/spidev{bus}.{device}`）。
MCP3008 在 3.3V 時最高約 1.35 MHz，預設用 1 MHz。 -/
def new (chip : MCPChip) (channel : Nat := 0) (differential := false) (bus : Nat := 0) (device : Nat := 0)
    (vref : Float := 3.3) (speedHz : Nat := 1_000_000) (factory : Option Factory := none) : IO MCP3xxx := do
  unless channel < chip.channels do
    throw <| IO.userError s!"leanpi: {chip.name} 的通道是 0–{chip.channels - 1}（收到 {channel}）"
  unless vref > 0 do throw <| IO.userError "leanpi: 參考電壓 vref 必須大於 0"
  let spi ← SPIDevice.new bus device (mode := 0) (speedHz := speedHz) (factory := factory)
  return { spi, chip, channel, differential, vref }

/-- 做一次轉換，回傳原始讀值（0…`maxRaw`）。 -/
def rawValue (m : MCP3xxx) : IO Nat := do
  let rx ← m.spi.transfer (m.chip.request m.channel m.differential)
  if rx.size < 3 then throw <| IO.userError s!"leanpi: {m.chip.name} 只收到 {rx.size} 個位元組"
  return m.chip.decode rx

def maxRaw (m : MCP3xxx) : Nat := m.chip.maxRaw

/-- 0.0–1.0。 -/
def value (m : MCP3xxx) : IO Float :=
  return (← m.rawValue).toFloat / m.maxRaw.toFloat

def voltage (m : MCP3xxx) : IO Float :=
  return (← m.value) * m.vref

def close (m : MCP3xxx) : IO Unit := m.spi.close

/-- 當成一般的類比輸入用。 -/
def toAnalog (m : MCP3xxx) (threshold : Float := 0.5) : AnalogInputDevice where
  name := s!"{m.chip.name} CH{m.channel}"
  maxRaw := m.maxRaw
  vref := m.vref
  threshold
  readRaw := m.rawValue
  close := m.close

end MCP3xxx

/-- MCP3008：8 通道、10 位元。 -/
def MCP3008.new (channel : Nat := 0) (differential := false) (bus : Nat := 0) (device : Nat := 0)
    (vref : Float := 3.3) (speedHz : Nat := 1_000_000) (factory : Option Factory := none) : IO MCP3xxx :=
  MCP3xxx.new .mcp3008 channel differential bus device vref speedHz factory

/-- MCP3004：4 通道、10 位元。 -/
def MCP3004.new (channel : Nat := 0) (differential := false) (bus : Nat := 0) (device : Nat := 0)
    (vref : Float := 3.3) (speedHz : Nat := 1_000_000) (factory : Option Factory := none) : IO MCP3xxx :=
  MCP3xxx.new .mcp3004 channel differential bus device vref speedHz factory

/-- MCP3208：8 通道、12 位元。 -/
def MCP3208.new (channel : Nat := 0) (differential := false) (bus : Nat := 0) (device : Nat := 0)
    (vref : Float := 3.3) (speedHz : Nat := 1_000_000) (factory : Option Factory := none) : IO MCP3xxx :=
  MCP3xxx.new .mcp3208 channel differential bus device vref speedHz factory

/-- MCP3204：4 通道、12 位元。 -/
def MCP3204.new (channel : Nat := 0) (differential := false) (bus : Nat := 0) (device : Nat := 0)
    (vref : Float := 3.3) (speedHz : Nat := 1_000_000) (factory : Option Factory := none) : IO MCP3xxx :=
  MCP3xxx.new .mcp3204 channel differential bus device vref speedHz factory

/-- 接在 ADC 上的可變電阻（兩端接 3.3V 與 GND，中間腳接 ADC 通道）。 -/
structure Potentiometer extends AnalogInputDevice

/-- 可變電阻接在 `chip`（預設 MCP3008）的 `channel`。 -/
def Potentiometer.new (channel : Nat := 0) (chip : MCPChip := .mcp3008) (bus : Nat := 0) (device : Nat := 0)
    (vref : Float := 3.3) (factory : Option Factory := none) : IO Potentiometer := do
  let m ← MCP3xxx.new chip channel (bus := bus) (device := device) (vref := vref) (factory := factory)
  return { toAnalogInputDevice := m.toAnalog }

/-! ## 模擬的 MCP3xxx

逐位元模擬晶片：在 MOSI 上找起始位元，接著讀單端／差動與通道號碼，
起始位元後第 6 個時脈送出 0（null bit），再從最高位元送出讀值。之前 DOUT 是高阻抗，模擬成讀到 1。
所以驅動程式一定要正確遮罩，跟真的晶片一樣。 -/

structure MockMCP3xxx where
  chip : MCPChip
  vref : Float
  /-- 每個通道的輸入電壓（伏特）。 -/
  volts : IO.Ref (Array Float)
  /-- 完成過幾次轉換。 -/
  conversions : IO.Ref Nat

namespace MockMCP3xxx

def setVoltage (m : MockMCP3xxx) (ch : Nat) (v : Float) : IO Unit :=
  m.volts.modify (·.set! ch v)

/-- 用 0.0–1.0 設定通道的輸入（乘上參考電壓）。 -/
def setValue (m : MockMCP3xxx) (ch : Nat) (x : Float) : IO Unit :=
  m.setVoltage ch (x * m.vref)

/-- 設定成會讀到原始值 `raw` 的電壓。 -/
def setRaw (m : MockMCP3xxx) (ch raw : Nat) : IO Unit :=
  m.setVoltage ch ((raw.toFloat + 0.5) / (2 ^ m.chip.bits : Nat).toFloat * m.vref)

/-- 輸入電壓換成讀值：`⌊2^位元數 × Vin / Vref⌋`，限制在 0…maxRaw。 -/
def codeOf (m : MockMCP3xxx) (v : Float) : Nat :=
  if v ≤ 0 then 0
  else min m.chip.maxRaw (v / m.vref * (2 ^ m.chip.bits : Nat).toFloat).floor.toUInt64.toNat

/-- 單端或差動（`code` 是 3 位元的通道碼）的讀值。 -/
def sample (m : MockMCP3xxx) (single : Bool) (code : Nat) : IO Nat := do
  let vs ← m.volts.get
  let code := if m.chip.channels == 4 then code % 4 else code
  let v (i : Nat) := vs.getD i 0
  if single then return m.codeOf (v code)
  let pair := code / 2 * 2
  let (pos, neg) := if code % 2 == 0 then (pair, pair + 1) else (pair + 1, pair)
  return m.codeOf (v pos - v neg)

def device (m : MockMCP3xxx) : MockSPIDevice where
  transfer _ tx := do
    let nbits := tx.size * 8
    let bit (i : Nat) : Bool := (tx.get! (i / 8) >>> (7 - (i % 8)).toUInt8) &&& 1 == 1
    let start := (List.range nbits).find? bit
    let mut out : Array Bool := Array.replicate nbits true
    if let some s := start then
      if s + 4 < nbits then
        let single := bit (s + 1)
        let code := (if bit (s + 2) then 4 else 0) + (if bit (s + 3) then 2 else 0) + (if bit (s + 4) then 1 else 0)
        let raw ← m.sample single code
        let b := m.chip.bits
        for i in [s + 6:nbits] do
          let k := i - (s + 6)   -- 0 是 null bit，1…b 是讀值（最高位元先）
          out := out.set! i (if k == 0 || k > b then false else (raw >>> (b - k)) &&& 1 == 1)
        m.conversions.modify (· + 1)
    let mut rx := ByteArray.empty
    for byte in [0:tx.size] do
      let mut v : UInt8 := 0
      for j in [0:8] do
        v := v * 2 + (if out[byte * 8 + j]! then 1 else 0)
      rx := rx.push v
    return rx

end MockMCP3xxx

/-- 在模擬板的 SPI `bus`.`device` 接一顆模擬的 MCP3xxx。 -/
def MockBoard.addMCP3xxx (b : MockBoard) (chip : MCPChip := .mcp3008) (bus : Nat := 0) (device : Nat := 0)
    (vref : Float := 3.3) : IO MockMCP3xxx := do
  let m : MockMCP3xxx := { chip, vref, volts := ← IO.mkRef (Array.replicate chip.channels 0),
                           conversions := ← IO.mkRef 0 }
  b.addSPI bus device m.device
  return m

def MockBoard.addMCP3008 (b : MockBoard) (bus : Nat := 0) (device : Nat := 0) (vref : Float := 3.3) :
    IO MockMCP3xxx :=
  b.addMCP3xxx .mcp3008 bus device vref

end LeanPi
