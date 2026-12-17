import LeanPi
import LeanPi.CLI
import tests.Harness
open LeanPi LeanPi.Test

namespace LeanPi.Test.CLI

/-- 執行一個指令，回傳 (結束碼, 標準輸出, 標準錯誤)。 -/
def runCLI (root : System.FilePath) (factory : Option Factory) (args : List String) :
    IO (UInt32 × String × String) := do
  let out ← IO.mkRef ""
  let err ← IO.mkRef ""
  let env : LeanPi.CLI.Env := { root, factory, holdForever := false,
                                out := fun s => out.modify (· ++ s ++ "\n"),
                                err := fun s => err.modify (· ++ s ++ "\n") }
  let code ← LeanPi.CLI.run env args
  return (code, ← out.get, ← err.get)

def contains (s sub : String) : Bool := (s.splitOn sub).length > 1

/-- 建一個假的根目錄：device-tree 型號、cpuinfo、/dev 與 /sys 的裝置。 -/
def fakeRoot (model revision : String) : IO System.FilePath := do
  let root ← IO.FS.createTempDir
  IO.FS.createDirAll (root / "proc/device-tree")
  IO.FS.writeFile (root / "proc/device-tree/model") (model ++ "\x00")
  IO.FS.writeFile (root / "proc/cpuinfo") s!"processor\t: 0\nBogoMIPS\t: 108.00\n\nRevision\t: {revision}\nSerial\t\t: 100000001\nModel\t\t: {model}\n"
  IO.FS.createDirAll (root / "dev")
  for f in ["i2c-1", "i2c-20", "spidev0.0", "spidev0.1", "gpiochip0"] do
    IO.FS.writeFile (root / "dev" / f) ""
  IO.FS.createDirAll (root / "sys/class/pwm/pwmchip0")
  IO.FS.writeFile (root / "sys/class/pwm/pwmchip0/npwm") "4\n"
  return root

