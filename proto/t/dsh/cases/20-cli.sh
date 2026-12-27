# SPDX-License-Identifier: MIT
t shard-worker 'b b d/0' -j2 --worker=1 a 'b b' c d < "$H/examples/scripts/shard.dsh"
t shard-dashes '-case/0' -- -case other < "$H/examples/scripts/shard.dsh"
t cli-choice-word 'json-lines/0' <<'E'
println(cli(args) { --format F: choice(json-lines|csv) = json-lines }.format)
E
t cli-choice-empty 's:3:25: cli: a choice is a word: choice(tar|zip) [C4]/2' <<'E'
val o = cli(args) {
  --[no-]push = true
  --channel NAME: choice(stable||beta) = stable
}
E
t cli-embedded-quote 's:3:20: cli: a quoted default is literal text, so its $ would stay as written; for a computed one write = ${ "…${env.X}…" } [C4]/2' <<'E'
val name = "team"
val o = cli(args) {
  --subject TEXT = "Hello \"$name\""
}
E
tb cli-computed-line 's:4: cli: the default of --replicas is an integer (0), not an Int from 1 to 20/1' <<'E'
val workers = 0
val o = cli(args) {
  usage "scale [options]"
  --replicas N: int(1..20) = ${workers}
}
E
t cli-empty-path 's:2:3: cli: a file default cannot be empty; use "." for the current directory [C4]/2' <<'E'
val options = cli(args) {
  --input FILE: file = ""
}
E
tb cli-file-line 's:3: cli: the default of --out: File("~/x"): '\''~'\'' is not expanded in a path (this would name "~" in the current directory); '\
'write File(env.HOME) / "x" (for a name that starts with '\''~'\'': File("./~/x"))/1' <<'E'
val o = cli(args) {
  --verbose
  --out PATH: file = "~/x"
}
E
# -h is --help for dialectsh, alone, with other letters and after another option, whatever comes on standard input; for
# sh and bash it stays the option hashall
L=$(dirname "$(readlink -f "$D")")/dialectsh
"$L" --help > help.txt 2>&1
dash_h() { # NAME WORD...: what "$L" WORD... prints is --help's, with status 0
  tn=$1
  shift
  if echo 'println("ran")' | timeout 15 "$L" "$@" > got.txt 2>&1 && cmp -s help.txt got.txt; then echo "ok $tn"; else
    echo "BAD $tn: $(head -2 got.txt)"
    bad=1
  fi
}
[ -s help.txt ] || bad=1
dash_h cli-dash-h -h
dash_h cli-dash-h-code -hc 'println("ran")'
dash_h cli-dash-h-letters -eh
dash_h cli-dash-h-untrusted --untrusted -h
dash_h cli-dash-h-dialect --dialect dsh -h
dash_is() { # NAME WANT COMMAND...: its output and status
  tn=$1 tw=$2
  shift 2
  got=$(timeout 15 "$@" 2>&1; echo "/$?")
  check_output
}
dash_is cli-dash-h-sh 'sh h/0' "$L-sh" -hc 'echo sh $-'
dash_is cli-dash-h-bash 'bash hBc/0' "$L-bash" -hc 'echo bash $-'
dash_is cli-dash-h-dialect-sh 'sh h/0' "$L" --dialect sh -hc 'echo sh $-'
dash_is cli-dash-h-argument '[-h]/0' "$L" -c 'println(args)' x -h
