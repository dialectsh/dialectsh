#!/bin/sh
# SPDX-License-Identifier: MIT
# Install a release binary and its prefixed frontend links. No plain command names.
set -efu
case $0 in */*) cd "${0%/*}";; esac
[ "$#" -le 1 ] || { echo 'usage: PREFIX=/usr/local DESTDIR= sh install.sh [BINARY]' >&2; exit 2; }
binary=${1:-build/dialectsh}
case $binary in /*) ;; *) binary=$PWD/$binary;; esac
prefix=${PREFIX:-/usr/local}
case $prefix in /*) ;; *) echo 'install: PREFIX must be absolute' >&2; exit 2;; esac
dir=${DESTDIR:-}$prefix/bin
names=$("$binary" --list-frontends) || exit 1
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
