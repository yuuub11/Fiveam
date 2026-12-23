#!/usr/bin/env bash
# Prints the text of a release: docs/release-notes/<version>.md and a link to
# every change since the last public release.
#
# Usage: notes.sh <version> <new tag>   (needs GH_TOKEN and GH_REPO)
set -euo pipefail
file="$(dirname "$0")/../../docs/release-notes/$1.md"
if ! grep -q '[^[:space:]]' "$file" 2>/dev/null; then
  echo "::error::Write docs/release-notes/$1.md: what is new, in plain words." >&2
  exit 1
fi
prev=$(gh release list --exclude-pre-releases --exclude-drafts --limit 1 --json tagName --jq '.[].tagName')
url="https://github.com/$GH_REPO"
# The first release, or its own text again: no earlier one to compare with.
if [ -z "$prev" ] || [ "$prev" = "$2" ]; then link="$url/commits/$2"; else link="$url/compare/$prev...$2"; fi
cat "$file"
printf '\n**Full changelog:** %s\n' "$link"
