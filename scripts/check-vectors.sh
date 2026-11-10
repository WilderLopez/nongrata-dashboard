#!/bin/sh
# Copyright (c) 2026 Wilder Lopez. MIT License.
#
# The signature vectors are shared with the Worker: the package's copy must be byte for byte
# NonGrata's spec/device-signature-vectors.json. When a NonGrata checkout is next to this repo
# (or at $NONGRATA_DIR), compare them; with --sync, copy NonGrata's over ours first.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
ours="$root/Packages/NonGrataAdminKit/Tests/NonGrataAdminKitTests/Resources/device-signature-vectors.json"
nongrata=${NONGRATA_DIR:-"$root/../device-guard-handoff"}
theirs="$nongrata/spec/device-signature-vectors.json"

if [ ! -f "$theirs" ]; then
  echo "check-vectors: no NonGrata checkout at $nongrata, so the copy is not compared (set NONGRATA_DIR)."
  exit 0
fi
if [ "${1:-}" = "--sync" ]; then
  cp "$theirs" "$ours"
  echo "check-vectors: copied NonGrata's vectors."
fi
if cmp -s "$ours" "$theirs"; then
  echo "check-vectors: the signature vectors match NonGrata's spec/device-signature-vectors.json."
else
  echo "check-vectors: the package's copy differs from $theirs. Run make sync-vectors and make test."
  exit 1
fi
