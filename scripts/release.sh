#!/usr/bin/env bash
# Cuts a release from main: sets ModuleVersion and ReleaseNotes in RDAP.psd1, commits, tags vX.Y.Z and pushes. The tag
# does the rest: release.yml runs CI again, publishes to the PowerShell Gallery and makes the GitHub Release, then
# site.yml publishes the website.
#
#   scripts/release.sh          next version from the commit types (cliff.toml)
#   scripts/release.sh minor    force a major, minor or patch bump
#   scripts/release.sh 1.1.0    exact version
#
# Needs uv (git-cliff runs through uvx) and an authenticated gh.
set -euo pipefail

die() {
  echo "release: $*" >&2
  exit 1
}
cliff() { uvx -q git-cliff@2.14.2 "$@"; }

cd "$(git rev-parse --show-toplevel)"
repo=$(git remote get-url origin | sed -E 's#^.*github\.com[:/]##; s#\.git$##')

[ "$(git branch --show-current)" = main ] || die "releases are cut from main"
[ -z "$(git status --porcelain)" ] || die "working tree isn't clean"
git fetch -q origin main --tags
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || die "main isn't in sync with origin/main, pull or push first"

case "${1:-}" in
  "") version=$(cliff --bumped-version) ;;
  major | minor | patch) version=$(cliff --bumped-version --bump "$1") ;;
  *) version=$1 ;;
esac
version=${version#v}
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "'$version' isn't an X.Y.Z version"
if git rev-parse -q --verify "refs/tags/v$version" >/dev/null; then die "v$version already exists"; fi

# The tag ships whatever HEAD is, so CI has to have passed on it, not just on some earlier commit
sha=$(git rev-parse HEAD)
run_for_sha() {
  gh run list -R "$repo" --workflow ci.yml --commit "$sha" --json databaseId,status,conclusion \
    -q '.[0] // empty | "\(.databaseId) \(.status) \(.conclusion)"'
}
ci=$(run_for_sha)
# a commit that only touched the licence or a template has no run of its own (paths-ignore): start one and wait
if [ -z "$ci" ]; then
  echo "CI hasn't run on ${sha:0:7}, starting it"
  gh workflow run ci.yml -R "$repo" --ref main
  for _ in $(seq 1 30); do
    ci=$(run_for_sha)
    [ -n "$ci" ] && break
    sleep 5
  done
  [ -n "$ci" ] || die "the CI run for ${sha:0:7} never showed up"
fi
read -r run status conclusion <<< "$ci"
if [ "$status" != completed ]; then
  echo "Waiting for CI on ${sha:0:7}"
  gh run watch -R "$repo" "$run" --exit-status >/dev/null || die "CI failed on ${sha:0:7}"
  conclusion=$(gh run view -R "$repo" "$run" --json conclusion -q .conclusion)
fi
[ "$conclusion" = success ] || die "CI on ${sha:0:7} is '$conclusion'"

notes=$(cliff --unreleased --tag "v$version" --strip all)
[ -n "$notes" ] || die "no feat, fix or docs commit since the last release"
echo "Releasing $version (last release: $(git describe --tags --abbrev=0 2>/dev/null || echo none))"
echo
echo "$notes"
echo
read -rp "Push v$version? [y/N] " answer
[ "$answer" = y ] || die "aborted, nothing changed"

# single quotes are doubled inside a PowerShell string
VERSION=$version NOTES=${notes//\'/\'\'} perl -0pi -e '
  s/(ModuleVersion = \x27)[^\x27]*/$1$ENV{VERSION}/;
  s/(ReleaseNotes = \x27)(?:[^\x27]|\x27\x27)*/$1$ENV{NOTES}/;
' RDAP.psd1
scripts/check-release.sh "$version" --local || die "the release check failed, nothing pushed (git checkout . to undo)"

git add RDAP.psd1
git commit -q -m "release: $version"
git tag -a "v$version" -m "v$version"
# atomic so a rejected main push doesn't leave a tag on origin pointing at a commit that never landed
git push -q --atomic origin main "v$version"
echo "Pushed v$version: https://github.com/$repo/actions"
