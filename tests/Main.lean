import tests.Harness
import tests.Gpio

def main : IO UInt32 := do
  LeanPi.Test.Gpio.run
  LeanPi.Test.summary
