#!/bin/sh
# SPDX-License-Identifier: MIT
# t/cli/gnuref.sh CASES [DSH]: the GNU differential suite t/cli/gnuref.py, its case trees in one temporary
# directory that is removed when it ends (gnuref.py removes its own run directory too, unless --keep)
T=$(mktemp -d "${TMPDIR:-/tmp}/gnuref.XXXXXX") || exit 1
trap 'chmod -R u+rwx "$T" 2>/dev/null; rm -rf "$T"' EXIT
trap 'exit 130' INT TERM
GNUREF_ROOT=$T python3 -I "$(dirname "$0")/gnuref.py" "$@"
