#!/usr/bin/env bash
# wine-11.20-dsound-resampler.patch: wired after the generic CX26 patches,
# applies with no fuzz to the pristine CX26 dlls/dsound, keeps CrossOver's
# CX HACK 21897 and version.rc, leaves out the 7.1 output maps, and is
# detected by the same marker build-wine.sh uses.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ARCHIVE="${CX26_SOURCE_ARCHIVE:-$ROOT/tools/archives/crossover-sources-26.3.0.tar.gz}"
NAME="wine-11.20-dsound-resampler.patch"
PATCH="$ROOT/patches/$NAME"
MARKER='static void put_samples('

fail() { echo "FAIL $*" >&2; exit 1; }

[[ -f "$PATCH" ]] || fail "missing $PATCH"

# Wiring: apply order, idempotence guard, README, release metadata, marker table.
build_lines="$(grep -n 'apply_cyder_patch "$OGOM/patches/\(cyder-wpcap-pcap-init-availability\|wine-11.20-dsound-resampler\).patch"' \
  "$ROOT/scripts/build-wine.sh" | cut -d: -f1 | tr '\n' ' ')"
read -r wpcap_line dsound_line <<<"$build_lines"
[[ -n "${dsound_line:-}" && "$dsound_line" -gt "$wpcap_line" ]] || fail "build-wine.sh must apply the patch after wpcap"
grep -Fq "\"$NAME\" ]] &&" "$ROOT/scripts/build-wine.sh" || fail "build-wine.sh guard missing"
grep -Fq "grep -Fq '$MARKER' \"\$WINE_SRC/dlls/dsound/mixer.c\"" "$ROOT/scripts/build-wine.sh" || fail "build-wine.sh guard uses a different marker"
grep -Fq "\`$NAME\`" "$ROOT/patches/README.md" || fail "patches/README.md entry missing"
grep -Fq "\"$NAME\"" "$ROOT/config/engine-release.json" || fail "engine-release.json patch entry missing"
grep -Fq "| \`$NAME\` | \`$MARKER\` in \`dlls/dsound/mixer.c\` |" "$ROOT/docs/incremental-build-and-patches.md" || fail "marker table row missing"

# The header must keep upstream provenance: one line per cherry-picked commit.
grep -Fq 'Cherry-picked in upstream order (52 commits' "$PATCH" || fail "header commit count changed"
picked="$(awk '/^Cherry-picked in upstream order/{on=1; next} /^$/{on=0} on && /^  [0-9a-f]{10} /' "$PATCH" | wc -l | tr -d ' ')"
[[ "$picked" -eq 52 ]] || fail "header lists $picked cherry-picked commits, expected 52"
if grep -E '^diff --git' "$PATCH" | grep -v ' a/dlls/dsound/' >/dev/null; then
  fail "patch touches files outside dlls/dsound"
fi

if [[ ! -f "$ARCHIVE" ]]; then
  echo "SKIP dsound resampler patch apply: source archive not found at $ARCHIVE"
  exit 0
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cyder-dsound.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT
tar -xzf "$ARCHIVE" -C "$TMP_DIR" sources/wine/dlls/dsound
SOURCE="$TMP_DIR/sources/wine"
DS="$SOURCE/dlls/dsound"

! grep -Fq "$MARKER" "$DS/mixer.c" || fail "pristine tree already contains the marker"
VERSION_RC_SHA="$(shasum -a 256 "$DS/version.rc" | awk '{print $1}')"

patch --forward --batch --fuzz=0 -s -p1 -d "$SOURCE" < "$PATCH"
if patch --forward --batch --fuzz=0 --dry-run -s -p1 -d "$SOURCE" < "$PATCH" >/dev/null 2>&1; then
  fail "already applied patch accepted forward"
fi

grep -Fq "$MARKER" "$DS/mixer.c" || fail "marker missing after apply"
grep -Fq '#include <xmmintrin.h>' "$DS/mixer.c" || fail "SSE resampler missing"
grep -Fq 'CX HACK 21897' "$DS/dsound.c" || fail "CrossOver CX HACK 21897 dropped"
[[ "$(shasum -a 256 "$DS/version.rc" | awk '{print $1}')" == "$VERSION_RC_SHA" ]] || fail "version.rc changed"
grep -Eq '^[[:space:]]+version\.rc' "$DS/Makefile.in" || fail "version.rc must stay in SOURCES (CX26 makedep has no VER_*)"
! grep -q 'VER_' "$DS/Makefile.in" || fail "VER_* variables need makedep support CX26 lacks"
! grep -Fq 'dsound_convert.c' "$DS/Makefile.in" || fail "dsound_convert.c still built"
[[ ! -s "$DS/dsound_convert.c" ]] || fail "dsound_convert.c should be deleted (empty with macOS patch)"
! grep -Eq '[0-9]surround71([^0-9]|$)' "$DS/mixer.c" || fail "7.1 output maps are not part of this backport"

echo "PASS dsound resampler backport: wiring, provenance, no-fuzz apply, markers and kept CX26 pieces"
