import LeanPi.Util

/-!
# 板子資訊與腳位圖

- `BoardInfo.detect`：從 `/proc/device-tree/model` 讀型號、從 `/proc/cpuinfo` 的 `Revision` 解出型號代碼、SoC、記憶體、製造商。
- `Pinout`：40 針排針的實體腳號與 BCM 編號對照，`pinoutText` 畫出腳位圖。

所有讀檔都可以給 `root`（預設 `/`），測試時用假的目錄。
-/
namespace LeanPi

/-- 從 `/proc/cpuinfo` 的 Revision 解出來的資訊。 -/
structure Revision where
  code : Nat
  /-- 型號，例如 `"5B"`、`"4B"`、`"Zero 2 W"`。 -/
  model : String
  soc : String
  memoryMB : Nat
  manufacturer : String
  /-- 板子版次（1.0、1.1 ……的小數部分）。 -/
  pcbRevision : Nat
  /-- 排針腳數（40；最早的 A、B 是 26）。 -/
  headerPins : Nat
  deriving Repr, Inhabited, BEq

namespace Revision

private def newTypes : List (Nat × String) :=
  [(0x00, "A"), (0x01, "B"), (0x02, "A+"), (0x03, "B+"), (0x04, "2B"), (0x06, "CM1"), (0x08, "3B"),
   (0x09, "Zero"), (0x0a, "CM3"), (0x0c, "Zero W"), (0x0d, "3B+"), (0x0e, "3A+"), (0x10, "CM3+"),
   (0x11, "4B"), (0x12, "Zero 2 W"), (0x13, "400"), (0x14, "CM4"), (0x15, "CM4S"), (0x17, "5"),
   (0x18, "CM5"), (0x19, "500"), (0x1a, "CM5 Lite")]

private def socs : List (Nat × String) :=
  [(0, "BCM2835"), (1, "BCM2836"), (2, "BCM2837"), (3, "BCM2711"), (4, "BCM2712")]

private def makers : List (Nat × String) :=
  [(0, "Sony UK"), (1, "Egoman"), (2, "Embest"), (3, "Sony Japan"), (4, "Embest"), (5, "Stadium")]

/-- 舊式代碼（2014 年以前）：(代碼, 型號, 記憶體 MB, 排針腳數)。 -/
private def oldCodes : List (Nat × String × Nat × Nat) :=
  [(0x2, "B", 256, 26), (0x3, "B", 256, 26), (0x4, "B", 256, 26), (0x5, "B", 256, 26), (0x6, "B", 256, 26),
   (0x7, "A", 256, 26), (0x8, "A", 256, 26), (0x9, "A", 256, 26), (0xd, "B", 512, 26), (0xe, "B", 512, 26),
   (0xf, "B", 512, 26), (0x10, "B+", 512, 40), (0x11, "CM1", 512, 0), (0x12, "A+", 256, 40),
   (0x13, "B+", 512, 40), (0x14, "CM1", 512, 0), (0x15, "A+", 256, 40)]

/-- 解 Revision 代碼（十六進位字串，例如 `"d04170"`）。認不得時回傳 `none`。 -/
def decode (hex : String) : Option Revision := do
  let code ← parseHex hex
  let c := code % 0x1000000   -- 最高位元組是保固（超頻）旗標
  if c >>> 23 &&& 1 == 1 then
    let type := (c >>> 4) &&& 0xff
    let model ← newTypes.lookup type
    let compute := model.startsWith "CM"
    return { code, model
             soc := (socs.lookup ((c >>> 12) &&& 0xf)).getD "?"
             memoryMB := 256 * 2 ^ ((c >>> 20) &&& 0x7)
             manufacturer := (makers.lookup ((c >>> 16) &&& 0xf)).getD "?"
             pcbRevision := c &&& 0xf
             headerPins := if compute then 0 else 40 }
  else
    let (model, mem, pins) ← oldCodes.lookup (c &&& 0xffff)
    return { code, model, soc := "BCM2835", memoryMB := mem, manufacturer := "?", pcbRevision := 0,
             headerPins := pins }
where
  parseHex (s : String) : Option Nat :=
    let s := s.trimAscii.toString
    let s := if s.startsWith "0x" then (s.drop 2).toString else s
    if s.isEmpty then none
    else s.toList.foldlM (init := 0) fun acc ch =>
      let d := if '0' ≤ ch && ch ≤ '9' then some (ch.toNat - '0'.toNat)
        else if 'a' ≤ ch && ch ≤ 'f' then some (ch.toNat - 'a'.toNat + 10)
        else if 'A' ≤ ch && ch ≤ 'F' then some (ch.toNat - 'A'.toNat + 10)
        else none
      d.map (acc * 16 + ·)

def memoryText (r : Revision) : String :=
  if r.memoryMB ≥ 1024 then s!"{r.memoryMB / 1024}GB" else s!"{r.memoryMB}MB"

end Revision

/-- 這台機器的資訊。 -/
structure BoardInfo where
  /-- device-tree 的型號字串，例如 `"Raspberry Pi 5 Model B Rev 1.0"`；不是樹莓派時可能是別的或空的。 -/
  model : String
  revision : Option Revision
  deriving Repr, Inhabited

namespace BoardInfo

private def readFileOpt (p : System.FilePath) : IO (Option String) := do
  if ← p.pathExists then
    try return some (← IO.FS.readFile p) catch _ => return none
  else return none

