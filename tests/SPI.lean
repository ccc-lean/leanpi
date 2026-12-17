import LeanPi
import tests.Harness
open LeanPi LeanPi.Test

namespace LeanPi.Test.SPI

def bytes (l : List UInt8) : ByteArray := ByteArray.mk l.toArray

/-- MOSI 直接接回 MISO 的模擬裝置。 -/
def loopback : MockSPIDevice := { transfer := fun _ tx => pure tx }

def run : IO Unit := do
  section_ "MCP3xxx 指令編碼" do
    checkEq "MCP3008 CH0 單端" (MCPChip.mcp3008.request 0).toList [0x01, 0x80, 0x00]
    checkEq "MCP3008 CH7 單端" (MCPChip.mcp3008.request 7).toList [0x01, 0xF0, 0x00]
    checkEq "MCP3008 差動 3" (MCPChip.mcp3008.request 3 (differential := true)).toList [0x01, 0x30, 0x00]
    checkEq "MCP3208 CH0 單端" (MCPChip.mcp3208.request 0).toList [0x06, 0x00, 0x00]
    checkEq "MCP3208 CH5 單端" (MCPChip.mcp3208.request 5).toList [0x07, 0x40, 0x00]
    checkEq "MCP3208 差動 2" (MCPChip.mcp3208.request 2 (differential := true)).toList [0x04, 0x80, 0x00]
    checkEq "10 位元解碼（遮掉高阻抗位元）" (MCPChip.mcp3008.decode (bytes [0xFF, 0xFA, 0xA5])) 0x2A5
    checkEq "12 位元解碼" (MCPChip.mcp3208.decode (bytes [0xFF, 0xEA, 0xBC])) 0xABC
    checkEq "最大值" (MCPChip.mcp3008.maxRaw, MCPChip.mcp3208.maxRaw) (1023, 4095)
    checkEq "通道數" (MCPChip.mcp3004.channels, MCPChip.mcp3208.channels) (4, 8)

  section_ "模擬 MCP3xxx 的位元時序" do
    let b ← MockBoard.new
    let m ← b.addMCP3008
    let d := m.device
    m.setRaw 0 0x3FF
    checkEq "讀值 1023 的回應" (← d.transfer {} (MCPChip.mcp3008.request 0)).toList [0xFF, 0xFB, 0xFF]
    m.setRaw 0 0
    checkEq "讀值 0 的回應" (← d.transfer {} (MCPChip.mcp3008.request 0)).toList [0xFF, 0xF8, 0x00]
    m.setRaw 0 0x2A5
    checkEq "讀值 0x2A5 的回應" (← d.transfer {} (MCPChip.mcp3008.request 0)).toList [0xFF, 0xFA, 0xA5]
    let m12 ← b.addMCP3xxx .mcp3208 (device := 1)
    m12.setRaw 0 0xABC
    checkEq "MCP3208 讀值 0xABC 的回應" (← m12.device.transfer {} (MCPChip.mcp3208.request 0)).toList
      [0xFF, 0xEA, 0xBC]
    -- 起始位元往後移一個位元組也照樣運作（有些程式庫用這種排法）
    m.setRaw 2 0x155
    let rx ← d.transfer {} (bytes [0x00, 0x01, 0xA0, 0x00])
    checkEq "起始位元在第二個位元組" (MCPChip.mcp3008.decode (rx.extract 1 4)) 0x155
    checkEq "沒有起始位元：全部是高阻抗" (← d.transfer {} (bytes [0, 0])).toList [0xFF, 0xFF]
    let mut ok := true
    for chip in [MCPChip.mcp3004, .mcp3008, .mcp3204, .mcp3208] do
      let mm ← b.addMCP3xxx chip (bus := 1)
      for ch in [0:chip.channels] do
        for raw in [0, 1, 2, 511, 512, 1000, 1023, chip.maxRaw / 3, chip.maxRaw] do
          mm.setRaw ch raw
          let got := chip.decode (← mm.device.transfer {} (chip.request ch))
          if got != raw then ok := false
    check "四種晶片、每個通道、多個讀值都能往返" ok
    checkEq "轉換次數" (← m.conversions.get) 4

  section_ "MCP3008 驅動（模擬板）" do
    let b ← MockBoard.new
    let m ← b.addMCP3008
    let adc ← MCP3008.new (channel := 0) (factory := some b.factory)
    m.setValue 0 0.5
    checkEq "原始值" (← adc.rawValue) 512
    checkNear "value" (← adc.value) (512 / 1023) 1e-9
    checkNear "voltage" (← adc.voltage) (512 / 1023 * 3.3) 1e-9
    m.setVoltage 0 3.3
    checkEq "滿刻度" (← adc.rawValue) 1023
    m.setVoltage 0 5.0
    checkEq "超過參考電壓仍是 1023" (← adc.rawValue) 1023
    m.setVoltage 0 (-0.2)
    checkEq "負電壓是 0" (← adc.rawValue) 0
    let (_, _, tx, _) := (← b.spiLog.get).back!
    checkEq "送出的指令" tx.toList [0x01, 0x80, 0x00]
    adc.close
    checkThrows "關閉後讀取" adc.rawValue "已經關閉"
    -- 不同通道、差動
    m.setVoltage 0 2.0
    m.setVoltage 1 0.5
    let c1 ← MCP3008.new (channel := 1) (factory := some b.factory)
    checkEq "CH1" (← c1.rawValue) (0.5 / 3.3 * 1024).floor.toUInt64.toNat
    let d0 ← MCP3008.new (channel := 0) (differential := true) (factory := some b.factory)
    checkEq "差動 CH0−CH1" (← d0.rawValue) (1.5 / 3.3 * 1024).floor.toUInt64.toNat
    let d1 ← MCP3008.new (channel := 1) (differential := true) (factory := some b.factory)
    checkEq "差動 CH1−CH0 為負，讀到 0" (← d1.rawValue) 0
    -- 5V 參考電壓
    let m5 ← b.addMCP3008 (device := 1) (vref := 5.0)
    m5.setVoltage 3 2.5
    let a5 ← MCP3008.new (channel := 3) (device := 1) (vref := 5.0) (factory := some b.factory)
    checkNear "vref 5V 的電壓" (← a5.voltage) 2.5 0.005
    -- MCP3208
    let m12 ← b.addMCP3xxx .mcp3208 (bus := 1)
    m12.setRaw 6 3000
    let a12 ← MCP3208.new (channel := 6) (bus := 1) (factory := some b.factory)
    checkEq "MCP3208 讀值" (← a12.rawValue) 3000
    -- 錯誤
    checkThrows "MCP3008 沒有通道 8" (MCP3008.new (channel := 8) (factory := some b.factory)) "0–7"
    checkThrows "MCP3004 沒有通道 4" (MCP3004.new (channel := 4) (factory := some b.factory)) "0–3"
    checkThrows "vref 必須大於 0" (MCP3008.new (vref := 0) (factory := some b.factory)) "vref"
    -- 沒接 ADC：MISO 沒人驅動，讀到 0
    let none' ← MCP3008.new (bus := 2) (factory := some b.factory)
    checkEq "沒接晶片讀到 0" (← none'.rawValue) 0

  section_ "AnalogInputDevice 與 Potentiometer" do
    let b ← MockBoard.new
    let m ← b.addMCP3008
    let pot ← Potentiometer.new (channel := 2) (factory := some b.factory)
    checkEq "名稱" pot.name "MCP3008 CH2"
    m.setValue 2 0.25
    checkNear "可變電阻 value" (← pot.value) (256 / 1023) 1e-9
    checkNear "平均" (← pot.readAverage 4) (256 / 1023) 1e-9
    check "低於門檻" !(← pot.isActive)
    check "等不到超過門檻（逾時）" !(← pot.waitFor (above := true) (timeout := some 0.05))
    let t ← IO.asTask (prio := .dedicated) do
      sleep 0.05
      m.setValue 2 0.9
    check "等到超過門檻" (← pot.waitFor (above := true) (timeout := some 2))
    discard <| IO.wait t
    check "超過門檻" (← pot.isActive)
    let adc ← MCP3208.new (channel := 0) (factory := some b.factory)
    let a := adc.toAnalog (threshold := 0.1)
    checkEq "12 位元的 maxRaw" a.maxRaw 4095
    pot.close

  section_ "SPIDevice" do
    let b ← MockBoard.new
    b.addSPI 0 1 loopback
    let d ← SPIDevice.new (device := 1) (mode := 3) (speedHz := 500_000) (factory := some b.factory)
    checkEq "全雙工回送" (← d.transferList [1, 2, 3]) [1, 2, 3]
    checkEq "read 送 0" (← d.read 2 (fill := 0xA5)).toList [0xA5, 0xA5]
    d.write [9]
    checkEq "設定" (d.config.mode, d.config.speedHz, d.bus, d.device) (3, 500_000, 0, 1)
    checkEq "紀錄" (← b.spiLog.get).size 3
    checkEq "空傳輸" (← d.transferList []) []
    d.close
    checkThrows "SPI 模式只有 0–3" (SPIDevice.new (mode := 4) (factory := some b.factory)) "0–3"
    checkThrows "每字位元數" (SPIDevice.new (bitsPerWord := 0) (factory := some b.factory)) "1–32"
    checkThrows "時脈" (SPIDevice.new (speedHz := 0) (factory := some b.factory)) "時脈"
    checkThrows "不存在的晶片選擇" (SPIDevice.new (device := 5) (factory := some b.factory)) "不存在"
    -- 裝置回傳長度不對時補齊
    b.addSPI 0 0 { transfer := fun _ _ => pure (bytes [7]) }
    let s ← SPIDevice.new (factory := some b.factory)
    checkEq "長度補齊" (← s.transferList [0, 0, 0]) [7, 0, 0]
    checkEq "hexBytes" (hexBytes (bytes [0x01, 0x80, 0x0A])) "01 80 0a"

  section_ "Linux 後端：SPI 錯誤訊息" do
    let f := Linux.factoryFor "/dev/gpiochip-none"
    checkThrows "不存在的 spidev 提示啟用 SPI" (f.spi 0 9 {}) "raspi-config"
    checkThrows "SPI1 提示 dtoverlay" (f.spi 1 0 {}) "dtoverlay=spi1-1cs"
    checkThrows "Linux 後端也檢查設定" (f.spi 0 0 { mode := 7 }) "0–3"
    let h ← FFI.devOpen "/dev/null"
    checkThrows "對 /dev/null 設定 SPI" (FFI.spiConfigure h 0 8 1000000) "SPI_IOC_WR_MODE"
    checkThrows "對 /dev/null 做 SPI 傳輸" (FFI.spiTransfer h (bytes [1, 2]) 1000000 8) "SPI 傳輸"
    checkEq "空傳輸不呼叫核心" (← FFI.spiTransfer h .empty 1000000 8).size 0
    checkThrows "太長" (FFI.spiTransfer h (ByteArray.mk (Array.replicate 5000 0)) 1000000 8) "4096"
    h.close
    checkThrows "關閉後使用" (FFI.spiTransfer h (bytes [0]) 1000000 8) "closed"

end LeanPi.Test.SPI
