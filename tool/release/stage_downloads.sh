#!/usr/bin/env bash
# Fixed addresses for the in-app Update button (Supabase app_release.url):
# <site>/download/<name> redirects to the file on GitHub Releases.
# Cloudflare Pages takes files of at most 25 MiB, so the files stay on GitHub.
#
# Usage: stage_downloads.sh [--strict] <release files> <site folder> <release tag>, or --check <release files>
# Needs GITHUB_REPOSITORY (owner/name).
set -euo pipefail
strict=false
check=false
if [ "${1:-}" = --strict ]; then strict=true; shift; fi
if [ "${1:-}" = --check ]; then check=true; strict=true; shift; fi
src="$1"
if ! $check; then
  site="$2"
  base="https://github.com/$GITHUB_REPOSITORY/releases/download/$3"
  page="https://github.com/$GITHUB_REPOSITORY/releases/tag/$3"
fi
shopt -s nullglob

# $1: fixed name; the rest: patterns, the first with exactly one file wins.
pick() {
  local name="$1"; shift
  local pattern files url
  for pattern in "$@"; do
    files=("$src"/$pattern)
    if [ "${#files[@]}" -eq 1 ]; then
      if $check; then return 0; fi
      url="$base/${files[0]##*/}"
      if ! curl -sSfIL --retry 5 --retry-all-errors --max-time 30 -o /dev/null "$url"; then
        echo "::error::$url does not open: the Update button would get a 404."
        exit 1
      fi
      echo "/download/$name $url 302" >> "$site/_redirects"
      echo "download/$name -> $url"
      return 0
    fi
  done
  if $strict; then
    echo "::error::No single release file for download/$name (patterns: $*)."
    exit 1
  fi
  echo "/download/$name $page 302" >> "$site/_redirects"
  echo "::warning::No single release file for download/$name (patterns: $*). It opens the release page."
}

pick Fiveam-android.apk '*-android.apk' '*-android-arm64-v8a.apk'
pick Fiveam-windows-x64-setup.exe '*-windows-x64-setup.exe'
pick Fiveam-windows-arm64-setup.exe '*-windows-arm64-setup.exe'
