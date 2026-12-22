#!/usr/bin/env bash
# Job summary of the tests: counts the "ok   " and "FAIL " lines every test script prints, lists the failures with
# the lines that explain them, and folds the whole log. Written to $GITHUB_STEP_SUMMARY in CI, to stdout otherwise.
#   scripts/test-summary.sh "<title>" <log file>...
set -uo pipefail
title=$1; shift
out=${GITHUB_STEP_SUMMARY:-/dev/stdout}
logs=()
for f in "$@"; do [ -s "$f" ] && logs+=("$f"); done
{
  if [ ${#logs[@]} -eq 0 ]; then
    printf '### %s\n\nNo test output (the job stopped before the tests).\n\n' "$title"
    exit 0
  fi
  ok=$(cat "${logs[@]}" | grep -c '^ok   ')
  fail=$(cat "${logs[@]}" | grep -c '^FAIL ')
  if [ "$fail" -eq 0 ]; then mark='✅'; else mark='❌'; fi
  printf '### %s %s\n\n| passed | failed |\n|---:|---:|\n| %s | %s |\n\n' "$mark" "$title" "$ok" "$fail"
  if [ "$fail" -gt 0 ]; then
    printf '**Failed**\n\n```\n'
    # each FAIL line and the indented lines under it
    cat "${logs[@]}" | awk '/^FAIL /{p=1; print; next} p && /^     /{print; next} {p=0}'
    printf '```\n\n'
  fi
  printf '<details><summary>Full log</summary>\n\n```\n'
  cat "${logs[@]}" | tail -n 400
  printf '```\n\n</details>\n\n'
} >> "$out"
