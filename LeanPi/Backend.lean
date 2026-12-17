/-!
# 後端介面

裝置（`LED`、`Button`……）只透過 `Factory` 取得腳位，所以同一支程式可以接到
Linux 核心（真的樹莓派）或模擬後端（沒有硬體的電腦、測試）。

腳位編號一律用 BCM 編號（gpiozero 的預設，例如 `GPIO17`），也就是 GPIO chip 上的線號。
這一層的值都是**實體電位**（`true` = 高電位）；「按下」「亮」這類邏輯意義由裝置層處理。
-/
namespace LeanPi

/-- 輸入腳的內部偏壓電阻。 -/
inductive Bias where
  /-- 不改變目前設定。 -/
  | asIs
  /-- 關閉內部電阻（外部自己接電阻）。 -/
  | disabled
  | pullUp
  | pullDown
  deriving Repr, BEq, Inhabited, DecidableEq

/-- 要偵測的邊緣。 -/
inductive EdgeDetect where
  | none
  | rising
  | falling
  | both
  deriving Repr, BEq, Inhabited, DecidableEq

/-- 輸出腳的驅動方式。 -/
inductive Drive where
  | pushPull
  | openDrain
  | openSource
  deriving Repr, BEq, Inhabited, DecidableEq

inductive Edge where
  | rising
  | falling
  deriving Repr, BEq, Inhabited, DecidableEq

/-- 一個邊緣事件；`timestampNs` 是 CLOCK_MONOTONIC 的奈秒，與 `IO.monoNanosNow` 同一個時鐘。 -/
structure LineEvent where
  edge : Edge
  timestampNs : Nat
  deriving Repr, BEq, Inhabited

structure OutputConfig where
  initial : Bool := false
  drive : Drive := .pushPull
  deriving Repr, Inhabited

structure InputConfig where
  bias : Bias := .asIs
  edges : EdgeDetect := .none
  /-- 去彈跳時間（微秒），0 表示不去彈跳。 -/
  debounceUs : Nat := 0
  deriving Repr, Inhabited

/-- 一條申請成輸出的 GPIO 線。沒有辦法從輸入線得到這個型別，所以不會把輸入腳當輸出寫。 -/
structure OutputLine where
  pin : Nat
  write : Bool → IO Unit
  /-- 讀回目前輸出的電位。 -/
  read : IO Bool
  close : IO Unit

/-- 一條申請成輸入的 GPIO 線。 -/
structure InputLine where
  pin : Nat
  read : IO Bool
  /-- 等下一個邊緣事件（需要申請時開了 `edges`），最多等 `timeoutMs` 毫秒。 -/
  waitEvent : (timeoutMs : Nat) → IO (Option LineEvent)
  close : IO Unit

structure PWMConfig where
  /-- 頻率（Hz）。 -/
  frequency : Float := 100
  /-- 工作週期 0.0–1.0（高電位時間占比）。 -/
  dutyCycle : Float := 0
  deriving Repr, Inhabited

/-- 一隻 PWM 輸出腳（硬體 PWM 或軟體 PWM）。 -/
structure PWMLine where
  pin : Nat
  /-- 是否為硬體 PWM（時序由晶片產生，適合伺服馬達）。 -/
  isHardware : Bool
  setFrequency : Float → IO Unit
  setDutyCycle : Float → IO Unit
  frequency : IO Float
  dutyCycle : IO Float
  close : IO Unit

/-- 一條 I2C 匯流排。位址是 7 位元（0x03–0x77）。 -/
structure I2CBusLine where
  bus : Nat
  /-- 寫 `write`，再以重複啟動讀 `readLen` 個位元組。 -/
  transfer : (addr : Nat) → (write : ByteArray) → (readLen : Nat) → IO ByteArray
  /-- 位址上有沒有裝置回應。 -/
  probe : (addr : Nat) → IO Bool
  close : IO Unit

/-- SPI 設定。樹莓派的 SPI0 在 GPIO10（MOSI）、GPIO9（MISO）、GPIO11（SCLK），
晶片選擇 CE0 = GPIO8（裝置 0）、CE1 = GPIO7（裝置 1）。 -/
structure SPIConfig where
  /-- SPI 模式 0–3（CPOL、CPHA）。 -/
  mode : Nat := 0
  bitsPerWord : Nat := 8
  speedHz : Nat := 1_000_000
  deriving Repr, Inhabited, BEq

/-- 檢查 SPI 設定：模式 0–3、每字 1–32 位元、時脈大於 0。 -/
def SPIConfig.validate (c : SPIConfig) : IO Unit := do
  unless c.mode < 4 do throw <| IO.userError s!"leanpi: SPI 模式必須是 0–3（收到 {c.mode}）"
  unless 1 ≤ c.bitsPerWord && c.bitsPerWord ≤ 32 do
    throw <| IO.userError s!"leanpi: SPI 每字位元數必須是 1–32（收到 {c.bitsPerWord}）"
  unless c.speedHz > 0 do throw <| IO.userError "leanpi: SPI 時脈必須大於 0"

/-- 一個 SPI 裝置（`/dev/spidevB.C`）。 -/
structure SPILine where
  bus : Nat
  device : Nat
  config : SPIConfig
  /-- 全雙工：送出 `tx`，回傳同時收到的同樣長度資料。 -/
  transfer : (tx : ByteArray) → IO ByteArray
  close : IO Unit

/-- 腳位工廠：一個後端（Linux、模擬……）。 -/
structure Factory where
  name : String
  output : (pin : Nat) → OutputConfig → IO OutputLine
  input : (pin : Nat) → InputConfig → IO InputLine
  pwm : (pin : Nat) → PWMConfig → IO PWMLine
  i2c : (bus : Nat) → IO I2CBusLine
  spi : (bus device : Nat) → SPIConfig → IO SPILine

end LeanPi
