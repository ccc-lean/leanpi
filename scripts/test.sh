#!/usr/bin/env bash
# 建置、跑單元測試、用模擬後端跑全部範例。
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.elan/bin:$PATH"

lake build
lake build tests
.lake/build/bin/tests

export LEANPI_BACKEND=mock LEANPI_MOCK_VERBOSE=0
sed -n 's/^lean_exe \([a-z_0-9]*\) where$/\1/p' lakefile.lean | while read -r ex; do
  case "$ex" in tests) continue ;; esac
  # 會無限執行或需要參數的範例在 lakefile 旁的 scripts/example-args 裡給參數
  args=$(sed -n "s/^$ex: //p" scripts/example-args 2>/dev/null || true)
  echo "▸ 範例 $ex $args"
  lake build "$ex" >/dev/null </dev/null
  # shellcheck disable=SC2086
  timeout 60 ".lake/build/bin/$ex" $args >/dev/null </dev/null
done
echo "全部通過"
