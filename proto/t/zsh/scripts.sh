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

# the bytes 1 to 5 in data are characters, not the marks that the pattern translator writes for (#s) and its like
check '1ok 2ok 3ok 4ok 5ok' '
    for n in 1 2 3 4 5; do
      printf -v c "\\x$n"; v="a${c}b" p="*${c}*" r=ok
      [[ $v == *$c* && $v == ${~p} && $v == a[$c]b && ab != *$c* && $v == a($c|x)b ]] || r=match
      case $v in *$c*) ;; *) r=case ;; esac
      [[ "${v//$c/z}${v#a$c}${v%${c}b}" == azbba ]] || r=replace
      a=("$v" ab); b=(${(M)a:#*$c*}); [[ "$b" == "$v" && $a[(i)*$c*] == 1 ]] || r=filter
      zstyle ":t${c}:*" k yes; zstyle -s ":t${c}:x" k got && [[ $got == yes ]] || r=style
      zstyle -s ":t:x" k got && r=style
      setopt extendedglob
      [[ $v == (#b)a($c)b(#e) && "$match[1]" == "$c" ]] || r=flags
      unsetopt extendedglob
      out+=" $n$r"
    done
    print -r -- ${out# }'

# a value that looks like the mark of an array operand (a NUL, arr and a number) is a value
check '5 m n' '
    f() { local first=$1; typeset b=$1 c=(m n); print ${#b} $c }
    f $'"'\\0arr1'"
check 'a x y d q' '
    f() { typeset v=(a b c d); typeset v[2,3]=(x y) w=(q); print $v $w }
    f'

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


check 'row
column
A:B
\cafter
one
item' '
    text="row\\ncolumn"
    print -r -- "${(g::)text}"
    codes="\\101:\\102"
    print -r -- "${(g:o:)codes}"
    text="\\cafter"
    print -r -- "${(g::)text}"
    parts=("one" "\\u69tem")
    print -rl -- "${(@g::)parts}"'

check "$(printf '\002\n\002')" '
    key="^B"
    control="\\C-b"
    print -rl -- "${(g:c:)key}" "${(g:e:)control}"'

check '/opt/apps/bin
/opt/apps/lib
hash -d app-root=/opt/apps
data=/srv' '
    hash -d data=/srv app-root=/opt/apps
    print ~app-root/bin
    root="~app-root"
    print ${~root}/lib
    hash -dmL "app*"
    unhash -d app-root
    hash -d
    hash -rd
    hash -d'

check 'real
local' '
    setopt cdablevars
    dest=$PWD/real
    cd dest
    print $PWD:t
    mkdir local
    local=$dest
    cd local
    print $PWD:t'

check 'real
back' '
    HOME=$PWD/real
    start=$PWD
    setopt pushdtohome
    pushd -q
    print $PWD:t
    popd
    [[ $PWD = $start ]] && print back'

check 'entry-dir/ entry-file
entry-dir entry-dir/ entry-file
entry-dir' '
    mkdir entry-dir
    touch entry-file
    print entry-*(M)
    setopt markdirs
    print entry-dir entry-*
    print entry-*(/^M)'

check 'keep done pretag
keep done pretag
keep xtag pretag' '
    tags=(keep tag pretag)
    print ${tags:/tag/done}
    print ${tags//#%tag/done}
    print ${tags//#tag/xtag}'

check '2
blue:4
3' '
    typeset -a rows
    printf -v rows "%s:%d" red 2 blue 4
    print $#rows
    print $rows[2]
    printf -v raw "a\0b"
    print ${#raw}'
check 'missing:1
loaded:0' '
    fpath=(.)
    autoload -Uz is-at-least
    autoload +X is-at-least 2>/dev/null
    print missing:$?
    print "return 0" > is-at-least
    autoload +X is-at-least
    print loaded:$?'

check "$(printf '   a\tb\nx  y\n   z')" '
    print -x3 "\ta\tb"
    print -X3 "x\ty\n\tz"'

check 'log.a log.b
empty' '
    print stale > log.b
    : > log.{a,b}
    print log.*
    [[ ! -s log.b ]] && print empty'

check 'src/red.c src/blue.c
3' '
    set -- red blue
    print src/$^@.c
    set -- "one two" three
    words=($=@)
    print $#words'

mkdir -p real/sub
ln -s real/sub nested
check 'real/out' '
    dest=nested/../out
    print ${dest:P:t2}'

check '1:two:%
~/real
$tag:one
ok:one' '
    psvar=(one two)
    false
    print -P "%?:%2v:%%"
    HOME=$PWD
    cd real
    print -P "%~"
    setopt promptsubst
    tag=ok
    fmt="\$tag:%v"
    print ${(%)fmt}
    print ${(%%)fmt}'

check 'log.a
log.a log.b' '
    print log.*(Y1)
    print log.*(Y1^Y)'

check 'log.b log.z
name_a name_b' '
    print log.*(:s/a/z/)
    print log.*(:s/log/name/:s/./_/)'

check '65 90 2 32
98 16' '
    letter=Alpha
    print $(( #letter )) $(( ##Z )) $(( ##\C-b )) $((## ))
    letter=beta
    print $(( #letter )) $(( 16#10 ))'

check 'ok
failed:1
%(?.yes.no)' '
    true
    print -P "%(?.ok.bad)"
    false
    print -P "%(?.ok.%(1?|failed:%?|other))"
    print -P "%%(?.yes.no)"'

check '4 0
1' '
    print -n "x\0y\0" | read -r data
    ch=$data[2]
    print ${#data} $(( #ch ))
    print "a\0b" | read -d "" data
    print ${#data}'

check '12 1024 125. 7' '
    size_limit=7
    print $(( 0b10_10 + 2 )) $(( 1_024 )) $(( 1_2.5e1 )) $(( size_limit ))'

# the trace of the first command of a subshell, a pipeline, a job and a command substitution (sorted: what runs at the
# same time is traced in any order; zsh 5.9 prints the same, t/zsh/cases/xtrace_strands.zsh)
for form in '(print a)' 'print a | cat' 'print a & wait' 'print $(print a)'; do
    case $form in
        '(print a)') want='+1> print a';;
        *cat) want='+1> cat
+1> print a';;
        *wait) want='+1> print a
+1> wait';;
        *) want='+1> print a
+1> print a';;
    esac
    check "$want
a" "(set -x; $form) 2>&1 | sed 's/^+.*:1>/+1>/' | LC_ALL=C sort"
done
[ "$(env SHELLOPTS=xtrace "$z" --dialect zsh -c '(print a)' 2>&1 | sed 's/^+.*:1>/+1>/')" = '+1> print a
a' ] || { echo 'the trace of a subshell with SHELLOPTS=xtrace' >&2; exit 1; }

echo "ok zsh script compatibility"
