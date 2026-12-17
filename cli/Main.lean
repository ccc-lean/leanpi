import LeanPi
import LeanPi.CLI

def main (args : List String) : IO UInt32 :=
  LeanPi.CLI.run {} args
