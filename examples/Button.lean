import LeanPi
open LeanPi

/-- 按鈕接 GPIO2 與 GND，LED 接 GPIO17：按住時 LED 亮。
沒有樹莓派時：`LEANPI_BACKEND=mock lake exe button`（模擬板上會自動按三下）。 -/
def main : IO Unit := do
  let led ← LED.new 17
  let btn ← Button.new 2
  if (← IO.getEnv "LEANPI_BACKEND") == some "mock" then
    -- 模擬一個人按了三下按鈕
    let board ← mockBoard
    discard <| IO.asTask (prio := .dedicated) do
      for _ in [0:3] do
        sleep 0.1; board.press 2
        sleep 0.1; board.release 2
  for i in [1:4] do
    btn.waitForPress
    led.on
    IO.println s!"第 {i} 次按下"
    btn.waitForRelease
    led.off
  btn.close
  led.close
