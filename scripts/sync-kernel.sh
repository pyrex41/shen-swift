#!/usr/bin/env bash
# Vendor (or verify) the bundled ShenOSKernel releases.
#
#   scripts/sync-kernel.sh [--check] [VERSION...]
#
# Downloads each release asset, refuses it unless its SHA-256 matches the pin
# below, and copies klambda/*.kl and LICENSE.txt into
# Sources/ShenSwift/klambda/VERSION/. With --check nothing is written: the
# vendored files are compared with the archive instead. With no VERSION, every
# pinned kernel is processed.
#
# SHEN_KERNEL_ARCHIVES - optional directory already holding the
#                        ShenOSKernel-VERSION.tar.gz assets (no download).
set -euo pipefail

# One line per supported kernel: "<version> <asset sha256>". Keep in step with
# Interp.supportedKernels in Sources/ShenSwift/Boot.swift.
PINS="43.4 15e7972e6bf0cd65d37c2eba85750b8839d2dbadda41027eae0c88e5017a2756
43.7 55911dd95b719aa0eaeff8fbd926fcbbb9cfafab04dc01f6e283750b9461e487"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CHECK=0
if [ "${1:-}" = "--check" ]; then CHECK=1; shift; fi
[ $# -gt 0 ] || set -- $(printf '%s\n' "$PINS" | cut -d' ' -f1)

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
status=0

for v in "$@"; do
    want="$(printf '%s\n' "$PINS" | awk -v v="$v" '$1 == v { print $2 }')"
    if [ -z "$want" ]; then
        echo "sync-kernel: unsupported kernel '$v'; supported: $(printf '%s\n' "$PINS" | cut -d' ' -f1 | xargs)" >&2
        exit 2
    fi
    asset="ShenOSKernel-$v.tar.gz"
    if [ -n "${SHEN_KERNEL_ARCHIVES:-}" ]; then
        archive="$SHEN_KERNEL_ARCHIVES/$asset"
    else
        archive="$TMP/$asset"
        curl -fsSL --max-time 120 -o "$archive" \
            "https://github.com/Shen-Language/shen-sources/releases/download/shen-$v/$asset"
    fi
    got="$(shasum -a 256 "$archive" | cut -d' ' -f1)"
    if [ "$got" != "$want" ]; then
        echo "sync-kernel: $asset SHA-256 mismatch: expected $want, got $got" >&2
        exit 1
    fi
    mkdir "$TMP/$v"
    tar -xzf "$archive" -C "$TMP/$v"
    src="$TMP/$v/ShenOSKernel-$v"
    mkdir "$TMP/$v/vendor"
    cp "$src"/klambda/*.kl "$src/LICENSE.txt" "$TMP/$v/vendor/"
    dest="$ROOT/Sources/ShenSwift/klambda/$v"
    if [ "$CHECK" = 1 ]; then
        if diff -rq "$TMP/$v/vendor" "$dest"; then
            echo "sync-kernel: $v matches the release asset"
        else
            status=1
        fi
    else
        mkdir -p "$dest"
        rm -f "$dest"/*.kl
        cp "$TMP/$v/vendor"/* "$dest/"
        echo "sync-kernel: vendored $v into Sources/ShenSwift/klambda/$v"
    fi
done
exit $status
