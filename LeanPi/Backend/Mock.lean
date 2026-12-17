import LeanPi.Backend
import LeanPi.Util
import Std.Data.HashMap

/-!
# 模擬後端

沒有樹莓派也能跑程式與測試：

- 輸出腳：記錄每次寫入（時間戳、電位），可用 `MockBoard.level`、`MockBoard.history` 查。
- 輸入腳：用 `MockBoard.drive` 模擬外部訊號（例如按下按鈕 = 把腳拉到低電位），
  沒有外部訊號時依偏壓（上拉讀到高、下拉讀到低）。有開邊緣偵測時會產生事件。
- 跟核心一樣，同一隻腳不能同時被申請兩次。
-/
namespace LeanPi

inductive MockMode where
  | free
  | input (cfg : InputConfig)
  | output
  | pwm
  deriving Inhabited

structure MockPin where
  mode : MockMode := .free
  /-- 外部電路驅動的電位；`none` 表示沒人驅動（懸空）。 -/
  driven : Option Bool := none
  /-- 輸出腳目前輸出的電位。 -/
  out : Bool := false
  /-- 尚未被讀走的邊緣事件。 -/
  events : Array LineEvent := #[]
  /-- 輸出腳的寫入歷史：(CLOCK_MONOTONIC 奈秒, 電位)。 -/
  history : Array (Nat × Bool) := #[]
  /-- PWM 腳目前的 (頻率, 工作週期)。 -/
  pwm : Float × Float := (0, 0)
  /-- PWM 設定的歷史：(奈秒, 頻率, 工作週期)。 -/
  pwmHistory : Array (Nat × Float × Float) := #[]
  /-- 目前持有這隻腳的申請編號（關閉舊的 handle 不會影響後來的申請）。 -/
  owner : Nat := 0
  deriving Inhabited

/-- 一個模擬的 I2C 裝置：收到「寫 `write`、讀 `readLen` 位元組」時回傳讀到的資料。 -/
structure MockI2CDevice where
  transfer : (write : ByteArray) → (readLen : Nat) → IO ByteArray

/-- 常見的「暫存器指標」型 I2C 裝置：寫入的第一個位元組設定指標，之後寫入或讀取都從指標開始、自動遞增。 -/
structure MockRegisters where
  regs : IO.Ref ByteArray
  /-- 收到的每一筆寫入（含開頭的暫存器位址）。 -/
  writes : IO.Ref (Array ByteArray)

namespace MockRegisters

