#!/bin/sh
# SPDX-License-Identifier: MIT
set -eu
z=${1:-$(realpath "$(dirname "$0")/../../build")/dialectsh}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
check() {
    got=$("$z" --dialect zsh -c "$2")
    if [ "$got" != "$1" ]; then
        printf 'expected <%s>, got <%s> for %s\n' "$1" "$got" "$2" >&2
        exit 1
    fi
}

mkdir real
ln -s real alias
check 'real
alias' '
    visit() { setopt localoptions chaselinks; cd alias; print $PWD:t; cd .. }
    visit
    cd alias
    print $PWD:t'

echo 'print "$0:$1"' > hook
check 'saved:before
changed' '
    fpath=(.)
    autoload -Uz hook
    functions -c hook saved
    hook() { print changed }
    saved before
    hook'

check 'red blue
x
red blue' '
    colors=(red blue)
    tags=(x y)
    empty=()
    print -l "${colors:^tags}"
    print ${empty:^^colors}'
if "$z" --dialect zsh -c 'setopt nounset; a=(x); print ${a:^missing}' 2>/dev/null; then exit 1; fi

check 'present
tea' '
    items=(tea coffee)
    typeset -A stock=(tea 0)
    [[ -v items[(i)tea] && ! -v items[(i)juice] && -v stock[tea] && ! -v items[0] ]] && print present
    setopt kshzerosubscript
    print $items[0]'

touch real/a.log real/b.log
check '--log a.log --log b.log
real real' '
    print -r -- real/*.log(P:--log::t1)
    print real/*.log(:h1)'

check 'inner
outer
global' '
    TRAPEXIT() { print global }
    inner() { TRAPEXIT() { print inner } }
    outer() { TRAPEXIT() { print outer }; inner }
    outer'

check '7' '
    cleanup() { trap "return 7" EXIT }
    run() { cleanup; print unexpected }
    run
    print $?'

check 'v-12 v-3 v4 v11' '
    versions=(v11 v-3 v4 v-12)
    print ${(-)versions}'

check 'bc' 's=abcd; print ${s:1:-1}'
if "$z" --dialect zsh -c 'a=(a b); print ${a:1:-2}' 2>/dev/null; then exit 1; fi
if "$z" --dialect zsh -c 's=abcd; print ${s:1:}' 2>/dev/null; then exit 1; fi
check 'scalar' 'title=book; [[ -v title && ! -v title[1] ]] && print scalar'
if "$z" --dialect zsh -c 'FUNCNEST=0; run() { : }; run' 2>/dev/null; then exit 1; fi

echo 'print "$0:$1"' > real/startup
echo 'print "$0:$1"' > real/late
check 'startup:first
late:second' '
    fpath=(real)
    autoload -RUz startup
    late() { autoload -XUz ../real }
    cd real
    startup first
    late second'
if "$z" --dialect zsh -c 'fpath=(.); autoload -R absent' 2>/dev/null; then exit 1; fi

check '<one><two>done' '
    print -C 1 -f "<%s>" one two
    print -mf "unexpected %s" "a*" beta
    print done'
if "$z" --dialect zsh -c 'print -f' 2>/dev/null; then exit 1; fi

check 'a b / red / green' '
    set -- a b c
    colors=(red blue gold)
    more=(green black gray)
    shift -p
    shift -p 2 colors more
    print "$@" / $colors / $more'

check 'tool2 /opt//bin2
bin/tool /opt//bin tool /opt//bin' '
    p=/opt//bin/tool
    print $p:t2 $p:h2
    print ${p:t2} ${p:h3} ${p:t0} ${p:h0}'

check '+x:
+y:-v
x:' '
    while getopts xy: opt +xy -v -x; do
        print -r -- "$opt:$OPTARG"
    done'

check 'a
b
a

b
left+right' '
    row=a::b
    print -l "${(s.:.)row}"
    print -l "${(@s.:.)row}"
    IFS=+
    pair=(left right)
    print ${(s.:.)pair}'

check 'prexpost preypost end
prex ypost' '
    setopt rc_expand_param
    a=(x y)
    b=()
    print pre${a}post left${b}right end
    print pre${^^a}post'

check 'pre-mid<b>-end
pre-end
<a> <b>
prea-mida-end' '
    tags="pre<a>-mid<b>-end"
    print ${(S)tags#<*>}
    print ${(S)tags##<*>}
    print ${(SM)tags#<*>} ${(SM)tags%<*>}
    print ${(S)tags//<*>/a}'
check 'blue=007/blue
red=012/red
bad index' '
    printf "%2\$s=%1\$.*3\$d/%2\$s\n" 3+4 blue 3 12 red 3
    printf "%2\$s" missing 2>/dev/null || print "bad index"'

check '  gold!
6
0.25' '
    printf "%*s%n!\n" 3+3 gold count
    print $count
    printf "%.*g\n" -1 0.25'

check '\=build\ dir
\=build\ dir
in=build\ dir' '
    dest="=build dir"
    print -r -- ${(q)dest}
    printf "%q\n" "$dest"
    dest="in=build dir"
    printf "%q\n" "$dest"'

check 'blue
green
red' '
    typeset -A palette=(sky blue grass green)
    key="palette[sky]"
    print ${(P)key}
    refs=("palette[grass]")
    print ${(P)refs}
    shades=(white red)
    key="shades[-1]"
    print ${(P)key}'

check 'top:end
literal\c' '
    printf "%s:\c%s" top unused extra
    print end
    printf "literal\\\\c"'

check '4:head+ tail
first last' '
    items=([1]=head [4]=tail)
    items+=([1]+=+)
    print "$#items:$items[1] $items[4]"
    setopt ksharrays
    items=([0]=first [1]=last)
    print "${items[@]}"'

check 'sunrise
mixed' '
    typeset -A labels
    labels=([am]=sun [am]+=rise)
    print $labels[am]
    (labels=(am morning [pm]=evening)) 2>/dev/null || print mixed'

check 'blue
left
right
left:right
skip
kept
0:y
1:n
Ab' '
    read -A <<< "red blue"
    print $reply[2]
    read -AE parts <<< "left right"
    print ${(j.:.)parts}
    x=kept
    read -et x <<< skip
    print $x
    read -q -u0 <<<Y
    print $?:$REPLY
    read -q -u0 <<<x
    print $?:$REPLY
    read -dE <<< AbEnd
    print $REPLY'

check 'red green gold blueish black
numeric
odd' '
    colors=(red green blue)
    colors[1,-1]+=ish
    colors[@]+=black
    colors[-1,-3]+=(gold)
    print $colors
    (integer count=42; count[1]+=3) 2>/dev/null || print numeric
    (typeset -A tags; tags=(key value extra)) 2>/dev/null || print odd'

check 'plugin_color=red
local plugin_color
array local styles
typeset -a styles=(
  bold
  faint
)' '
    inspect() {
        local plugin_color=red
        local -a styles=(bold faint)
        typeset -m "plugin_c*"
        declare +m plugin_color styles
        typeset -p1 styles
    }
    inspect'

check '4:tail' '
    unset queue
    queue[4]+=tail
    print $#queue:$queue[4]'

echo "ok zsh script compatibility"
