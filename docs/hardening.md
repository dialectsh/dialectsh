<!-- SPDX-License-Identifier: MIT -->
# Hardened and sanitizer builds

`proto/build.sh` has two optional modes beside the default build. Both work for development and release builds
(`DSH_RELEASE=1`) and for every compiler the build supports; a flag the compiler refuses is skipped with a note.

## `DSH_HARDEN=1`: hardening flags

    DSH_HARDEN=1 ./build.sh                  # development build, build/dsh
    DSH_RELEASE=1 DSH_HARDEN=1 ./build.sh    # release build, build/dialectsh

| Flag | What it does | Where |
| --- | --- | --- |
| `-D_FORTIFY_SOURCE=3` | the C library checks buffer sizes it can see in `memcpy`, `strcpy`, `read`, `snprintf` and others, and aborts on an overflow | needs `-O1` or more in `OPT`; glibc and Bionic (musl ignores it) |
| `-ftrivial-auto-var-init=zero` | local variables start at zero, so a missed initialisation reads 0, not stack leftovers | gcc 12, clang 16 or later |
| `-fstack-protector-strong` | a canary in each frame with an array or an address taken; an overwritten return address aborts | |
| `-fstack-clash-protection` | a large stack allocation probes each page, so it cannot jump over the guard page | |
| `-fcf-protection=full` | x86_64 CET: `endbr64` landing pads (IBT) and the shadow-stack note (SHSTK) | x86_64 |
| `-mbranch-protection=standard` | arm64 PAC return-address signing and BTI landing pads | aarch64 |
| `-fPIE`, `-pie`, `-Wl,-z,relro,-z,now` | a position-independent executable (full ASLR), with relocations resolved at start and then read-only | not with `-static` (the binary stays static, `-z relro -z now` only) |
| `-fsanitize=memtag-heap` | Android aarch64 only: the ELF note that asks for Arm MTE heap tagging; Scudo, Bionic's allocator, does the tagging on MTE hardware, other devices ignore it | `DSH_MEMTAG=async` (default), `sync`, or `0` for none |

The flags reach every object, the vendored libraries too (PCRE2, zlib, zstd, bzip2, SQLite, curl, mbedTLS, toybox,
awk, Lua, CORE-MATH). The build writes what it applied to `build/harden.flags`. To check a binary:

    readelf -h build/dialectsh | grep Type          # DYN (Position-Independent Executable file)
    readelf -d build/dialectsh | grep FLAGS         # BIND_NOW, NOW PIE
    readelf -n build/dialectsh | grep feature       # x86 feature: IBT, SHSTK / aarch64 feature: BTI, PAC

The Android memory-tagging note uses `-march=armv8-a+memtag`, not `armv8.5-a`: heap tagging emits no MTE instruction
itself, and an armv8.5 target would let the compiler use instructions that an armv8.0 phone lacks.

The shadow stack is marked in the binary but glibc enables it only when asked:
`GLIBC_TUNABLES=glibc.cpu.hwcaps=SHSTK` (the suites pass with it set). IBT needs CPU support that not every x86_64 has.

### Cost

Measured on one shared x86_64 host (Zen 5, gcc 16, glibc), release builds with and without `DSH_HARDEN=1`, run by
`dialectsh-sh`; CPU is user plus system time, the median of 15 interleaved runs (the host was loaded, so differences
under about 3% are noise).

| Measure | Default | `DSH_HARDEN=1` | Change |
| --- | --- | --- | --- |
| Shell loop (`i=$((i+1))` 100,000 times) | 0.387 s | 0.413 s | +6.7% (+5.9% in a second round of 9) |
| Pipelines (`echo \| awk \| wc` 500 times) | 0.237 s | 0.231 s | noise |
| Subshells, command substitutions, external commands | | | -1.4% to +1.5%: noise |
| Utilities (sort, grep, awk, sed, cut, tr, md5sum over a 200,000-line file) | 1.541 s | 1.551 s | +0.7% |
| Start-up (`dialectsh-sh -c :`, median of 300) | 3.25 ms | 3.40 ms | +0.15 ms (`-z now` binds every symbol at start) |
| Resident memory (loop / utilities) | 12.8 / 94.4 MB | 12.9 / 94.7 MB | +0.3% |
| Native text (`core/gate.lua --text`) | 4,929,088 B | 5,289,722 B | +7.3% |
| Stripped binary | 12,314,672 B | 12,739,904 B | +3.5% |

Repeated on a later tree, after a change that made the shell loop twice as fast in both builds, on a less loaded host:
loop 0.198 s against 0.208 s (+5.2%), utilities 0.887 s against 0.904 s (+1.9%), pipelines, subshells, command
substitutions and external commands -1% to +7% on 35-140 ms runs (noise at that size).

## `DSH_SANITIZE=LIST`: crash-test build

    DSH_SANITIZE=address,undefined ./build.sh   # build-san/dsh (V picks another directory)
    sh t/sancheck.sh                            # builds it and runs its suites under it
    sh t/sancheck.sh check                      # one suite; SAN_BUILD=0 reuses build-san/

The suites are `check` (`t/check.sh`), and in the development tree also `regress` and `bash`, which are not published.

`-fsanitize=LIST` goes to every object. AddressSanitizer reports out-of-bounds accesses, use after free and double
frees; UndefinedBehaviorSanitizer reports signed overflow, bad shifts, null and misaligned pointers. `t/sancheck.sh`
makes every report fatal and writes each to `build-san/san-logs/run.N/`, so a report from a child process or from a
suite that keeps stderr to itself is still counted; it fails on any report or failed suite. Vendored findings that are
known and harmless are listed in `proto/t/ubsan.supp`; a finding in dialectsh's own C is a bug to fix, never to
suppress.

What differs in a sanitizer build:
- ASan needs the whole address space, so `ulimit -v` is lifted (`VLIMIT=unlimited` for the suites) and each process is
  held to `SAN_RSS_MB` (2048) resident instead. A test that sets its own `ulimit -v` cannot start the sanitized binary;
  the harness counts those as limit stops, not findings.
- UBSan's `shift-base` check is off: `1 << 31` in `int` is defined by gcc and clang, and toybox relies on it.
- The writable-data gate (`core/gate.lua`) is off unless `GATE` is given: UBSan's checks keep the compiler from moving
  never-written static tables to read-only data.
- The binary carries its own sanitizer defaults (`proto/core/sanopts.c`): a UBSan report halts, the suppressions
  are `proto/t/ubsan.supp`, and SIGSEGV and SIGFPE stay with dialectsh's crash handler, also in a process started with
  a cleared environment (`env -i`, as several suites do). `ASAN_OPTIONS` and `UBSAN_OPTIONS` override them.
- Some suite cases fail under the sanitizers without a report, and `t/sancheck.sh` does not count them (its status
  follows the reports; `SAN_STRICT=1` counts failed suites too): the ones that set their own `ulimit -v`
  (`strand-nomem-*` in `untrusted`, and in `regress` `zip-declared`, `util-sort-lowmem`, `exec-applet-limited`,
  `lowmem-start`), a resident-memory growth check (`regex-iconv-leak`) and timing-bound terminal cases
  (`bg-tty-restop-bash`).
- Leaks are not reported (the shell exits without freeing).
- It takes several times as long as a normal run.