def run : IO Unit := do
  section_ "Revision 代碼解碼" do
    let some r := Revision.decode "d04170" | check "Pi 5 代碼" false
    checkEq "Pi 5 8GB" (r.model, r.soc, r.memoryText, r.manufacturer, r.headerPins) ("5", "BCM2712", "8GB", "Sony UK", 40)
    let some r := Revision.decode "c03111" | check "Pi 4 代碼" false
    checkEq "Pi 4 4GB 版次 1.1" (r.model, r.soc, r.memoryText, r.pcbRevision) ("4B", "BCM2711", "4GB", 1)
    let some r := Revision.decode "a22082" | check "Pi 3 代碼" false
    checkEq "Pi 3B Embest" (r.model, r.memoryText, r.manufacturer) ("3B", "1GB", "Embest")
    let some r := Revision.decode "9000c1" | check "Zero W" false
    checkEq "Zero W 512MB" (r.model, r.memoryText) ("Zero W", "512MB")
    let some r := Revision.decode "902120" | check "Zero 2 W" false
    checkEq "Zero 2 W" (r.model, r.soc) ("Zero 2 W", "BCM2837")
    let some r := Revision.decode "1000002" | check "舊式代碼（含保固旗標）" false
    checkEq "最早的 B：26 針" (r.model, r.headerPins) ("B", 26)
    let some r := Revision.decode "0010" | check "舊式 B+" false
    checkEq "B+：40 針" (r.model, r.headerPins) ("B+", 40)
    let some r := Revision.decode "b03140" | check "CM4" false
    checkEq "CM4 沒有排針" (r.model, r.headerPins) ("CM4", 0)
    checkEq "認不得的代碼" (Revision.decode "zzz") none
    checkEq "認不得的型號" (Revision.decode "a0fff0") none

  section_ "板子偵測（假的根目錄）" do
    let root ← fakeRoot "Raspberry Pi 5 Model B Rev 1.0" "d04170"
    let b ← BoardInfo.detect root
    checkEq "device-tree 型號（去掉結尾的 NUL）" b.model "Raspberry Pi 5 Model B Rev 1.0"
    check "是 Pi 5" b.isPi5
    check "是樹莓派" b.isRaspberryPi
    let r4 ← fakeRoot "Raspberry Pi 4 Model B Rev 1.4" "d03114"
    let b4 ← BoardInfo.detect r4
    check "Pi 4 不是 Pi 5" !b4.isPi5
    -- 沒有 device-tree 時改讀 cpuinfo 的 Model
    IO.FS.removeFile (r4 / "proc/device-tree/model")
    checkEq "改讀 cpuinfo" (← BoardInfo.detect r4).model "Raspberry Pi 4 Model B Rev 1.4"
    let empty ← IO.FS.createTempDir
    let be ← BoardInfo.detect empty
    checkEq "什麼都沒有" (be.model, be.revision.isNone, be.isRaspberryPi) ("", true, false)

  section_ "腳位圖" do
    checkEq "實體 11 = GPIO17" (Pinout.physicalToBCM 11) (some 17)
    checkEq "實體 40 = GPIO21" (Pinout.physicalToBCM 40) (some 21)
    checkEq "實體 6 是 GND" (Pinout.physicalToBCM 6) none
    checkEq "GPIO18 = 實體 12" (Pinout.bcmToPhysical 18) (some 12)
    checkEq "GPIO28 不在排針上" (Pinout.bcmToPhysical 28) none
    let mut ok := true
    for g in [0:28] do
      if (Pinout.bcmToPhysical g).bind Pinout.physicalToBCM != some g then ok := false
    check "GPIO0–27 都在排針上且往返一致" ok
    checkEq "排針 40 隻腳" Pinout.header.size 40
    checkEq "GND 有 8 隻" (Pinout.header.toList.filter (· == .ground)).length 8
    let t := Pinout.text
    checkEq "40 針 20 行" (t.splitOn "\n").length 20
    check "第一行" (contains t "3V3  1 ○ ○ 2  5V")
    checkEq "26 針 13 行" ((Pinout.text 26).splitOn "\n").length 13
    let root ← fakeRoot "Raspberry Pi 5 Model B Rev 1.0" "d04170"
    let (code, out, _) ← runCLI root none ["pinout"]
    checkEq "pinout 結束碼" code 0
    check "pinout 有型號" (contains out "Raspberry Pi 5 Model B")
    check "pinout 有 GPIO17" (contains out "GPIO17 11 ○ ○ 12 GPIO18 (PWM0)")

  section_ "leanpi info" do
    let root ← fakeRoot "Raspberry Pi 5 Model B Rev 1.0" "d04170"
    let b ← MockBoard.new
    let (code, out, _) ← runCLI root (some b.factory) ["info"]
    checkEq "結束碼" code 0
    check "型號" (contains out "型號：Raspberry Pi 5 Model B Rev 1.0")
    check "代碼" (contains out "d04170（5，BCM2712，8GB，Sony UK，版次 1.0）")
    check "I2C 依名稱排序" (contains out "I2C：/dev/i2c-1 /dev/i2c-20")
    check "SPI" (contains out "SPI：/dev/spidev0.0 /dev/spidev0.1")
    check "PWM" (contains out "PWM：pwmchip0（4 通道）")
    check "假的 gpiochip 讀不到" (contains out "gpiochip0  （讀不到")
    check "後端" (contains out "後端：mock")
    let empty ← IO.FS.createTempDir
    let (_, out, _) ← runCLI empty (some b.factory) ["info"]
    check "沒有裝置" (contains out "I2C：（沒有）" && contains out "GPIO chip：\n  （沒有）")

  section_ "get／set／pwm／watch（模擬板）" do
    let root ← IO.FS.createTempDir
    let b ← MockBoard.new
    let f := some b.factory
    let (code, out, _) ← runCLI root f ["get", "17", "--pull", "up"]
    checkEq "get 上拉" (code, out) (0, "1\n")
    let (_, out, _) ← runCLI root f ["get", "GPIO17", "--pull=down"]
    checkEq "get 下拉（--pull=down 寫法）" out "0\n"
    b.drive 17 (some true)
    let (_, out, _) ← runCLI root f ["get", "BOARD11"]
    checkEq "get 實體腳 11" out "1\n"
    b.drive 17 none
    check "get 完放掉腳" !(← b.isClaimed 17)
    let (code, out, _) ← runCLI root f ["set", "22", "on", "0.05"]
    checkEq "set" (code, out) (0, "GPIO22 = 1\n")
    checkEq "set 有寫 1" ((← b.history 22).map (·.2)).toList [true]
    check "set 完放掉腳" !(← b.isClaimed 22)
    let (code, out, _) ← runCLI root f ["pwm", "18", "25%", "--freq", "50", "0"]
    checkEq "pwm" (code, out) (0, "GPIO18 PWM 50 Hz，工作週期 25%（硬體 PWM）\n")
    checkEq "pwm 設定" ((← b.pwmHistory 18).map (·.2)).toList [(50, 0.25)]
    let (_, out, _) ← runCLI root f ["pwm", "18", "0.5"]
    check "pwm 預設 100 Hz" (contains out "100 Hz，工作週期 50%")
    -- watch：背景按兩下
    let t ← IO.asTask (prio := .dedicated) do
      sleep 0.05; b.drive 5 (some true); sleep 0.02; b.drive 5 (some false)
    let (code, out, _) ← runCLI root f ["watch", "5", "--count", "2", "--timeout", "2"]
    discard <| IO.wait t
    checkEq "watch 結束碼" code 0
    check "watch 上升" (contains out "+0 s  GPIO5 上升 ↑")
    check "watch 下降" (contains out "GPIO5 下降 ↓")
    check "watch 數到 2 個就停" (contains out "共 2 個事件")
    let (_, out, _) ← runCLI root f ["watch", "5", "--timeout", "0.05"]
    check "watch 逾時" (contains out "共 0 個事件")

  section_ "i2cdetect" do
    let b ← MockBoard.new
    let _ ← b.addBME280
    b.addI2C 1 0x3C (← MockRegisters.new).device
    let root ← IO.FS.createTempDir
    let (code, out, _) ← runCLI root (some b.factory) ["i2cdetect"]
    checkEq "結束碼" code 0
    check "表頭" (contains out "     0  1  2  3  4  5  6  7  8  9  a  b  c  d  e  f\n")
    check "0x3c" (contains out "30: -- -- -- -- -- -- -- -- -- -- -- -- 3c -- -- --")
    check "0x76" (contains out "70: -- -- -- -- -- -- 76 --\n")
    check "第一行留空" (contains out "00:                         -- -- -- -- -- -- -- --")
    check "總結" (contains out "找到 2 個裝置：0x3c, 0x76")
    let (_, out, _) ← runCLI root (some b.factory) ["i2cdetect", "3"]
    check "空的匯流排" (contains out "I2C 匯流排 3：找到 0 個裝置")

  section_ "參數解析與錯誤" do
    checkEq "parseArgs" (LeanPi.CLI.parseArgs ["get", "--pull", "up", "17", "--x=1"])
      (["get", "17"], [("pull", "up"), ("x", "1")])
    checkEq "parsePin GPIO" (LeanPi.CLI.parsePin "gpio4" |>.toOption) (some 4)
    checkEq "parsePin BOARD" (LeanPi.CLI.parsePin "board40" |>.toOption) (some 21)
    checkEq "parseDuty 百分比" (LeanPi.CLI.parseDuty "12.5%" |>.toOption) (some 0.125)
    checkEq "parseFloat?" ((parseFloat? "-1.25"), (parseFloat? ".5"), (parseFloat? "3."), (parseFloat? "1.2.3"), (parseFloat? "x"))
      (some (-1.25), some 0.5, some 3, none, none)
    let root ← IO.FS.createTempDir
    let b ← MockBoard.new
    let f := some b.factory
    let bad (name : String) (args : List String) (needle : String) (want : UInt32 := 1) : IO Unit := do
      let (code, _, err) ← runCLI root f args
      check name (code == want && contains err needle) s!"code={code} err={err}"
    bad "不認得的指令" ["fly"] "不認得的指令 fly" 2
    bad "電源腳" ["get", "BOARD2"] "實體腳 2 不是 GPIO（5V）"
    bad "看不懂的腳位" ["get", "abc"] "看不懂的腳位"
    bad "--pull 值" ["get", "17", "--pull", "sideways"] "--pull 只能是"
    bad "set 的值" ["set", "17", "2"] "值只能是 0 或 1"
    bad "set 少參數" ["set", "17"] "用法：leanpi set"
    bad "負的秒數" ["set", "17", "1", "-1"] "負的"
    bad "工作週期超出" ["pwm", "18", "150%"] "0–1"
    bad "頻率" ["pwm", "18", "0.5", "--freq", "0"] "大於 0"
    bad "--count" ["watch", "5", "--count", "x"] "整數"
    bad "腳位被占用" ["get", "30"] "不存在"
    -- 錯誤訊息只有一個 leanpi 前綴
    let (_, _, err) ← runCLI root f ["get", "30"]
    check "模擬後端錯誤不重複前綴" (err.startsWith "leanpi(mock): " && !contains err "leanpi: leanpi") err
    let (_, _, err) ← runCLI root f ["set", "17"]
    check "指令用法錯誤補上前綴" (err.startsWith "leanpi: 用法：") err
    checkEq "errorText 已有前綴" (errorText (IO.userError "leanpi: x")) "leanpi: x"
    checkEq "errorText 補前綴" (errorText (IO.userError "x")) "leanpi: x"
    let (code, out, _) ← runCLI root f []
    check "沒參數印說明" (code == 0 && contains out "用法：")
    let (_, out, _) ← runCLI root f ["version"]
    checkEq "version" out s!"leanpi {version}\n"

end LeanPi.Test.CLI
