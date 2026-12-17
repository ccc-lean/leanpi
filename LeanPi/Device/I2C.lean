import LeanPi.Core

/-!
# I2C：`I2CBus`、`I2CDevice`

```lean
let bus ← I2CBus.open 1
IO.println (← bus.scan)            -- 例如 [0x76]
let dev ← I2CDevice.new 0x76
let id ← dev.readRegister 0xD0
```

樹莓派的 I2C 在 GPIO2（SDA）、GPIO3（SCL），匯流排編號 1；要先啟用（`sudo raspi-config nonint do_i2c 0`）。
-/
namespace LeanPi

/-- 一條 I2C 匯流排（用來掃描；讀寫裝置請用 `I2CDevice`）。 -/
structure I2CBus where
  line : I2CBusLine

namespace I2CBus

def «open» (bus : Nat := 1) (factory : Option Factory := none) : IO I2CBus := do
  return { line := ← (← resolveFactory factory).i2c bus }

/-- 掃描 0x08–0x77，回傳有回應的位址（同 `i2cdetect -y 1`）。 -/
def scan (b : I2CBus) (first := 0x08) (last := 0x77) : IO (List Nat) := do
  let mut found := #[]
  for a in [first:last+1] do
    if ← b.line.probe a then found := found.push a
  return found.toList

def close (b : I2CBus) : IO Unit := b.line.close

end I2CBus

/-- 匯流排上的一個裝置。 -/
structure I2CDevice where
  line : I2CBusLine
  address : Nat

namespace I2CDevice

def new (address : Nat) (bus : Nat := 1) (factory : Option Factory := none) : IO I2CDevice := do
  if address < 0x03 || address > 0x77 then
    throw <| IO.userError s!"leanpi: I2C 位址 {hex2 address} 不在 0x03–0x77"
  return { line := ← (← resolveFactory factory).i2c bus, address }

def writeBytes (d : I2CDevice) (bs : ByteArray) : IO Unit :=
  discard <| d.line.transfer d.address bs 0

def readBytes (d : I2CDevice) (n : Nat) : IO ByteArray :=
  d.line.transfer d.address .empty n

/-- 寫 `bs` 後以重複啟動讀 `n` 個位元組。 -/
def writeRead (d : I2CDevice) (bs : ByteArray) (n : Nat) : IO ByteArray :=
  d.line.transfer d.address bs n

def readRegisters (d : I2CDevice) (reg n : Nat) : IO ByteArray := do
  let r ← d.writeRead (ByteArray.mk #[reg.toUInt8]) n
  if r.size != n then throw <| IO.userError s!"leanpi: I2C {hex2 d.address} 讀到 {r.size} 個位元組，預期 {n}"
  return r

def readRegister (d : I2CDevice) (reg : Nat) : IO UInt8 := do
  return (← d.readRegisters reg 1).get! 0

def writeRegisters (d : I2CDevice) (reg : Nat) (bs : List UInt8) : IO Unit :=
  d.writeBytes (ByteArray.mk (#[reg.toUInt8] ++ bs.toArray))

def writeRegister (d : I2CDevice) (reg : Nat) (v : UInt8) : IO Unit :=
  d.writeRegisters reg [v]

/-- 讀一個 16 位元無號數（`bigEndian := false` 為小端，低位元組在前）。 -/
def readU16 (d : I2CDevice) (reg : Nat) (bigEndian := false) : IO Nat := do
  let b ← d.readRegisters reg 2
  let (lo, hi) := if bigEndian then (b.get! 1, b.get! 0) else (b.get! 0, b.get! 1)
  return lo.toNat + hi.toNat * 256

def close (d : I2CDevice) : IO Unit := d.line.close

end I2CDevice

/-! ## 位元組工具（給驅動程式用） -/

/-- 小端 16 位元無號數。 -/
def u16le (b : ByteArray) (i : Nat) : Int := (b.get! i).toNat + (b.get! (i+1)).toNat * 256

/-- 小端 16 位元有號數。 -/
def s16le (b : ByteArray) (i : Nat) : Int :=
  let v := u16le b i
  if v ≥ 32768 then v - 65536 else v

/-- 8 位元有號數。 -/
def s8 (x : UInt8) : Int := if x.toNat ≥ 128 then (x.toNat : Int) - 256 else x.toNat

end LeanPi
