#!/bin/sh
# SPDX-License-Identifier: MIT
# regen-awkgram.sh: regenerate third_party/onetrue-awk/awkgram.tab.[ch] from awkgram.y with GNU Bison (3.8.2 made the
# committed files). The build does not need bison: it uses the committed output. Bison's special exception (in the
# files' header) lets its parser skeleton be distributed under the terms of the larger work. MIT
set -eu
A=$(cd "$(dirname "$0")/../../third_party/onetrue-awk" && pwd); D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
cp "$A/awkgram.y" "$D/"
(cd "$D" && bison -d -b awkgram awkgram.y -Wno-other -Wno-yacc -Wno-conflicts-sr -Wno-conflicts-rr -Wno-deprecated)
cp "$D/awkgram.tab.c" "$D/awkgram.tab.h" "$A/"
echo "regen-awkgram: $(head -1 "$A/awkgram.tab.c")"
