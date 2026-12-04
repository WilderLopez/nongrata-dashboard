#!/bin/sh
# Copyright (c) 2026 Wilder Lopez. MIT License.
#
# Xcode Cloud runs this right after it clones the repo, before it looks for the project.
# The repo holds neither the Xcode project (XcodeGen writes it from project.yml) nor the signing
# values (Config/Local.xcconfig, which git ignores), so both are made here. The Team ID and the
# bundle ID come from the environment Xcode Cloud provides for the product being built
# (CI_TEAM_ID, CI_BUNDLE_ID); set DASHBOARD_TEAM or DASHBOARD_BUNDLE_ID in the workflow's
# Environment to override them. Neither value is printed.
set -eu

cd "$(dirname "$0")/.."

# A Local.xcconfig that is already there (a run on your own Mac) is left alone.
if [ ! -f Config/Local.xcconfig ]; then
  team=${DASHBOARD_TEAM:-${CI_TEAM_ID:-}}
  bundle=${DASHBOARD_BUNDLE_ID:-${CI_BUNDLE_ID:-}}
  if [ -z "$team" ] || [ -z "$bundle" ]; then
    echo "ci_post_clone: no Team ID or bundle ID in the environment (CI_TEAM_ID, CI_BUNDLE_ID)." >&2
    exit 1
  fi
  printf 'DASHBOARD_TEAM = %s\nDASHBOARD_BUNDLE_ID = %s\n' "$team" "$bundle" > Config/Local.xcconfig
  echo "ci_post_clone: wrote Config/Local.xcconfig."
fi

if ! command -v xcodegen > /dev/null 2>&1; then
  HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 brew install xcodegen
fi
xcodegen generate --quiet
echo "ci_post_clone: generated NonGrataDashboard.xcodeproj."
