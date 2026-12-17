import LeanPi
open LeanPi

/-- 紅綠燈：紅 → GPIO22、黃 → GPIO27、綠 → GPIO17，各經 330Ω 到 GND；按鈕接 GPIO26 與 GND。
綠燈時按下按鈕（行人要過馬路），燈號就換成黃、紅，再回到綠。跑三輪後結束。
沒有樹莓派時：`LEANPI_BACKEND=mock lake exe traffic`（模擬有人按按鈕，時間縮短）。 -/
def main : IO Unit := do
  let mock := (← IO.getEnv "LEANPI_BACKEND") == some "mock"
  let scale := if mock then 0.05 else 1.0
  let lights ← TrafficLights.new 22 27 17
  let button ← Button.new 26
  for i in [1:4] do
    lights.setLight "green"
    IO.println s!"第 {i} 輪：綠燈，等行人按鈕"
    if mock then
      let b ← mockBoard
      discard <| IO.asTask (prio := .dedicated) do sleep 0.1; b.press 26; sleep 0.05; b.release 26
    button.waitForPress
    sleep (2 * scale)
    IO.println "黃燈"
    lights.setLight "amber"
    sleep (2 * scale)
    IO.println "紅燈：行人通行"
    lights.setLight "red"
    sleep (5 * scale)
    lights.setValue (true, true, false)
    sleep (1 * scale)
  lights.close
  button.close
