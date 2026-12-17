import LeanPi.Backend
import LeanPi.FFI
import LeanPi.Backend.SoftPWM
import LeanPi.Backend.SysfsPWM

/-!
# Linux 後端：GPIO 字元裝置 v2

用核心的 `/dev/gpiochipN`（libgpiod v2 底下的同一套 ioctl），樹莓派 1～5 都適用。
-/
namespace LeanPi.Linux

open LeanPi.FFI

/-- 樹莓派主 GPIO 控制器的 chip label，依優先順序。 -/
def piChipLabels : List String :=
  ["pinctrl-rp1",      -- Raspberry Pi 5（RP1 南橋）
   "pinctrl-bcm2712",  -- Raspberry Pi 5 早期核心
   "pinctrl-bcm2711",  -- Raspberry Pi 4、400、CM4
   "pinctrl-bcm2835"]  -- Raspberry Pi 1、2、3、Zero

/-- 列出 `/dev` 下所有 GPIO chip 的路徑（依編號排序）。 -/
def listChips (devDir : System.FilePath := "/dev") : IO (Array System.FilePath) := do
  unless ← devDir.isDir do return #[]
  let entries ← devDir.readDir
  let chips := entries.filter (·.fileName.startsWith "gpiochip")
  let num (e : IO.FS.DirEntry) : Nat := (e.fileName.drop 8).toNat?.getD 0
  return (chips.qsort (fun a b => num a < num b)).map (·.path)

/-- 找樹莓派的主 GPIO chip。可用環境變數 `LEANPI_GPIOCHIP` 指定（例如 `/dev/gpiochip4`）。 -/
def findChip : IO System.FilePath := do
  if let some p ← IO.getEnv "LEANPI_GPIOCHIP" then
    return p
  let chips ← listChips
  if chips.isEmpty then
    throw <| IO.userError <|
      "leanpi: 找不到任何 /dev/gpiochip*。這台電腦不是樹莓派，或 GPIO 字元裝置沒有開啟。" ++
      "沒有硬體時可以用模擬後端：LEANPI_BACKEND=mock"
  let mut infos : Array (System.FilePath × String) := #[]
  for c in chips do
    try
      let i ← gpioChipInfo c.toString
      infos := infos.push (c, i.label)
    catch _ => pure ()
  for l in piChipLabels do
    if let some (c, _) := infos.find? (·.2 == l) then
      return c
  -- 不是樹莓派的板子：用第一個 chip，並提醒。
  IO.eprintln s!"leanpi: 警告：沒有找到樹莓派的 GPIO chip，改用 {chips[0]!}（可用 LEANPI_GPIOCHIP 指定）"
  return chips[0]!

private def biasCode : Bias → UInt8
  | .asIs => 0 | .disabled => 1 | .pullUp => 2 | .pullDown => 3

private def edgeCode : EdgeDetect → UInt8
  | .none => 0 | .rising => 1 | .falling => 2 | .both => 3

private def driveCode : Drive → UInt8
  | .pushPull => 0 | .openDrain => 1 | .openSource => 2

/-- 把 C 層的事件編碼解回 `LineEvent`。 -/
def decodeEvent (code : UInt64) : Option LineEvent :=
  if code == 0 then none
  else
    let edge := if code &&& 3 == 1 then Edge.rising else Edge.falling
    some { edge, timestampNs := (code >>> 2).toNat }

/-- 一次最多等多久（毫秒）；超過的等待切成好幾段，避免 `UInt32` 溢位。 -/
private def maxWaitChunk : Nat := 1000000

def consumer : String := "leanpi"

/-- 申請一條輸出線。 -/
def outputLine (chip : System.FilePath) (pin : Nat) (cfg : OutputConfig) : IO OutputLine := do
    let h ← gpioRequestLine chip.toString pin.toUInt32 1 0 0 (driveCode cfg.drive) 0
      (if cfg.initial then 1 else 0) consumer
    return {
      pin
      write := fun v => gpioSet h v
      read := gpioGet h
      close := h.close
    }

/-- 以指定的 GPIO chip 建立 Linux 後端。`fourChannelPWM`：Pi 5 的 RP1 有 4 個 PWM 通道。 -/
def factoryFor (chip : System.FilePath) (fourChannelPWM := false) : Factory where
  name := s!"linux ({chip})"
  output := outputLine chip
  pwm pin cfg := do
    if (← SysfsPWM.hardwarePins).contains pin then
      if let some (pc, ch) ← SysfsPWM.locate pin fourChannelPWM then
        return ← SysfsPWM.open pin pc ch cfg
    SoftPWM.create (← outputLine chip pin {}) cfg
  i2c bus := do
    let path := s!"/dev/i2c-{bus}"
    let h ← try devOpen path catch e =>
      throw <| IO.userError s!"{e}（I2C 要先啟用：sudo raspi-config nonint do_i2c 0，或在 config.txt 加 dtparam=i2c_arm=on）"
    let checkAddr (a : Nat) : IO Unit :=
      unless a < 0x80 do throw <| IO.userError s!"leanpi: I2C 位址 {a} 超出 7 位元範圍"
    return {
      bus
      transfer := fun addr wr n => do
        checkAddr addr
        i2cTransfer h addr.toUInt16 wr n.toUInt32
      probe := fun addr => do checkAddr addr; i2cProbe h addr.toUInt16
      close := h.close
    }
  spi bus device cfg := do
    cfg.validate
    let path := s!"/dev/spidev{bus}.{device}"
    let h ← try devOpen path catch e =>
      let howto := if bus == 0 then "sudo raspi-config nonint do_spi 0，或在 config.txt 加 dtparam=spi=on"
        else s!"在 config.txt 加 dtoverlay=spi{bus}-{device+1}cs"
      throw <| IO.userError s!"{e}（SPI 要先啟用：{howto}）"
    try spiConfigure h cfg.mode.toUInt8 cfg.bitsPerWord.toUInt8 cfg.speedHz.toUInt32
    catch e => h.close; throw e
    return {
      bus, device, config := cfg
      transfer := fun tx => spiTransfer h tx cfg.speedHz.toUInt32 cfg.bitsPerWord.toUInt8
      close := h.close
    }
  input pin cfg := do
    let h ← gpioRequestLine chip.toString pin.toUInt32 0 (biasCode cfg.bias) (edgeCode cfg.edges) 0
      cfg.debounceUs.toUInt32 0 consumer
    return {
      pin
      read := gpioGet h
      waitEvent := fun timeoutMs => do
        if cfg.edges == .none then
          throw <| IO.userError s!"leanpi: GPIO{pin} 申請時沒有開邊緣偵測"
        let mut left := timeoutMs
        repeat
          let chunk := min left maxWaitChunk
          if let some e := decodeEvent (← gpioReadEvent h chunk.toUInt32) then
            return some e
          left := left - chunk
          if left == 0 then break
        return none
      close := h.close
    }

/-- 自動找樹莓派 GPIO chip 的 Linux 後端。 -/
def factory : IO Factory := do
  let chip ← findChip
  let label ← try pure (← gpioChipInfo chip.toString).label catch _ => pure ""
  return factoryFor chip (fourChannelPWM := label == "pinctrl-rp1" || label == "pinctrl-bcm2712")

end LeanPi.Linux
