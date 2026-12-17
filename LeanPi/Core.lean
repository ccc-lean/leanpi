import LeanPi.Backend
import LeanPi.Backend.Linux
import LeanPi.Backend.Mock
import LeanPi.Util

/-!
# 預設後端、時間工具、背景工作

- `defaultFactory`：裝置沒指定 `factory` 時用的後端。
  環境變數 `LEANPI_BACKEND`：`linux`（預設）或 `mock`（模擬，沒有硬體時用）。
- `sleep`：以秒為單位睡眠（跟 Python 的 `time.sleep` 一樣）。
- `Background`：`blink`、`pulse`、回呼等背景工作的啟動與停止。
-/
namespace LeanPi

initialize defaultFactoryRef : IO.Ref (Option Factory) ← IO.mkRef none
initialize globalMockRef : IO.Ref (Option MockBoard) ← IO.mkRef none

/-- 全域的模擬板（`LEANPI_BACKEND=mock` 時預設後端用的就是它）。
預設會印出每次輸出變化；設 `LEANPI_MOCK_VERBOSE=0` 可關掉。 -/
def mockBoard : IO MockBoard := do
  if let some b ← globalMockRef.get then return b
  let verbose := (← IO.getEnv "LEANPI_MOCK_VERBOSE") != some "0"
  let b ← MockBoard.new (verbose := verbose)
  globalMockRef.set (some b)
  return b

/-- 改變預設後端（gpiozero 的 `Device.pin_factory = …`）。 -/
def setDefaultFactory (f : Factory) : IO Unit := defaultFactoryRef.set (some f)

/-- 取得預設後端；第一次呼叫時依 `LEANPI_BACKEND` 決定。 -/
def defaultFactory : IO Factory := do
  if let some f ← defaultFactoryRef.get then return f
  let f ← match (← IO.getEnv "LEANPI_BACKEND") with
    | some "mock" => return (← mockBoard).factory
    | none | some "" | some "linux" => Linux.factory
    | some other => throw <| IO.userError s!"leanpi: 不認得的 LEANPI_BACKEND={other}（可用 linux、mock）"
  defaultFactoryRef.set (some f)
  return f

/-- 裝置建構子的 `factory` 參數：沒給就用預設後端。 -/
def resolveFactory : Option Factory → IO Factory
  | some f => pure f
  | none => defaultFactory

end LeanPi
