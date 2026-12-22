#!/usr/bin/env bash
# Prints "code=true" when the change can affect the app or its tests, else
# "code=false". Reads changed file names on stdin. An unknown file, or no
# list at all, means true. docs/privacy.md, docs/delete-account.md, web/ and
# server/ are not listed here on purpose: tests read them.
set -euo pipefail
files=$(cat)
light='^(README\.md|LICENSE|docs/(README\.en|release-process|google-play-guide|play-store-checklist|longevity-plan|qa-checklist)\.md|docs/images/.*|docs/release-notes/.*\.md|tool/wrangler/.*|\.github/.*\.(md|yml|yaml))$'
if [ -z "$files" ] ||
  printf '%s\n' "$files" | grep -qx '\.github/workflows/ci\.yml' ||
  printf '%s\n' "$files" | grep -qvE "$light"; then
  echo "code=true"
else
  echo "code=false"
fi
