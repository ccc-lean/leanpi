import tests.Harness
import tests.Gpio
import tests.Events

def main : IO UInt32 := do
  LeanPi.Test.Gpio.run
  LeanPi.Test.Events.run
  LeanPi.Test.summary
