# SPDX-License-Identifier: MIT
# A suite launched with & can inherit ignored INT and QUIT. Shells preserve
# ignored signals on entry, so reset them outside the shell under test.
test_signals='env --default-signal=INT,QUIT,TSTP,TTIN,TTOU'
if ! $test_signals true 2>/dev/null; then
    test_signals=
fi

have_signals() {
    [ -n "$test_signals" ] && return 0
    echo "skip $1: env lacks --default-signal"
    return 1
}
