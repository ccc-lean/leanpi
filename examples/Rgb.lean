import LeanPi
open LeanPi

/-- 三色 LED（共陰極）：R → GPIO16、G → GPIO20、B → GPIO21，各經 220Ω；共用腳接 GND。
共陽極的 LED（共用腳接 3.3V）把 `activeHigh := false` 加到 `RGBLED.new`。
沒有樹莓派時：`LEANPI_BACKEND=mock lake exe rgb` -/
def main : IO Unit := do
  let led ← RGBLED.new 16 20 21
  for name in ["red", "green", "blue", "yellow", "cyan", "magenta", "orange", "white"] do
    IO.println s!"顏色 {name}"
    led.setColorName name
    sleep 0.3
  IO.println "紅藍漸變兩次"
  led.pulse (fadeInTime := 0.5) (fadeOutTime := 0.5) (onColor := (1, 0, 0)) (offColor := (0, 0, 1))
    (n := some 2) (background := false)
  led.close
