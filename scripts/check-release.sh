#!/usr/bin/env bash
# Release check, run by release.yml on every version tag and by scripts/release.sh before it pushes: the tag and
# RDAP.psd1 agree, the release notes list something, the version went up, and (in CI) the tag is on main.
#   scripts/check-release.sh <version> [--local]
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
v=${1:?usage: check-release.sh <version> [--local]}
local=${2:-}
fail=0
check() {
  if [ "$2" = "$3" ]; then echo "ok   $1"; else
    printf 'FAIL %s\n     expected: %s\n     got:      %s\n' "$1" "$2" "$3"
    fail=$((fail + 1))
  fi
}
yes() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }

check 'the version is X.Y.Z' yes "$(yes grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$' <<< "$v")"
check 'RDAP.psd1 has the version' "$v" "$(sed -nE "s/^ *ModuleVersion = '(.*)'/\1/p" RDAP.psd1)"
check 'its release notes list what changed' yes "$(yes grep -qE "^(\s*ReleaseNotes = ')?- ." RDAP.psd1)"

# the newest other version tag must be lower
prev=$(git tag -l 'v[0-9]*.[0-9]*.[0-9]*' | sed 's/^v//' | grep -vxF "$v" | sort -V | tail -n1)
if [ -n "$prev" ]; then
  check "the version went up from $prev" "$v" "$(printf '%s\n%s\n' "$prev" "$v" | sort -V | tail -n1)"
fi

if [ "$local" != --local ]; then
  git fetch -q origin main 2>/dev/null
  check 'the tag is on main' yes "$(yes git merge-base --is-ancestor "v$v^{commit}" origin/main)"
fi

if [ "$fail" = 0 ]; then echo "all passed"; else echo "$fail failed"; fi
exit $((fail > 0))
