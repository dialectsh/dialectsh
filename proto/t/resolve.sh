#!/bin/sh
# SPDX-License-Identifier: MIT
# Name resolution over the network: t/resolve.sh [dialectsh]. Not part of t/check.sh, which needs no network (its
# network-free part, localhost, is in t/dsh/run.sh). For a static build, whose C library (musl) resolves names
# itself, not through the system's NSS modules: CI runs it on the static Alpine build without failing the job.
# Each line says ok or BAD; the status is 1 when one is BAD. MIT
D=${1:-build/dialectsh}; case $D in /*) ;; *) D=$PWD/$D;; esac; bad=0
[ -x "$D" ] || { echo "resolve: no executable $D" >&2; exit 2; }
echo "# /etc/resolv.conf: $(grep -v '^#' /etc/resolv.conf 2>/dev/null | tr '\n' ' ')"
# h NAME WANT URL: http.get's outcome (the status, or the error) must contain WANT
h() { got=$(timeout 60 "$D" -c "try { println(http.get(\"$3\", timeout = 20, expectSuccess = false).status) } catch (e) { println(e.message) }" </dev/null 2>&1)
  case $got in *"$2"*) echo "ok $1: $got";; *) echo "BAD $1: want '$2' got '$got'"; bad=1;; esac; }
h http-name 200 http://example.com/
h https-name 200 https://example.com/
h http-unknown "Could not resolve host: no-such-host.invalid" http://no-such-host.invalid/
got=$(timeout 60 "$D" --dialect bash -c 'exec 3<>/dev/tcp/example.com/80 && echo connected' </dev/null 2>&1)
case $got in connected) echo "ok tcp-name";; *) echo "BAD tcp-name: $got" | tr '\n' ' '; echo; bad=1;; esac
got=$(timeout 60 "$D" --dialect bash -c 'exec 3<>/dev/tcp/no-such-host.invalid/80' </dev/null 2>&1)
case $got in *"Try again"*|*"Temporary failure"*) echo "BAD tcp-unknown (no answer): $got" | tr '\n' ' '; echo; bad=1;;
  *"no-such-host.invalid: "*"Invalid argument"*) echo "ok tcp-unknown: $got" | tr '\n' ' '; echo;;
  *) echo "BAD tcp-unknown: $got" | tr '\n' ' '; echo; bad=1;; esac
exit $bad