def new (init : List (Nat × UInt8) := []) (size := 256) : IO MockRegisters := do
  let mut r := ByteArray.mk (Array.replicate size 0)
  for (a, v) in init do
    if a < size then r := r.set! a v
  return { regs := ← IO.mkRef r, writes := ← IO.mkRef #[] }

def get (m : MockRegisters) (a : Nat) : IO UInt8 := return (← m.regs.get).get! a
def set (m : MockRegisters) (a : Nat) (v : UInt8) : IO Unit := m.regs.modify (·.set! a v)

/-- 把一段位元組放到 `a` 開始的暫存器。 -/
def setBytes (m : MockRegisters) (a : Nat) (bs : List UInt8) : IO Unit := do
  for (b, i) in bs.zipIdx do m.set (a + i) b

def device (m : MockRegisters) : MockI2CDevice where
  transfer write readLen := do
    let size := (← m.regs.get).size
    let mut ptr := 0
    if write.size > 0 then
      m.writes.modify (·.push write)
      ptr := write.get! 0 |>.toNat
      for i in [1:write.size] do
        m.set ((ptr + i - 1) % size) (write.get! i)
      ptr := (ptr + write.size - 1) % size
      if write.size == 1 then ptr := write.get! 0 |>.toNat
    let regs ← m.regs.get
    let mut out := ByteArray.empty
    for i in [0:readLen] do
      out := out.push (regs.get! ((ptr + i) % size))
    return out

end MockRegisters

/-- 一個模擬的 SPI 裝置：收到送出的位元組（與 SPI 設定），回傳同時收到的同樣長度資料。 -/
structure MockSPIDevice where
  transfer : SPIConfig → ByteArray → IO ByteArray

/-- 一塊模擬的板子。 -/
structure MockBoard where
  pins : IO.Ref (Std.HashMap Nat MockPin)
  nextOwner : IO.Ref Nat
  /-- (匯流排, 位址) → 模擬的 I2C 裝置。 -/
  i2cDevices : IO.Ref (Std.HashMap (Nat × Nat) MockI2CDevice)
  /-- (匯流排, 晶片選擇) → 模擬的 SPI 裝置。 -/
  spiDevices : IO.Ref (Std.HashMap (Nat × Nat) MockSPIDevice)
  /-- 每一筆 SPI 傳輸：(匯流排, 晶片選擇, 送出, 收到)。 -/
  spiLog : IO.Ref (Array (Nat × Nat × ByteArray × ByteArray))
  /-- 輸出腳電位改變時呼叫的模擬電路（例如模擬的超音波感測器在觸發腳變低時送回聲波脈衝）。 -/
  outputHooks : IO.Ref (Std.HashMap Nat (Bool → IO Unit))
  /-- 可用的 GPIO 編號是 `0 … numPins-1`（樹莓派排針是 GPIO0–27）。 -/
  numPins : Nat
  /-- 每次輸出改變時印一行到 stdout（給範例用）。 -/
  verbose : Bool

namespace MockBoard

def new (numPins : Nat := 28) (verbose := false) : IO MockBoard := do
  let pins ← IO.mkRef {}
  let i2cDevices ← IO.mkRef {}
  let spiDevices ← IO.mkRef {}
  let spiLog ← IO.mkRef #[]
  let outputHooks ← IO.mkRef {}
  return { pins, nextOwner := ← IO.mkRef 1, i2cDevices, spiDevices, spiLog, outputHooks, numPins, verbose }

def getPin (b : MockBoard) (pin : Nat) : IO MockPin :=
  return (← b.pins.get).getD pin {}

private def modifyPin (b : MockBoard) (pin : Nat) (f : MockPin → MockPin) : IO Unit :=
  b.pins.modify fun m => m.insert pin (f (m.getD pin {}))

/-- 一隻腳目前的實體電位。 -/
def levelOf (p : MockPin) : Bool :=
  match p.mode with
  | .output => p.out
  | .pwm => p.pwm.2 ≥ 1
  | .input cfg =>
    match p.driven with
    | some v => v
    | none => cfg.bias == .pullUp
  | .free => p.driven.getD false

def level (b : MockBoard) (pin : Nat) : IO Bool :=
  return levelOf (← b.getPin pin)

/-- 輸出腳的寫入歷史（只含電位真的改變的寫入）。 -/
def history (b : MockBoard) (pin : Nat) : IO (Array (Nat × Bool)) :=
  return (← b.getPin pin).history

def clearHistory (b : MockBoard) (pin : Nat) : IO Unit :=
  b.modifyPin pin fun p => { p with history := #[], pwmHistory := #[] }

/-- PWM 腳目前的 (頻率, 工作週期)；不是 PWM 腳時為 `none`。 -/
def pwmState (b : MockBoard) (pin : Nat) : IO (Option (Float × Float)) := do
  let p ← b.getPin pin
  match p.mode with
  | .pwm => return some p.pwm
  | _ => return none

def pwmHistory (b : MockBoard) (pin : Nat) : IO (Array (Nat × Float × Float)) :=
  return (← b.getPin pin).pwmHistory

/-- 這隻腳現在有沒有被申請。 -/
def isClaimed (b : MockBoard) (pin : Nat) : IO Bool := do
  match (← b.getPin pin).mode with
  | .free => return false
  | _ => return true

private def edgeWanted (cfg : InputConfig) (e : Edge) : Bool :=
  match cfg.edges, e with
  | .both, _ => true
  | .rising, .rising => true
  | .falling, .falling => true
  | _, _ => false

/-- 模擬外部電路：把腳驅動到 `v`（`none` = 放開，回到偏壓決定的電位）。
有開邊緣偵測且電位改變時，產生事件。 -/
def drive (b : MockBoard) (pin : Nat) (v : Option Bool) (timestampNs : Option Nat := none) : IO Unit := do
  let now ← match timestampNs with
    | some t => pure t
    | none => IO.monoNanosNow
  b.modifyPin pin fun p =>
    let before := levelOf p
    let p := { p with driven := v }
    let after := levelOf p
    match p.mode with
    | .input cfg =>
      if before != after then
        let e := if after then Edge.rising else Edge.falling
        if edgeWanted cfg e then { p with events := p.events.push { edge := e, timestampNs := now } }
        else p
      else p
    | _ => p

/-- 在輸出腳 `pin` 接上一段模擬電路：電位改變時呼叫 `h 新電位`（在寫入的執行緒裡同步執行）。 -/
def onOutput (b : MockBoard) (pin : Nat) (h : Bool → IO Unit) : IO Unit :=
  b.outputHooks.modify (·.insert pin h)

/-- 接一個按鈕到 GND 的情況：按下 = 低電位。 -/
def press (b : MockBoard) (pin : Nat) : IO Unit := b.drive pin (some false)
def release (b : MockBoard) (pin : Nat) : IO Unit := b.drive pin none

private def claim (b : MockBoard) (pin : Nat) (mode : MockMode) : IO Nat := do
  if pin ≥ b.numPins then
    throw <| IO.userError s!"leanpi(mock): GPIO{pin} 不存在（0–{b.numPins - 1}）"
  if ← b.isClaimed pin then
    throw <| IO.userError s!"leanpi(mock): GPIO{pin} 已經被使用（Device or resource busy）"
  let owner ← b.nextOwner.modifyGet fun n => (n, n + 1)
  b.modifyPin pin fun p => { p with mode, events := #[], owner }
  return owner

private def release' (b : MockBoard) (pin owner : Nat) : IO Unit :=
  b.modifyPin pin fun p =>
    if p.owner == owner then { p with mode := .free, events := #[], owner := 0 } else p

private def checkOwner (b : MockBoard) (pin owner : Nat) : IO MockPin := do
  let p ← b.getPin pin
  if p.owner != owner then
    throw <| IO.userError s!"leanpi(mock): GPIO{pin} 已經關閉"
  return p

private def writeOut (b : MockBoard) (pin owner : Nat) (v : Bool) : IO Unit := do
  let p ← b.checkOwner pin owner
  if p.out != v || p.history.isEmpty then
    let now ← IO.monoNanosNow
    b.modifyPin pin fun p => { p with out := v, history := p.history.push (now, v) }
    if b.verbose then IO.println s!"[mock] GPIO{pin} → {if v then 1 else 0}"
    if p.out != v then
      if let some h := (← b.outputHooks.get).get? pin then h v

/-- 從佇列取一個事件，最多等 `timeoutMs` 毫秒。 -/
private partial def waitEvent (b : MockBoard) (pin owner : Nat) (deadline : Nat) : IO (Option LineEvent) := do
  let p ← b.checkOwner pin owner
  if h : 0 < p.events.size then
    let e := p.events[0]
    b.modifyPin pin fun p => { p with events := p.events.extract 1 p.events.size }
    return some e
  if (← IO.monoNanosNow) ≥ deadline then return none
  IO.sleep 1
  waitEvent b pin owner deadline

private def setPWM (b : MockBoard) (pin owner : Nat) (f d : Float) : IO Unit := do
  let p ← b.checkOwner pin owner
  if f ≤ 0 then throw <| IO.userError "leanpi: PWM 頻率必須大於 0"
  let d := if d < 0 then 0 else if d > 1 then 1 else d
  if p.pwm != (f, d) || p.pwmHistory.isEmpty then
    let now ← IO.monoNanosNow
    b.modifyPin pin fun p => { p with pwm := (f, d), pwmHistory := p.pwmHistory.push (now, f, d) }
    if b.verbose then IO.println s!"[mock] GPIO{pin} PWM {fmtFloat f} Hz, {fmtFloat (d * 100)}%"

/-- 在模擬的 I2C 匯流排 `bus` 的位址 `addr` 接上一個裝置。 -/
def addI2C (b : MockBoard) (bus addr : Nat) (d : MockI2CDevice) : IO Unit :=
  b.i2cDevices.modify (·.insert (bus, addr) d)

def removeI2C (b : MockBoard) (bus addr : Nat) : IO Unit :=
  b.i2cDevices.modify (·.erase (bus, addr))

/-- 在模擬的 SPI 匯流排 `bus` 的晶片選擇 `device` 上接一個裝置。 -/
def addSPI (b : MockBoard) (bus device : Nat) (d : MockSPIDevice) : IO Unit :=
  b.spiDevices.modify (·.insert (bus, device) d)

def removeSPI (b : MockBoard) (bus device : Nat) : IO Unit :=
  b.spiDevices.modify (·.erase (bus, device))

def factory (b : MockBoard) : Factory where
  name := "mock"
  spi bus device cfg := do
    cfg.validate
    unless device < 3 do
      throw <| IO.userError s!"leanpi(mock): open /dev/spidev{bus}.{device}: 裝置不存在（SPI 要先啟用）"
    let closed ← IO.mkRef false
    return {
      bus, device, config := cfg
      transfer := fun tx => do
        if ← closed.get then throw <| IO.userError s!"leanpi(mock): SPI{bus}.{device} 已經關閉"
        -- 沒接裝置時 MISO 沒人驅動，模擬成全部讀到 0
        let rx ← match (← b.spiDevices.get).get? (bus, device) with
          | some d => d.transfer cfg tx
          | none => pure (ByteArray.mk (Array.replicate tx.size 0))
        let rx := if rx.size == tx.size then rx
          else ByteArray.mk (Array.ofFn (n := tx.size) fun i => if h : i.val < rx.size then rx[i.val] else 0)
        b.spiLog.modify (·.push (bus, device, tx, rx))
        if b.verbose then IO.println s!"[mock] SPI{bus}.{device} → {hexBytes tx} ← {hexBytes rx}"
        return rx
      close := closed.set true
    }
  i2c bus := do
    let closed ← IO.mkRef false
    let check : IO Unit := do
      if ← closed.get then throw <| IO.userError s!"leanpi(mock): I2C 匯流排 {bus} 已經關閉"
    return {
      bus
      transfer := fun addr wr n => do
        check
        if wr.size == 0 && n == 0 then
          throw (IO.userError "leanpi: I2C 傳輸至少要寫或讀一個位元組")
        let some d := (← b.i2cDevices.get).get? (bus, addr)
          | throw (IO.userError s!"leanpi(mock): I2C 位址 {hex2 addr} 傳輸失敗：裝置沒有回應：檢查接線、位址（i2cdetect）、電源")
        d.transfer wr n
      probe := fun addr => do check; return (← b.i2cDevices.get).contains (bus, addr)
      close := closed.set true
    }
  pwm pin cfg := do
    let o ← b.claim pin .pwm
    b.setPWM pin o cfg.frequency cfg.dutyCycle
    return {
      pin
      isHardware := true
      setFrequency := fun f => do let p ← b.checkOwner pin o; b.setPWM pin o f p.pwm.2
      setDutyCycle := fun d => do let p ← b.checkOwner pin o; b.setPWM pin o p.pwm.1 d
      frequency := return (← b.checkOwner pin o).pwm.1
      dutyCycle := return (← b.checkOwner pin o).pwm.2
      close := b.release' pin o
    }
  output pin cfg := do
    let o ← b.claim pin .output
    b.writeOut pin o cfg.initial
    return {
      pin
      write := b.writeOut pin o
      read := do let p ← b.checkOwner pin o; return levelOf p
      close := b.release' pin o
    }
  input pin cfg := do
    let o ← b.claim pin (.input cfg)
    return {
      pin
      read := do let p ← b.checkOwner pin o; return levelOf p
      waitEvent := fun timeoutMs => do
        if cfg.edges == .none then
          throw <| IO.userError s!"leanpi: GPIO{pin} 申請時沒有開邊緣偵測"
        b.waitEvent pin o ((← IO.monoNanosNow) + timeoutMs * 1000000)
      close := b.release' pin o
    }

end MockBoard
end LeanPi
