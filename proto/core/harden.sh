# SPDX-License-Identifier: MIT
# Sourced by build.sh after stage 0 (needs $CC, $CF, $XF, $OPT, $O, $F); adds to CF and XF (every object, the
# vendored libraries too) and to HLD (the link). Two independent switches:
#   DSH_HARDEN=1         hardening flags (docs/hardening.md); each is tried on $CC first and skipped with a note when
#                        refused, so tcc, kefir or an old gcc still build
#   DSH_SANITIZE=LIST    -fsanitize=LIST (address, undefined, ...): a crash-test build (t/sanitize.sh)
# Android aarch64 with DSH_HARDEN=1 also gets the memory-tagging ELF note (DSH_MEMTAG=async, sync or 0 for none).
# What was applied is written to $O/harden.flags; the probes stay in $O/harden/ (overwritten by the next build).
HLD=; HS=; $F mkdir $O/harden; HP=$O/harden/hp
printf 'int f(const char *s) { char b[64]; __builtin_strcpy(b, s); return b[0] + b[63]; }\n' > $HP.c
printf 'int main(void) { return 0; }\n' > ${HP}m.c
# hok FLAG...: $CC compiles the probe with FLAG (a refused or ignored flag is a warning, which -Werror makes an error)
hok() { $CC $CF "$@" -Werror -c $HP.c -o $HP.o 2>/dev/null; }
# hlk FLAG...: $CC links a program with FLAG
hlk() { $CC $CF "$@" -o ${HP}m ${HP}m.c 2>/dev/null; }
# hadd FLAG...: a compile flag (both CF and XF), when accepted
hadd() { if hok "$@"; then CF="$CF $*" XF="$XF $*" HS="$HS $*"; else echo "build: DSH_HARDEN: $CC refuses $*: skipped" >&2; fi; }
HM=$($CC -dumpmachine 2>/dev/null) || HM=unknown
if [ "${DSH_HARDEN:-0}" != 0 ]; then
  # _FORTIFY_SOURCE needs optimisation (the last -O in OPT, not -O0); -U first: some compilers predefine level 2
  HO=0; for a in $OPT; do case $a in -O0) HO=0;; -O*) HO=1;; esac; done
  if [ $HO = 0 ]; then echo "build: DSH_HARDEN: _FORTIFY_SOURCE needs -O1 or more in OPT: skipped" >&2
  else hadd -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=3; fi
  hadd -ftrivial-auto-var-init=zero
  hadd -fstack-protector-strong
  hadd -fstack-clash-protection
  case $HM in
  x86_64*|amd64*) hadd -fcf-protection=full;;
  aarch64*|arm64*) hadd -mbranch-protection=standard;;
  esac
  # memory tagging (Android aarch64 only): an ELF note, no instrumentation; Scudo tags the heap on MTE hardware.
  # armv8-a+memtag rather than armv8.5-a: the heap mode emits no MTE instruction, and v8.5 would let the compiler
  # use instructions an armv8.0 phone lacks
  case $HM:${DSH_MEMTAG:-async} in
  *:0) ;;
  aarch64*android*:*) MT="-march=armv8-a+memtag -fsanitize=memtag-heap -fsanitize-memtag-mode=${DSH_MEMTAG:-async}"
    if hok $MT && hlk $MT; then CF="$CF $MT" XF="$XF $MT" HS="$HS $MT"
    else echo "build: DSH_HARDEN: $CC refuses $MT: no memory tagging" >&2; fi;;
  esac
  # PIE with full RELRO. A -static build stays static (no static-pie: Bionic and older musl lack it)
  case " $CF " in
  *" -static "*) echo "build: DSH_HARDEN: -static: no PIE" >&2
    ! hlk -Wl,-z,relro,-z,now || HLD="-Wl,-z,relro,-z,now";;
  *) if hok -fPIE && hlk -fPIE -pie -Wl,-z,relro,-z,now; then CF="$CF -fPIE" XF="$XF -fPIE" HS="$HS -fPIE"
       HLD="-pie -Wl,-z,relro,-z,now"
     else echo "build: DSH_HARDEN: $CC cannot link a PIE with -z relro -z now: skipped" >&2; fi;;
  esac
fi
if [ -n "${DSH_SANITIZE:-}" ]; then
  # ASan's reports are always fatal; UBSan's checks stay recoverable so that a suppression file can name a vendored
  # finding (t/ubsan.supp), and t/sancheck.sh makes every other report fatal (UBSAN_OPTIONS=halt_on_error=1)
  SF="-fsanitize=$DSH_SANITIZE -fno-omit-frame-pointer"
  # shift-base: 1 << 31 in int is UB in ISO C but defined by gcc and clang (GNU C), and toybox relies on it
  case ,$DSH_SANITIZE, in *,undefined,*) SF="$SF -fno-sanitize=shift-base";; esac
  # UBSan's checks keep the compiler from moving never-written static tables (bzip2's incs, CORE-MATH's) to read-only
  # data, so the writable-data gate would refuse them: off unless GATE is given, as for t/fuzz/run.sh
  GATE=${GATE:-0}
  # -DDSH_SANITIZE=1 (dialectsh's own objects only): core/sanopts.c then sets the sanitizers' default options
  # and names t/ubsan.supp by its absolute path, so that a process started with env -i keeps the suppressions
  SD=-DDSH_SANITIZE=1; case $PWD in *[[:space:]:\\\"]*) ;; *) SD="$SD -DDSH_UBSAN_SUPP=\"$PWD/t/ubsan.supp\"";; esac
  if hok $SF && hlk $SF; then CF="$CF $SF $SD" XF="$XF $SF" HS="$HS $SF"
  else echo "build: DSH_SANITIZE: $CC cannot build with $SF" >&2; exit 1; fi
fi
printf 'compile:%s\nlink: %s\n' "$HS" "$HLD" > $O/harden.flags
