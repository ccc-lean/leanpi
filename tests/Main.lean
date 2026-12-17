import tests.Harness
import tests.Gpio
import tests.Events
import tests.PWM
import tests.I2C
import tests.SPI
import tests.Composite
import tests.CLI

def main : IO UInt32 := do
  LeanPi.Test.Gpio.run
  LeanPi.Test.Events.run
  LeanPi.Test.PWM.run
  LeanPi.Test.I2C.run
  LeanPi.Test.SPI.run
  LeanPi.Test.Composite.run
  LeanPi.Test.CLI.run
  LeanPi.Test.summary
