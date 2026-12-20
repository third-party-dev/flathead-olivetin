#!/bin/sh
# Set the flathead-olivetin version (the VERSION file).
# usage: ./bump-version.sh X.Y.Z
set -eu
cd "$(dirname "$0")"
v=${1:-}
case $v in
  [0-9]*.[0-9]*.[0-9]*) ;;
  *) echo "usage: $0 X.Y.Z" >&2; exit 2 ;;
esac
case $v in *[!0-9.]*) echo "version must be digits and dots: $v" >&2; exit 2 ;; esac
printf '%s\n' "$v" > VERSION
echo "VERSION: $v"
echo "Next: ./build.sh && test/test.sh, commit, then tag v$v (see README)."
