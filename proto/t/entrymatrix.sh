#!/bin/sh
# SPDX-License-Identifier: MIT
set -eu
D=$(realpath "${1:-$(dirname "$0")/../build/dsh}")
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cd "$dir"
export DSH_TEST_LUA=1
bad=0
probe() {
  mode=$1
  shift
  status=0
  got=$("$@" 2>&1) || status=$?
  label="$entry $lang ${flag:-trusted} $mode"
  # Compatibility CLIs parse their own options. Check refusals too, including
  # jq (an applet) and Lua (explicit --dialect only). Unknown names refuse all input.
  want=0
  case $lang/$entry/$flag/$mode in
    lua/dialectsh-lua/*|dsh/dialectsh-dsh/*) want=127;;
    bash/dialectsh-bash/--untrusted/*|make/dialectsh-make/--untrusted/*|just/dialectsh-just/--untrusted/*) want=2;;
    zsh/dialectsh-zsh/--untrusted/*|ninja/dialectsh-ninja/--untrusted/*|task/dialectsh-task/--untrusted/*) want=1;;
    zsh/dsh/--untrusted/*|python/*/--untrusted/*|lua/dsh/--untrusted/*|lua/dialectsh/--untrusted/*) want=2;;
    jq/dialectsh-jq//*) ;;
    jq/*) want=2;;
    ninja/dialectsh*/*/command|ninja/dialectsh*/*/stdin) want=1;;
    task/dialectsh*/*/stdin) want=100;;
    task/dialectsh*//command) want=200;;
    make/dialectsh*/*/command|just/dialectsh*/*/command) want=2;;
    just/*/--untrusted/*|ninja/*/--untrusted/*|task/*/--untrusted/*) want=2;;
  esac
  case $got in
    *"stack traceback"*|*".lua:"*) ;;
    *)
      if [ "$status" = "$want" ] && [ -n "$got" ]; then
        case $status/$got in
          0/hello|0/*'
hello') echo "ok $label"; return;;
          0/*) ;;
          *) echo "ok $label (refused $status)"; return;;
        esac
      fi;;
  esac
  echo "BAD $label expected $want got $status $got"
  bad=1
}
for lang in sh bash zsh nu dsh python lua make just ninja task jq; do
  case $lang in
    sh|bash|zsh) code='echo hello';;
    nu) code='print hello';;
    dsh) code='println("hello")';;
    python|lua) code='print("hello")';;
    make) code='all: ; @echo hello';;
    just) code='default:
    @echo hello';;
    ninja) code='rule say
  command = echo hello
build hello: say
';;
    task) code='version: "3"
tasks:
  default:
    cmds:
      - echo hello';;
    jq) code='"hello"';;
  esac
  printf '%s\n' "$code" >script
  case $lang in
    just) cp script justfile;;
    task) cp script Taskfile.yml;;
  esac
  for entry in dsh dialectsh dialectsh-"$lang"; do
    [ -e "$entry" ] || ln -s "$D" "$entry"
    for flag in '' --untrusted; do
      set -- "./$entry" $flag
      case $entry in dsh|dialectsh) set -- "$@" --dialect "$lang";; esac
      case $entry/$lang in
        dialectsh-jq/jq)
          probe command "$@" -c -nr "$code" </dev/null
          probe file "$@" -nr -f script </dev/null
          probe stdin "$@" -r . <script
          continue;;
      esac
      probe command "$@" -c "$code" </dev/null
      case $entry/$lang in
        dsh/*) ;;
        */task) set -- "$@" --taskfile;;
        */make|*/just|*/ninja) set -- "$@" -f;;
      esac
      probe file "$@" script </dev/null
      case $entry/$lang in
        dsh/*) ;;
        */task|*/make|*/just|*/ninja) set -- "$@" -;;
      esac
      probe stdin "$@" <script
    done
  done
done
exit "$bad"
