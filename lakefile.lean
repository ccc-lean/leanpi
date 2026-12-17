import Lake
open System Lake DSL

package leanpi where
  version := v!"0.8.0"
  description := "像 Python gpiozero 一樣用 Lean 4 控制樹莓派"
  testDriver := "tests"

@[default_target]
lean_lib LeanPi

target leanpi.o pkg : FilePath := do
  let oFile := pkg.buildDir / "c" / "leanpi.o"
  let srcJob ← inputTextFile <| pkg.dir / "c" / "leanpi.c"
  let weakArgs := #["-I", (← getLeanIncludeDir).toString]
  buildO oFile srcJob weakArgs #["-fPIC", "-O2", "-Wall"] "cc" getLeanTrace

extern_lib libleanpi pkg := do
  let o ← leanpi.o.fetch
  buildStaticLib (pkg.staticLibDir / nameToStaticLib "leanpi") #[o]

lean_lib Tests where
  globs := #[.submodules `tests]

lean_exe tests where
  root := `tests.Main

lean_exe blink where
  root := `examples.Blink

lean_exe button where
  root := `examples.Button

lean_exe callbacks where
  root := `examples.Callbacks

lean_exe pulse where
  root := `examples.Pulse

lean_exe servo where
  root := `examples.Servo

lean_exe melody where
  root := `examples.Melody

lean_exe weather where
  root := `examples.Weather

lean_exe dimmer where
  root := `examples.Dimmer

lean_exe rgb where
  root := `examples.Rgb

lean_exe traffic where
  root := `examples.Traffic

lean_exe distance where
  root := `examples.Distance

lean_exe leanpi where
  root := `cli.Main

lean_exe hwtest where
  root := `cli.HwTest
