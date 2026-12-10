#!/usr/bin/env bash
# Propagates the version in the VERSION file to the Helm chart and docs.
# Usage: scripts/version-sync.sh              # update files
#        scripts/version-sync.sh --check      # fail if any file is out of sync (CI)
#        scripts/version-sync.sh --get        # print the validated version (used by the Makefile)
#        scripts/version-sync.sh --set X.Y.Z  # write VERSION, then update files
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
. "$ROOT/scripts/lib.sh"

SEMVER='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$'
if [ "${1:-}" = "--set" ]; then
  [ -n "${2:-}" ] || die "usage: scripts/version-sync.sh --set X.Y.Z"
  grep -Eq "$SEMVER" <<<"$2" || die "'$2' is not a semantic version (https://semver.org), without the 'v' prefix"
  printf '%s\n' "$2" > "$ROOT/VERSION"
  ok "VERSION -> $2"
  shift 2
fi

[ -f "$ROOT/VERSION" ] || die "file not found: $ROOT/VERSION"
VERSION="$(tr -d ' \n\r' < "$ROOT/VERSION")"
grep -Eq "$SEMVER" <<<"$VERSION" || die "VERSION '$VERSION' is not a semantic version (https://semver.org)"

if [ "${1:-}" = "--get" ]; then
  echo "$VERSION"
  exit 0
fi

CHART="$ROOT/charts/docker-hub-image-statistics/Chart.yaml"
CHANGELOG="$ROOT/CHANGELOG.md"
# Sample JSON of the docs that show the version: "file|prefix" (extended regex before the version)
DOC_REFS='docs/api.md|"version": \{"version": "
docs/observability.md|"service":"docker-hub-image-statistics","version":"'
SEMVER_IN_TEXT='[0-9]+\.[0-9]+\.[0-9]+'

if [ "${1:-}" = "--check" ]; then
  errors=0
  grep -q "^version: $VERSION\$" "$CHART" || { fail "Chart.yaml version != $VERSION"; errors=1; }
  grep -q "^appVersion: \"$VERSION\"\$" "$CHART" || { fail "Chart.yaml appVersion != $VERSION"; errors=1; }
  grep -q "^## \[$VERSION\]" "$CHANGELOG" || { fail "CHANGELOG.md has no entry for [$VERSION]"; errors=1; }
  while IFS='|' read -r file prefix; do
    while IFS= read -r found; do
      [ -n "$found" ] || continue
      found="${found##*\"}"
      [ "$found" = "$VERSION" ] || { fail "$file shows version $found, expected $VERSION"; errors=1; }
    done < <(grep -oE "${prefix}${SEMVER_IN_TEXT}" "$ROOT/$file" || true)
  done <<<"$DOC_REFS"
  [ "$errors" -eq 0 ] || die "run: make version-sync"
  ok "everything is at version $VERSION"
  exit 0
fi

sed_inplace "s/^version: .*/version: $VERSION/" "$CHART"
sed_inplace "s/^appVersion: .*/appVersion: \"$VERSION\"/" "$CHART"
ok "Chart.yaml -> $VERSION"
while IFS='|' read -r file prefix; do
  sed -E "s#(${prefix})${SEMVER_IN_TEXT}#\\1${VERSION}#g" "$ROOT/$file" > "$ROOT/$file.tmp" && mv "$ROOT/$file.tmp" "$ROOT/$file"
  ok "$file -> $VERSION"
done <<<"$DOC_REFS"
grep -q "^## \[$VERSION\]" "$CHANGELOG" || warn "add a '## [$VERSION] - YYYY-MM-DD' section to CHANGELOG.md"
if command -v mise >/dev/null 2>&1; then
  (cd "$ROOT/charts/docker-hub-image-statistics" && mise exec -- helm-docs --template-files README.md.gotmpl >/dev/null) && ok "chart README regenerated"
fi
