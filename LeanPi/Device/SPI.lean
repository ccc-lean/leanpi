import LeanPi.Core

/-!
# SPI：`SPIDevice`

```lean
let dev ← SPIDevice.new (bus := 0) (device := 0)     -- /dev/spidev0.0
let rx ← dev.transferList [0x01, 0x80, 0x00]        -- 全雙工：送三個、收三個
```

樹莓派的 SPI0：MOSI = GPIO10、MISO = GPIO9、SCLK = GPIO11，
晶片選擇 CE0 = GPIO8（`device := 0`）、CE1 = GPIO7（`device := 1`）。
要先啟用（`sudo raspi-config nonint do_spi 0`）。
-/
namespace LeanPi

/-- 接在 SPI 匯流排上的一個裝置。 -/
structure SPIDevice where
  line : SPILine

namespace SPIDevice

/-- 打開 `/dev/spidev{bus}.{device}`。`mode` 是 SPI 模式 0–3，`speedHz` 是最高時脈。 -/
def new (bus : Nat := 0) (device : Nat := 0) (mode : Nat := 0) (speedHz : Nat := 1_000_000)
    (bitsPerWord : Nat := 8) (factory : Option Factory := none) : IO SPIDevice := do
  let cfg : SPIConfig := { mode, speedHz, bitsPerWord }
  cfg.validate
  return { line := ← (← resolveFactory factory).spi bus device cfg }

def bus (d : SPIDevice) : Nat := d.line.bus
def device (d : SPIDevice) : Nat := d.line.device
def config (d : SPIDevice) : SPIConfig := d.line.config

/-- 全雙工傳輸：送出 `tx`，回傳同時收到的同樣長度資料。 -/
def transfer (d : SPIDevice) (tx : ByteArray) : IO ByteArray := d.line.transfer tx

def transferList (d : SPIDevice) (tx : List UInt8) : IO (List UInt8) :=
  return (← d.transfer (ByteArray.mk tx.toArray)).toList

/-- 只送不收（收到的資料丟掉）。 -/
def write (d : SPIDevice) (bs : List UInt8) : IO Unit :=
  discard <| d.transferList bs

/-- 送 `n` 個 `fill`（預設 0），回傳收到的資料。 -/
def read (d : SPIDevice) (n : Nat) (fill : UInt8 := 0) : IO ByteArray :=
  d.transfer (ByteArray.mk (Array.replicate n fill))

def close (d : SPIDevice) : IO Unit := d.line.close

end SPIDevice

end LeanPi
