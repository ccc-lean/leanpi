#!/usr/bin/env bash
# 建立一個用 leanpi 的新專案。
#
#   scripts/new-project.sh 名稱 [目錄]           依賴這份 leanpi（本機路徑）
#   scripts/new-project.sh 名稱 [目錄] --git URL  依賴 git 上的 leanpi（例如 https://github.com/ccc-lean/leanpi）
#
# 建好之後：cd 名稱 && lake exe 名稱
# 沒有樹莓派時：LEANPI_BACKEND=mock lake exe 名稱
set -euo pipefail

usage() { sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; }

NAME=""
DIR=""
GIT=""
REV="main"
while [ $# -gt 0 ]; do
  case "$1" in
    --git) shift; GIT="${1:?--git 要給網址}" ;;
    --rev) shift; REV="${1:?--rev 要給分支或 tag}" ;;
    -h|--help) usage; exit 0 ;;
    -*) echo "不認得的選項：$1" >&2; exit 2 ;;
    *) if [ -z "$NAME" ]; then NAME="$1"; elif [ -z "$DIR" ]; then DIR="$1"; else echo "多餘的參數：$1" >&2; exit 2; fi ;;
  esac
  shift
done

if [ -z "$NAME" ]; then usage; exit 2; fi
if ! printf '%s' "$NAME" | grep -Eq '^[a-z][a-z0-9_]*$'; then
  echo "專案名稱只能用小寫英文字母、數字、底線，而且要用字母開頭（收到 $NAME）" >&2
  exit 2
fi
DIR="${DIR:-$NAME}"
if [ -e "$DIR" ]; then echo "$DIR 已經存在" >&2; exit 1; fi

LEANPI="$(cd "$(dirname "$0")/.." && pwd)"
if [ -n "$GIT" ]; then
  REQUIRE="require leanpi from git \"$GIT\" @ \"$REV\""
else
  REQUIRE="require leanpi from \"$LEANPI\""
fi

mkdir -p "$DIR"
cp "$LEANPI/lean-toolchain" "$DIR/lean-toolchain"
cat > "$DIR/lakefile.lean" <<LAKE
import Lake
open Lake DSL

package $NAME

$REQUIRE

@[default_target]
lean_exe $NAME where
  root := \`Main
LAKE

cat > "$DIR/Main.lean" <<'LEAN'
import LeanPi
open LeanPi

/-- LED 接 GPIO17（經 330Ω 到 GND），按鈕接 GPIO2 與 GND。
按一下按鈕切換 LED；按住兩秒結束。 -/
def main : IO Unit := do
  let led ← LED.new 17
  let button ← Button.new 2 (holdTime := 2)
  let done ← IO.mkRef false
  button.whenPressed led.toggle
  button.whenHeld (done.set true)
  IO.println "按按鈕切換 LED，按住兩秒結束"
  if (← IO.getEnv "LEANPI_BACKEND") == some "mock" then
    -- 沒有樹莓派：模擬按兩下，再按住
    let b ← mockBoard
    for _ in [0:2] do
      b.press 2; sleep 0.1; b.release 2; sleep 0.1
    b.press 2
  while !(← done.get) do sleep 0.05
  IO.println s!"LED 最後是{if ← led.isLit then "亮" else "暗"}的"
  button.close
  led.close
LEAN

printf '/.lake\n' > "$DIR/.gitignore"
cat > "$DIR/README.md" <<MD
# $NAME

用 [leanpi](https://github.com/ccc-lean/leanpi) 控制樹莓派的 Lean 4 專案。

\`\`\`bash
lake exe $NAME                       # 在樹莓派上
LEANPI_BACKEND=mock lake exe $NAME   # 沒有樹莓派時用模擬後端
\`\`\`
MD

echo "建立了 $DIR："
echo "  cd $DIR && lake exe $NAME"
