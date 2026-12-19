#!/usr/bin/env bash
# Puts the user files of a release into the web site under download/,
# with names that never change, so the in-app "Update" button (Supabase
# table app_release, column url) can point at one address per platform:
#   https://<pages project>.pages.dev/download/Fiveam-android.apk
#   https://<pages project>.pages.dev/download/Fiveam-windows-x64-setup.exe
#   https://<pages project>.pages.dev/download/Fiveam-windows-arm64-setup.exe
# Cloudflare Pages takes files of at most 25 MiB: a bigger file stops the
# deploy with a clear error (a silent skip would leave the button on a 404).
#
# Usage: stage_downloads.sh <folder with release files> <site folder>
set -euo pipefail
src="$1"
site="$2"
limit=$((25 * 1024 * 1024))
mkdir -p "$site/download"
shopt -s nullglob

# $1: stable name; the other arguments: patterns, the first that matches
# exactly one file wins (older releases had split APKs).
pick() {
  local name="$1"; shift
  local pattern files size
  for pattern in "$@"; do
    files=("$src"/$pattern)
    if [ "${#files[@]}" -eq 1 ]; then
      size=$(stat -c %s "${files[0]}")
      if [ "$size" -gt "$limit" ]; then
        echo "::error::${files[0]##*/} is $size bytes: over the 25 MiB file limit of Cloudflare Pages. Make the file smaller or host it elsewhere."
        exit 1
      fi
      cp "${files[0]}" "$site/download/$name"
      echo "download/$name <- ${files[0]##*/} ($size bytes)"
      return 0
    fi
  done
  echo "::warning::No single release file for download/$name (patterns: $*). The Update button of that platform would get a 404."
}

pick Fiveam-android.apk '*-android.apk' '*-android-arm64-v8a.apk'
pick Fiveam-windows-x64-setup.exe '*-windows-x64-setup.exe'
pick Fiveam-windows-arm64-setup.exe '*-windows-arm64-setup.exe'