/-- 讀型號與 Revision；`root` 預設是 `/`。 -/
def detect (root : System.FilePath := "/") : IO BoardInfo := do
  let clean (s : String) : String := (s.replace "\x00" "").trimAscii.toString
  let mut model := ""
  for p in ["proc/device-tree/model", "sys/firmware/devicetree/base/model"] do
    if model.isEmpty then
      if let some s ← readFileOpt (root / p) then model := clean s
  let cpuinfo := (← readFileOpt (root / "proc/cpuinfo")).getD ""
  let field (name : String) : Option String :=
    cpuinfo.splitOn "\n" |>.findSome? fun line =>
      match line.splitOn ":" with
      | k :: v :: _ => if k.trimAscii.toString == name then some v.trimAscii.toString else none
      | _ => none
  if model.isEmpty then model := (field "Model").getD ""
  let revision := (field "Revision").bind Revision.decode
  return { model, revision }

def isRaspberryPi (b : BoardInfo) : Bool :=
  b.model.startsWith "Raspberry Pi" || b.revision.isSome

/-- Pi 5 系列（RP1 南橋：GPIO 在 `pinctrl-rp1`、硬體 PWM 有 4 個通道）。 -/
def isPi5 (b : BoardInfo) : Bool :=
  b.model.startsWith "Raspberry Pi 5" || b.model.startsWith "Raspberry Pi Compute Module 5" ||
  b.model.startsWith "Raspberry Pi 500" || (b.revision.map (·.soc == "BCM2712")).getD false

def headerPins (b : BoardInfo) : Nat :=
  (b.revision.map (·.headerPins)).getD 40

end BoardInfo

/-! ## 腳位圖 -/

/-- 排針上一隻腳的用途。 -/
inductive PinKind where
  | power3v3 | power5v | ground
  | gpio (bcm : Nat) (alt : String)
  deriving Repr, BEq, Inhabited

namespace Pinout

/-- 40 針排針：實體腳號 1–40（奇數在左、偶數在右）。 -/
def header : Array PinKind := #[
  .power3v3, .power5v, .gpio 2 "SDA", .power5v, .gpio 3 "SCL", .ground,
  .gpio 4 "GPCLK0", .gpio 14 "TXD", .ground, .gpio 15 "RXD", .gpio 17 "", .gpio 18 "PWM0",
  .gpio 27 "", .ground, .gpio 22 "", .gpio 23 "", .power3v3, .gpio 24 "",
  .gpio 10 "MOSI", .ground, .gpio 9 "MISO", .gpio 25 "", .gpio 11 "SCLK", .gpio 8 "CE0",
  .ground, .gpio 7 "CE1", .gpio 0 "ID_SD", .gpio 1 "ID_SC", .gpio 5 "", .ground,
  .gpio 6 "", .gpio 12 "PWM0", .gpio 13 "PWM1", .ground, .gpio 19 "PWM1", .gpio 16 "",
  .gpio 26 "", .gpio 20 "", .ground, .gpio 21 ""]

def kindOf (physical : Nat) : Option PinKind :=
  if 1 ≤ physical && physical ≤ header.size then some header[physical - 1]! else none

/-- 實體腳號換 BCM 編號。 -/
def physicalToBCM (physical : Nat) : Option Nat :=
  match kindOf physical with
  | some (.gpio n _) => some n
  | _ => none

/-- BCM 編號換實體腳號。 -/
def bcmToPhysical (bcm : Nat) : Option Nat :=
  (List.range header.size).find? (fun i => match header[i]! with
    | .gpio n _ => n == bcm
    | _ => false) |>.map (· + 1)

def label : PinKind → String
  | .power3v3 => "3V3"
  | .power5v => "5V"
  | .ground => "GND"
  | .gpio n alt => if alt.isEmpty then s!"GPIO{n}" else s!"GPIO{n} ({alt})"

private def padLeft (s : String) (n : Nat) : String := String.ofList (List.replicate (n - s.length) ' ') ++ s
private def padRight (s : String) (n : Nat) : String := s ++ String.ofList (List.replicate (n - s.length) ' ')

/-- 排針的文字圖：左邊奇數腳、右邊偶數腳，USB 埠在下方。`pins` 是 40 或 26。 -/
def text (pins : Nat := 40) : String := Id.run do
  let n := min pins header.size
  let mut lines := #[]
  for row in [0:n / 2] do
    let l := header[2 * row]!
    let r := header[2 * row + 1]!
    let pl := toString (2 * row + 1)
    let pr := toString (2 * row + 2)
    lines := lines.push s!"{padLeft (label l) 16} {padLeft pl 2} ○ ○ {padRight pr 2} {label r}"
  return "\n".intercalate lines.toList

end Pinout

/-- `pinout` 指令的全部輸出：型號與排針圖。 -/
def pinoutText (b : BoardInfo) : String :=
  let title := if b.model.isEmpty then "（不是樹莓派，或讀不到型號）" else b.model
  let pins := b.headerPins
  if pins == 0 then
    s!"{title}\n這是 Compute Module，沒有標準排針；腳位依底板而定。"
  else
    s!"{title}\n{pins} 針排針（BCM 編號；USB／網路埠朝下時，1 號腳在左上）\n\n{Pinout.text pins}"

end LeanPi
