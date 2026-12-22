// SPDX-License-Identifier: MIT
// One of build.sh's core objects, empty unless DSH_SANITIZE (core/harden.sh): the sanitizers' default
// options, so that a process whose environment was cleared (a test case run under env -i, a child of one) still
// stops at its first report and leaves the signals to dialectsh's own handler (core/vp_crash.c). ASAN_OPTIONS and
// UBSAN_OPTIONS still override each of them (t/sancheck.sh adds log_path). The suppressions are t/ubsan.supp by
// the absolute path the build had (core/harden.sh), when that path has no blank, colon, quote or backslash.
#if DSH_SANITIZE
const char *__asan_default_options(void);
const char *__ubsan_default_options(void);

const char *__asan_default_options(void)
{
  return "detect_leaks=0:quarantine_size_mb=32:allocator_may_return_null=1:handle_segv=0:handle_sigbus=0:"
         "handle_sigfpe=0:handle_sigill=0";
}

const char *__ubsan_default_options(void)
{
#ifdef DSH_UBSAN_SUPP
  return "halt_on_error=1:print_stacktrace=1:suppressions=" DSH_UBSAN_SUPP;
#else
  return "halt_on_error=1:print_stacktrace=1";
#endif
}
#else
typedef int dsh_sanopts_empty;
#endif
