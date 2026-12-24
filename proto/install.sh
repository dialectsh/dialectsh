#!/bin/sh
# SPDX-License-Identifier: MIT
# Install a release binary and its prefixed frontend links. No plain command names.
set -efu
# BINARY and DESTDIR are the caller's paths; only the default binary is beside this script.
case $0 in */*) here=${0%/*};; *) here=.;; esac
[ "$#" -le 1 ] || { echo 'usage: PREFIX=/usr/local DESTDIR= sh install.sh [BINARY]' >&2; exit 2; }
binary=${1:-$here/build/dialectsh}
case $binary in /*) ;; *) binary=$PWD/$binary;; esac
[ -f "$binary" ] && [ -x "$binary" ] || { echo "install: $binary: no such program" >&2; exit 1; }
prefix=${PREFIX:-/usr/local}
case $prefix in /*) ;; *) echo 'install: PREFIX must be absolute' >&2; exit 2;; esac
dir=${DESTDIR:-}$prefix/bin
# It acts by the name it is started by: ask it as dialectsh, whatever the file is called.
ask=$(mktemp -d) || exit 1
trap 'rm -f "$ask/dialectsh"; rmdir "$ask"' 0
trap 'exit 130' INT
trap 'exit 143' TERM
ln -s "$binary" "$ask/dialectsh"
case $("$ask/dialectsh" --help 2>&1) in
  *'Its Lua library is read from $DSH_LIB'*)
    echo "install: $binary is a development build, which runs only beside its lib/ directory;" \
      'make a release build first: DSH_RELEASE=1 ./build.sh' >&2
    exit 1;;
esac
names=$("$ask/dialectsh" --list-frontends) || exit 1
[ -n "$names" ] || { echo 'install: no frontends reported' >&2; exit 1; }
# Validate the reported names before using them as path components.
for name in $names; do
  case $name in dialectsh-*) ;; *) echo "install: invalid frontend: $name" >&2; exit 1;; esac
  case $name in *[!a-z0-9-]*) echo "install: invalid frontend: $name" >&2; exit 1;; esac
done
# Preflight the complete set before changing anything.
for name in dialectsh $names; do
  path=$dir/$name
  if [ -e "$path" ] || [ -L "$path" ]; then
    if [ "$name" = dialectsh ]; then
      echo "install: $path already exists; left alone" >&2; exit 1
    fi
    [ -L "$path" ] && [ "$(readlink "$path")" = dialectsh ] || {
      echo "install: $path is not a link to dialectsh; left alone" >&2; exit 1
    }
  fi
done
mkdir -p "$dir"
cp "$binary" "$dir/dialectsh"
chmod 755 "$dir/dialectsh"
printf 'installed: %s\n' "$dir/dialectsh"
for name in $names; do
  if [ -L "$dir/$name" ]; then
    printf 'kept: %s -> dialectsh\n' "$dir/$name"
  else
    ln -s dialectsh "$dir/$name"
    printf 'made: %s -> dialectsh\n' "$dir/$name"
  fi
done
