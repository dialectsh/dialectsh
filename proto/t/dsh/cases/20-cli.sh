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
