#!/bin/sh
# SPDX-License-Identifier: MIT
# main_file.sh PYTHON: runs main_file.py as the program by each kind of path and prints what it says of itself.
# The recorded answers (main_file.out) are CPython 3.13's: sh t/python/smoke/main_file.sh python3.13
py=$(command -v "$1") || exit 2
case $py in /*) ;; *) py=$PWD/$py;; esac
source=$(CDPATH= cd -- "$(dirname "$0")" && pwd)/main_file.py
base=$(mktemp -d) || exit 2
base=$(realpath "$base")
trap 'cd /; rm -rf "$base"' EXIT
MAIN_FILE_BASE=$base PYTHONDONTWRITEBYTECODE=1
export MAIN_FILE_BASE PYTHONDONTWRITEBYTECODE
cd "$base" || exit 2
mkdir -p app/bin app/lib gone
cp "$source" app/bin/run.py
cp "$source" app/lib/mod.py
{ echo "#!$py"; cat "$source"; } > app/bin/prog
chmod 755 app/bin/prog
ln -s bin/run.py app/link.py
ln -s app linked
t() { echo "== $1"; shift; "$@" 2>&1; }
t relative "$py" app/bin/run.py one two
t dot "$py" ./app/bin/run.py
t dotdot "$py" app/lib/../bin//run.py
t link "$py" app/link.py
t link-directory "$py" linked/bin/run.py
t absolute "$py" "$base/app/bin/run.py"
t module "$py" -m app.lib.mod
t stdin "$py" < app/bin/run.py
t stdin-dash "$py" - one two < app/bin/run.py
t stdin-dash-options "$py" - -- one -- two < app/bin/run.py
t options-stdin-dash "$py" -- - one < app/bin/run.py
t command "$py" -c 'print(globals().get("__file__", "absent"), globals().get("__cached__", "absent"), __spec__)'
cd app/bin || exit 2
t name "$py" run.py
t up "$py" ../bin/run.py
t shebang ./prog
PATH=$base/app/bin:$PATH
t path prog
echo 'x = = 1' > bad.py
echo "== syntax error"; "$py" ./bad.py 2>&1 | sed -n "s,$base,D,;1p"
echo 'import sys; print(__file__, sys.argv)' > short.py
# (in a directory that is gone there is no absolute path: as typed)
cd "$base/gone" && rmdir "$base/gone" || exit 2
echo "== deleted directory"; "$py" "$base/app/bin/short.py" | sed "s,$base,D,g"
