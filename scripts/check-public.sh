#!/bin/sh
# Copyright (c) 2026 Wilder Lopez. MIT License.
#
# Fails if any file git would commit contains a private term (case-insensitive), in its
# content or its name. The terms are read from .public-terms at the repo root, one per line
# (blank lines and lines starting with # are ignored). That file is local and git ignores it,
# so the check only runs where it exists.
set -eu

root=$(git -C "$(dirname "$0")/.." rev-parse --show-toplevel)
cd "$root"
terms_file=.public-terms

if [ ! -f "$terms_file" ]; then
  echo "check-public: no .public-terms, so no search for private terms."
  exit 0
fi

patterns=$(mktemp)
trap 'rm -f "$patterns"' EXIT
grep -v '^[[:space:]]*#' "$terms_file" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -v '^$' > "$patterns" || true
count=$(wc -l < "$patterns" | tr -d ' ')
if [ "$count" -eq 0 ]; then
  echo "check-public: .public-terms has no terms."
  exit 0
fi

# Tracked files plus new ones not ignored, so the check also covers what is about to be added.
files=$(git ls-files -co --exclude-standard)
status=0

# Contents: report file and line, never the matching text.
if printf '%s\n' "$files" | tr '\n' '\0' | xargs -0 grep -I -i -n -F -f "$patterns" -l -- 2>/dev/null > /dev/null; then
  printf '%s\n' "$files" | tr '\n' '\0' | xargs -0 grep -I -i -n -F -f "$patterns" -- 2>/dev/null | cut -d: -f1,2 |
    while IFS= read -r hit; do echo "check-public: $hit contains a private term"; done
  status=1
fi

# File names.
if printf '%s\n' "$files" | grep -i -F -f "$patterns" > /dev/null; then
  printf '%s\n' "$files" | grep -i -F -f "$patterns" | while IFS= read -r f; do
    echo "check-public: the name of $f contains a private term"
  done
  status=1
fi

nfiles=$(printf '%s\n' "$files" | grep -c . || true)
if [ "$status" -eq 0 ]; then
  echo "check-public: $count private terms absent from $nfiles files."
fi
exit "$status"
