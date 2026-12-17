import LeanPi
open LeanPi

/-- 無源蜂鳴器接 GPIO13 與 GND，演奏一小段旋律。
沒有樹莓派時：`LEANPI_BACKEND=mock lake exe melody` -/
def main : IO Unit := do
  let bz ← TonalBuzzer.new 13
  bz.playMelody [("C4", 0.2), ("D4", 0.2), ("E4", 0.2), ("C4", 0.2), ("", 0.1),
                 ("E4", 0.2), ("F4", 0.2), ("G4", 0.4)]
  bz.close
