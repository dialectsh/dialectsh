-- SPDX-License-Identifier: MIT
-- the dsh input mode without a terminal: kinds of lines, session names, completion (trusted `lua` dialect; cwd = an empty directory). MIT
local P=R.need("../dsh/prompt") local fe=R.frontend("dsh") local N,BAD=0,0
local function bad(...) BAD=BAD+1 print("BAD",...) end
local S=R.newstate() R.cur=S S.vars.PATH={v="/usr/bin:/bin",x=true} S.vars.HOME={v=vp.getcwd(),x=true} S.vars.API_KEY={v="zzz",x=true} S.dialect="dsh"
local ses=P.start(S)
-- kinds: rules 1-4 of spec/10-dsh.md "The prompt"
local names={xs="val",n="var",f="fun"}
for b,w in pairs{["val x = 1"]="stmt",["var y"]="stmt",["fun g() = 1"]="stmt",["if (true) println(1)"]="stmt",["for (i in 0..2) println(i)"]="stmt",["while (false) { }"]="stmt",["try { } finally { }"]="stmt",["throw 1"]="stmt",
  ["= 1 + 2"]="value",["  = xs"]="value",["xs.add(1)"]="stmt",["xs[0] = 2"]="stmt",["n = 3"]="stmt",["n += 1"]="stmt",["n++"]="stmt",["n--"]="stmt",["f(1)"]="stmt",["xs?.size"]="stmt",
  ["env.FOO = \"b\""]="stmt",["env.PATH"]="stmt",["args[0]"]="stmt",["env FOO=1 ls"]="run",["envx.a"]="run",["n == 1"]="run",["n --help"]="run",["n x"]="run",["xs"]="run",["ls -l"]="run",["echo val"]="run",["val=1 env"]="run",["valx"]="run",["other.x"]="run",["iffy"]="run",["n --"]="run",["sql { select 1 }"]="stmt",["re(x) {"]="stmt",["sh{"]="stmt",["run { ls }.lines()"]="stmt",["sql x"]="run",["fun"]="stmt",["when (n) { }"]="stmt",["n=1 env"]="run",["n=1"]="run",["n= 1"]="run",["n +=1"]="stmt",[": n = 1"]="stmt",["data class P(val x)"]="stmt",["data class"]="run",["data x"]="run",[":xs.add(1)"]="stmt",["  : 1"]="stmt"} do
  N=N+1 local k=fe.linekind(b,names) if k~=w then bad("kind",("%q"):format(b),"want "..w,k) end end
-- rule 3 for the prelude names of spec/16 (L5): a name followed by '.' or '(' is dsh; alone or with words a command
for b,w in pairs{['http.get("x")']="stmt",["script.dir"]="stmt",["uuid()"]="stmt",["math.max(1, 2)"]="stmt",['File("x")']="stmt",["Bytes.of(1)"]="stmt",
  ["http --help"]="run",["uuid"]="run",["digest x"]="run",["sel { .a }"]="stmt",["cli(args) {"]="stmt",
  ["script.sh arg"]="run",["http.server 8000"]="run",["math.py"]="stmt",["script.dir.length"]="stmt",["uuid.sh x"]="run"} do
  N=N+1 local k=fe.linekind(b,names) if k~=w then bad("kind16",("%q"):format(b),"want "..w,k) end end
-- soft block names (L7): a session name sel makes sel { } a lambda call, so a command line by rule 4
N=N+1 do local k=fe.linekind("sel { .a }",{sel="val"}) if k~="run" then bad("soft sel declared",k) end end
-- one pass (spec/16 L7): cli(...) reads its arguments once, so every span is there once, also a block's and those
-- inside ${ }: the same line with another name gives as many
for _,src in ipairs{"println(cli(xs, 1))\nfun cli(a, b) = a","val o = cli(args) { -v }\nprintln(o)","println(sel(1))\nfun sel(x) = x",
    'println(cli("a", re { a+ }, 3))\nfun cli(a, b, c) = a','println(cli("a ${xs.size + 1} b", 2))\nfun cli(a, b) = a'} do N=N+1
  local ev=fe.tool(src)
  local seen={}
  for _,x in ipairs(ev) do
    local k=x[1].."@"..x[2].."-"..tostring(x[3])
    if seen[k] then
      bad("span twice",("%q"):format(src),k)
    end seen[k]=true
  end
  if not src:find("cli(args)",1,true) then
    local ev2=fe.tool((src:gsub("cli","clj")))
    if #ev2~=#ev then
      bad("spans lost",("%q"):format(src),#ev,#ev2)
    end
  end
end
-- owned objects: only a source with a close is owned; a drain is linear and runs
-- every close; a terminal operation and a for loop with two names close theirs
do local DM=R.need("dsh") local q=DM.ext("dseq") local r=DM.newowner() local was=DM.owner DM.owner=r
  local closed=0 local function src(k) local i=0 return q.seq(q.source(function() if i<k then i=i+1 return true,i end end,function() closed=closed+1 end)) end
  N=N+1 local plain=q.oflist(DM.newlist()) if r.n~=0 then bad("a list source is owned",r.n) end
  N=N+1
  for _=1,20000 do
    src(1)
  end
  local t0=os.clock()
  local k=DM.drain(r)
  if k~=20000 or closed~=20000 or r.n~=0 then
    bad("drain",k,closed,r.n)
  end
  if os.clock()-t0>1 then
    bad("drain is slow",os.clock()-t0)
  end
  N=N+1 closed=0 local s=src(3) DM.D.m(s,"toList") if closed~=1 or r.n~=0 then bad("toList closes",closed,r.n) end
  N=N+1 closed=0 s=src(3) local ok=pcall(DM.D.m,s,"forEach",function() error("x") end) if ok or closed~=1 then bad("forEach error closes",closed) end
  N=N+1 closed=0 s=DM.D.m(src(3),"map",function(x)
    return DM.newlist()
  end)
  for _,a,b in DM.D.eachn(2,DM.D.m(src(2),"map",function(x)
    local l=DM.newlist() l.n=2 l[1],l[2]=x,x return l
  end)) do
    break
  end
  if closed~=1 then
    bad("eachn forwards the closer",closed)
  end
  DM.drain(r) DM.owner=was end
-- the options box is checked where the call arrives: a forged one through the plain method call
do local DM=R.need("dsh") local d=DM.D
  N=N+1 local ok,e=pcall(d.m,"x","trim",d.N("a",1)) if ok or not tostring(e):find("trim takes no options",1,true) then bad("forged box on trim",ok,e) end
  N=N+1
  local l=DM.newlist() ok,e=pcall(d.m,l,"joinToString",d.N("sep",","))
  if ok or not tostring(e):find("no option 'sep'",1,true) then
    bad("forged box on joinToString",ok,e)
  end
end
-- refused in run { }: the statement words
for _,w in ipairs{"val","var","fun","try","throw","if","for","while"} do
  N=N+1
  local ok,e=pcall(fe.runline,w.." x")
  if ok or not tostring(e.m):find("E19") then
    bad("refused",w,ok and "ran" or e.m)
  end
end
-- states
for b,w in pairs{["fun f() {"]="more",["val l = [1,"]="more",["val s = \"\"\"a"]="more",["val x = 1"]="ok",["= 1 +"]="more",["="]="error",["= 1 2"]="error",["val x ="]="more",["ls"]="ok",["echo 'a"]="more",["val 1"]="error"} do
  N=N+1
  local s=P.state(S,b)
  if s~=w then
    bad("state",("%q"):format(b),"want "..w,s)
  end
end
-- one output line per source line, also with session names
for _,src in ipairs{"fun f(a) {\n  val b = a\n  return b\n}","val (p, q) = [1,\n 2]","= [1,\n 2].map {\n it }","xs.add(\n1)","for (i in xs) {\n run { echo $i }\n}","echo ${xs\n.size}","fun tr(a) {\n  for (i in xs) {\n    try {\n      if (i == a) continue\n      return i\n    } catch (e) {\n      break\n    }\n  }\n  return 0\n}"} do
  N=N+1
  local ok,code=pcall(fe.promptline,src,names)
  if not ok then
    bad("lines compile",("%q"):format(src),code.m)
  elseif select(2,code:gsub("\n",""))>select(2,src:gsub("\n",""))+1 then
    bad("lines",("%q"):format(src),("%q"):format(code))
  end
end
-- running lines: names and values live on
local out={}
local d=ses.E.__d
local pl=d.println d.println=function(...)
  local t={}
  for i=1,select("#",...) do
    t[i]=R.need("dsh").str((select(i,...)))
  end out[#out+1]=table.concat(t," ")
end
local function run(l) S.st=0 P.execute(S,l) return S.st end
-- Prompt cd uses command-word quoting, including adjacent pieces and escaped punctuation.
do local base=vp.getcwd()
  run([[mkdir 'my dir' 'space ' '~' 'cash$' 'a"b' "a'b" 'a\b' 'a;|&<>(){}']])
  run([[mkdir -p 'app/blog/[slug]' app/blog/s '{{cookiecutter.project_slug}}']])
  run([[mkdir -p 'api/{id?}' 'routes/{*path}' '~archive']])
  for _,c in ipairs{
      {"cd app/blog/[slug]","app/blog/[slug]"},
      {"cd {{cookiecutter.project_slug}}","{{cookiecutter.project_slug}}"},
      {"cd api/{id?}","api/{id?}"}, {"cd routes/{*path}","routes/{*path}"}, {"cd ~archive","~archive"},
      {[[cd "my dir"]],"my dir"}, {[[cd my\ dir]],"my dir"}, {[[cd 'my dir']],"my dir"},
      {[[cd my" dir"]],"my dir"}, {[[cd "my"' dir']],"my dir"}, {[[cd "my dir"/..]],""},
      {[[cd "my dir/.."]],""}, {[[cd my\ dir/..]],""}, {[[cd space\ ]],"space "},
      {[[cd "a\"b"]],'a"b'}, {[[cd a\'b]],"a'b"}, {[[cd "a\\b"]],[[a\b]]},
      {[[cd "cash\$"]],"cash$"}, {[[cd 'a;|&<>(){}']],"a;|&<>(){}"},
      {[[cd '~']],"~"}, {[[cd "~"]],"~"}, {[[cd \~]],"~"}, {[[cd ~]],""},
      {[[cd ~/"my dir"]],"my dir"}, {[[cd]],""}} do
    assert(vp.chdir(base)) N=N+1
    local st=run(c[1]) local expected=base..(c[2]~="" and "/"..c[2] or "")
    if st~=0 or vp.getcwd()~=expected then bad("cd quoting",c[1],st,vp.getcwd(),"want "..expected) end end
  assert(vp.chdir(base))
  for _,line in ipairs{[[cd ""]], [[cd "my dir" extra]], [[cd "my dir"; pwd]], [[cd "$HOME"]], [[cd "my dir]]} do
    N=N+1 if run(line)==0 or vp.getcwd()~=base then bad("cd invalid argument",line,S.st,vp.getcwd()) end end
  N=N+1 if P.state(S,[[cd "my]])~="more" then bad("cd unfinished quote continues") end
  for _,line in ipairs{[[cd "my dir"]], [[cd my\ dir]], [[cd 'my dir']]} do
    N=N+1 local ok,e=pcall(fe.runline,line)
    if ok or not tostring(e.m):find("[E19]",1,true) then bad("script cd stays refused",line) end end end
local function want(what,l,v)
  N=N+1 out={}
  local st=run(l)
  local got=table.concat(out,"|")
  if got~=v then
    bad(what,("%q"):format(l),"want "..("%q"):format(v),"got "..("%q"):format(got),"status "..st)
  end
end
run("val xs = [1, 2]") run("var n = 10") run("fun twice(x) = x * 2") run("val m = [a: 1, bee: \"b\"]")
want("persist","= xs","[1, 2]") want("call","= twice(n)","20") want("assign","n += 5","") want("assigned","= n","15") want("method","xs.add(3)","") want("list","= xs.size","3")
want("in ${ }","echo ${twice(xs.size)} > o","") want("file",'= run { cat o }',"6") want("$name in run","echo $n > o2","") want("file2","= run { cat o2 }","15")
N=N+1
if run("fun add(a, b) {\n  a + b\n}")~=2 then
  bad("multi-line fun: a lost value is D23")
end run("fun add2(a, b) {\n  return a + b\n}") want("use it 2","= add2(1, 2)","3")
run("fun ar(a, b = 1) = a + b") N=N+1 if run("= ar(1, 2, 3)")~=2 then bad("arity on a later line: D8") end want("arity ok","= ar(4)","5")
-- hoisting at the prompt: a line runs in order; a function named before its definition is D26,
-- one named in another function's body before it is a stub that says so when called too early
N=N+1 if run("println(hz()); fun hz() = 1")~=2 then bad("same-line use before definition: D26") end
N=N+1 if run("fun ha() = hb(); println(ha()); fun hb() = 1")==0 then bad("same-line call through a body before the definition") end
run("fun hc() = hd(); fun hd() = 7") want("same-line mutual ok","= hc()","7")
run("fun hk() = 1") N=N+1
if run('fun hj() = hk(); throw "boom"; fun hk() = 2')==0 then
  bad("throw before a redefinition")
end want("an earlier line's function stays","= hk()","1")
want("an earlier line's function until redefined","fun hm() = hk(); println(hm()); fun hk() = 3","1") want("redefined","= hk()","3")
run("data class PQ(val a)") want("is: a data class of an earlier line","= PQ(1) is PQ","true") want("is: a kind","= [1] is List","true")
run("data class PR(val x)") run("fun mkr() = PR(1); fun chkr(v) = v is PR") run("data class PR(val x, val y = 2)") want("is follows a redefined class","= chkr(mkr())","true")
-- a command not found that is a session name, or an sh word: a hint
do local w2, said = vp.write, {} vp.write = function(fd, t, ...) if fd == 2 then said[#said + 1] = t end return w2(fd, t, ...) end
  run("val nn = 1") run("nn == 1") run("then x") run("nosuchcmd-x")
  vp.write = w2 local all = table.concat(said)
  N=N+1
  if not all:find("hint: 'nn' is a dialectsh script name here", 1, true) or not all:find("For its value write = nn == 1", 1, true) then
    bad("hint for a session name", all)
  end
  N=N+1 if select(2, all:gsub("hint:", "")) ~= 1 then bad("no hint for other commands", all) end end
-- a line that is only a value says once how to see it; a number first is not a command
for l, w in pairs{["xs.size"]=true, ["xs[0]"]=true, ["xs.sum()"]=true, [": xs.size"]=false, ["n = 1"]=false, ["f(1)"]=false} do N=N+1
  local ok, code = pcall(fe.promptline, l, names)
  if not ok or (code:find("__d.probe(", 1, true) ~= nil) ~= w then
    bad("probe", l, ok and code or code.m)
  end
end
do local w2, said = vp.write, {} vp.write = function(fd, t, ...) if fd == 2 then said[#said + 1] = t end return w2(fd, t, ...) end
  run("2 + 3") vp.write = w2 local all = table.concat(said)
  N=N+1 if not all:find("hint: for a value write = 2 + 3", 1, true) then bad("hint for a number first", all) end end
want("map","= m.bee","b") want("null","= m.nope","null") want("redeclare","val xs = \"text\"","") want("redeclared","= xs.length","4")
N=N+1 if run("xs = 1")~=2 then bad("val assign is D4") end
N=N+1 if run("= nosuch")~=2 then bad("unknown name") end
want("failed line keeps no name","val q = 1 / 0","") N=N+1 if ses.names.q then bad("q declared") end
want("statement words","for (i in 0 until 2) println(i)","0|1")
want("if","if (n > 3) println(\"big\") else println(\"small\")","big")
want("lambda over session","= [1, 2].map { it + n }","[16, 17]")
want("destructure","val (a1, b1) = [7, 8]","") want("destructured","= a1 + b1","15")
want("keyword name","val end = 3","") want("keyword name used","= end + 1","4")
-- completion
local function comp(b) local r=P.complete(S,b,#b+1) local o={} if r then for i,x in ipairs(r.items) do o[i]=x.text end end return o,r end
local function has(b,w)
  N=N+1
  for _,x in ipairs((comp(b))) do
    if x==w then
      return
    end
  end bad("complete",("%q"):format(b),"no "..w,table.concat(comp(b)," ",1,math.min(8,#comp(b))))
end
local function hasnt(b,w) N=N+1 for _,x in ipairs((comp(b))) do if x==w then bad("complete",("%q"):format(b),"has "..w) end end end
run("val ys = [1]") run("val re1 = re { a+ }") run("val mp = [alpha: 1]") run('sql { create table pets (name text, legs integer) }')
has("ys.","add(") has("ys.joi","joinToString(") has("ys.","size") hasnt("ys.","trim(") has("xs.","trim(") has("xs.","length") has("mp.","alpha") has("mp.","containsKey(") has("re1.","findAll(") has("re { x }.","matches(")
has("run { ls }.","lines(") has("= ys.","map(") has("= tw","twice") has("val z = tw","twice") has("= pri","println") has("echo ${ys.","size") has("echo ${tw","twice") has("echo $ys","ys") has("= \"abc\".","uppercase(") do
  local r = P.complete(S, 'ys.joi(", ")', 7) N=N+1
  if not (r and r.items[1] and r.items[1].text == "joinToString") then
    bad("complete", "before (", r and r.items[1] and r.items[1].text)
  end
end hasnt("mp.","alpha(") hasnt("ys.","size(") has("ys.","size") has("= ys.","let(") has("= ys.","windowed(")
has("= env.HO","HOME") has("= sqlite.","open(") has("val r = sql { select * from p","pets") has("val r = sql { select le","legs")
if vp.access("/usr/bin/git","x") or vp.access("/bin/git","x") then
  has("val t = run { gi","git")
else
  print("skip dsh prompt: completing a command name to git needs git installed")
end hasnt('= "ys.',"add") has("for (i in y","ys") has("y","ys")
do local _,r=comp("= env.API") N=N+1 if not r or r.items[1].desc~="(hidden)" then bad("secret shown") end end
-- spec/16 objects: registered types, lazy prelude objects, a constructor call before '.'
has("= math.","sqrt(") has("= math.","PI") has("= http.","get(") has("= http.","client(") has('= File(".").',"readText(") has('= File(".").',"name") has('val f = File("a/b").',"parent")
has("= File.","createTemp(") has("= Random.","nextInt(") has("= Random(1).","nextInt(") has("= SecureRandom.","token(") has("= Bytes.","of(") has("= script.","dir") has("= sqlite.","open(")
hasnt('= nosuch(".").',"readText(") hasnt('= x.File(".").',"readText(")
-- numbers: the runtime's own methods; a list's indices; a map read from data refuses size, keys, values and entries
run("val nn = 5") run('val jm = "{\\"a\\": 1}".parseJson()') run("val pm = [a: 1]")
for _,n in ipairs{"toLong(","roundToLong(","compareTo(","utcText(","localText(","offsetText(","toJson(","toInt("} do has("= nn.",n) end
has("= ys.","indices") has("= jm.","a") has("= jm.","getOrDefault(") hasnt("= jm.","size") hasnt("= jm.","keys") has("= pm.","size") has("= pm.","keys")
-- parity with the compiler and the runtime, so the tables cannot drift again: every prelude name and block completes
-- with its own description; every keyword the compiler marks is offered; every number method and list property works
do local DM=R.need("dsh")
  for n in pairs(fe.prelude) do N=N+1 local _,r=comp("= "..n) local ok=false
    for _,x in ipairs(r and r.items or {}) do if x.text==n and x.desc~="prelude" then ok=true end end
    if not ok then bad("prelude name not completed or not described in lib/dsh/prompt.lua",n) end end
  for n in pairs(fe.blocks) do has("= "..n,n) end
  local src="data class P(val a)\nfun f(x) {\n  var i = 0\n  do { i++ } while (false)\n  while (true) { break }\n  for (k in [1]) { continue }\n  try { throw \"e\" } catch (e) { } finally { }\n  if (x is P) return true else return false\n}\nval w = when (1) { 1 -> null; else -> false }\n"
  src=src..(io.open(os.getenv("PROTO").."/examples/tour.dsh"):read("a"))
  local kw={} for _,x in ipairs(fe.tool(src)) do if x[1]=="kw" then kw[src:sub(x[2],x[3])]=true end end
  for w in pairs(kw) do has("= "..w,w) end
  N=N+1 if not (kw["do"] and kw.when and kw.is and kw.class) then bad("keyword sample: the compiler marks other words now") end
  local _,r=comp("= nn.") local o={} for _,x in ipairs(r.items) do o[x.text:gsub("%($","")]=true end
  for n in pairs(DM.NUMM) do N=N+1 if not o[n] then bad("number method not completed",n) end end
  local l=DM.newlist()
  for _,x in ipairs(({comp("= ys.")})[2].items) do
    if x.desc=="property" then
      N=N+1
      if not pcall(DM.D.get,l,x.text) then
        bad("list property completed but refused",x.text)
      end
    end
  end
  for _,n in ipairs{"size","lastIndex","indices","first","last","isEmpty","length","count"} do if pcall(DM.D.get,l,n) then has("= ys.",n) end end end
-- startup file: statements and run lines in the session; a bad statement ends only itself
do
  local f=io.open("init.dsh","w") f:write('// c\n#!x\nval ivar = 4\nfun ifun(x) {\n  return x + ivar\n}\n= nosuch\nval bad1 = [1].get(4)\necho ran > io\nabbr("gco", "git checkout")\nval after = ifun(1)\n') f:close() P.init(S,"init.dsh")
  want("init val","= after","5") want("init run line",'= run { cat io }',"ran") N=N+1 if ses.names.bad1 then bad("init: failed val declared") end
  P.init(S,"no-such-init.dsh") N=N+1 if S.st~=0 then bad("init: missing file") end end
-- abbreviations: first word of a run line, at the cursor
for b,w in pairs{["gco"]="git checkout",["  gco x"]="  git checkout x",["gcox"]=false,["echo gco"]=false,["val gco = 1"]=false} do
  N=N+1
  local c=b:find("gco",1,true)+3
  if b=="gcox" then
    c=5
  end
  local got=P.expand(S,b,c) or false
  if got~=w then
    bad("expand",("%q"):format(b),w,got)
  end
end
run('abbr("gco")') N=N+1 if P.expand(S,"gco",4) then bad("abbr erased") end
N=N+1 if run('abbr("two words", "x")')==0 then bad("abbr name checked") end
-- history: Up with text typed holds it; starting with it first, this directory first; newest first; one of each
do local H=R.need("../edit/history") local h=H.open(nil) h.dir="/here"
  for _,x in ipairs{{"make test","/here"},{"xmake","/here"},{"make all","/else"},{"make test","/else"},{"cmake ..","/else"},{"ls","/here"}} do
    h:add(x[1],x[2])
  end
  local o={} for _,x in ipairs(h:matches("make")) do o[#o+1]=x[1].."@"..x[2] end N=N+1
  if table.concat(o,",")~="make test@1,make all@1,xmake@2,cmake ..@2" then bad("history matches",table.concat(o,",")) end
  N=N+1
  local a,at=h:older("make")
  local b=h:older("?")
  local c=h:newer()
  local z=h:newer()
  if a~="make test" or at~=1 or b~="make all" or c~="make test" or z~="make" then
    bad("older/newer",a,at,b,c,z)
  end
  h:reset() N=N+1 if h:older("")~="ls" or h:older("")~="cmake .." then bad("empty line: newest first") end end
-- never raises
math.randomseed(3) local ch={"val ","= ","xs",".","(",")","{","}","[","]","\"","${","$","run {","sql {"," ","\n","1","+","=","ys","re {","'"}
for k=1,3000 do local t={} for i=1,math.random(10) do t[i]=ch[math.random(#ch)] end local x=table.concat(t) local c=math.random(1,#x+1) N=N+2
  local ok,r=pcall(P.spans,S,x,c)
  if not ok then
    bad("spans",("%q"):format(x),r)
    break
  end
  for _,sp in ipairs(r) do
    if sp[2]<1 or sp[3]>#x or sp[2]>sp[3] then
      bad("span",("%q"):format(x),sp[1],sp[2],sp[3])
    end
  end
  ok,r=pcall(P.complete,S,x,c) if not ok then bad("complete",("%q"):format(x),r) break end end
-- Ctrl-R owns pasted text. An abort or a failed search must leave the draft editable.
do
  local h = R.need("../edit/history").open(nil)
  h:add("echo café", "/")
  local e = R.need("../edit/editor").new{history=h, enter=function() return "run" end}
  e:set("draft", 3)
  e:key("search")
  e.pend = "\27[200~caf"
  e:feed()
  e.pend = "é\r\n\27[201~"
  e:feed()
  N=N+1
  if e.search ~= "café" or not e.menu or #e.menu.items ~= 1 then bad("search paste") end
  e:key("abort")
  N=N+1
  if e.search or e.buf ~= "draft" or e.cur ~= 3 then bad("abort search") end
  e:key("search")
  e:text("missing")
  N=N+1
  if e:enter() or e.search or e.buf ~= "draft" or e.cur ~= 3 then bad("failed search") end
end
do
  local e = R.need("../edit/editor").new{}
  for _, text in ipairs{"éé", "漢", "e\u{301}e\u{301}"} do
    e:set("abcde\n"..text)
    e:key("up")
    N=N+1
    if e.cur ~= 3 then bad("up by columns", text, e.cur) end
    e:key("down")
    N=N+1
    if e.cur ~= #e.buf+1 then bad("down by columns", text, e.cur) end
  end
end
-- Process completion includes descriptions and excludes other users.
do
  local C=R.need("../edit/complete")
  local items=C.kind("pid",{}, {})
  local e = R.need("../edit/editor").new{}
  N=N+1
  if e:common{{text="123",kind="pid"},{text="124",kind="pid"}} ~= "" then bad("partial pid") end
  local last=math.huge
  for _,it in ipairs(items) do
    N=N+1
    local status=C.readall("/proc/"..it.text.."/status")
    local own=C.readall("/proc/self/status")
    if status and status:match("Uid:%s*(%d+)")~=own:match("Uid:%s*(%d+)") then
      -- (it may have changed its user, or its number may be another's, since it was listed: then it is no longer)
      for _,again in ipairs(C.kind("pid",{}, {})) do
        if again.text==it.text then bad("pid owner",it.text) end
      end
    end
    if it.kind~="pid" or not it.desc or it.desc=="" or it.started>last then bad("pid description/order",it.text) end
    last=it.started
  end
  local spec=C.spec("rm")
  for _,opt in ipairs(spec.opts) do
    N=N+1
    if not opt.text then bad("rm description",opt[1]) end
  end
end
-- Continuation spacing is display-only and follows delimiter tokens, not quoted text.
for src, want in pairs{["if (true) {\n"]="  ", ["println(\n"]="  ",
    ["if (true) { println(\n"]="    ", ['println("{")\n']="", ["if (true) { }\n"]=""} do
  N=N+1
  local got=P.indent(src)[#src]
  if got ~= want then bad("indent",src,got,#want) end
end
do
  local src='if (true) {\nprintln(\n"${1}")\nrun {\necho ok\n}\n}\n'
  local padding=P.indent(src)
  local expected={2,4,2,4,4,2,0}
  local i=1
  for p in src:gmatch("()\n") do
    N=N+1
    if padding[p] ~= (" "):rep(expected[i]) then bad("paste indent",i,padding[p]) end
    i=i+1
  end
end
do
  local H=R.need("../edit/history") local h=H.open(nil)
  for i=1,21 do h.list[i]={cmd="cmd"..i} end
  local write=vp.write local out
  vp.write=function(fd,t) if fd==1 then out=out..t end return #t end
  local function listing(arg, first, last, nonum)
    N=N+1
    out=""
    local st=h:command(arg,true)
    local want={}
    for i=first,last,first<=last and 1 or -1 do
      want[#want+1]=(nonum and "" or i).."\t cmd"..i.."\n"
    end
    if st~=0 or out~=table.concat(want) then bad("fc",arg,st,out) end
  end
  listing("-l",5,20)
  listing("-ln",5,20,true)
  listing("-l -3",18,20)
  listing("-l 10 20",10,20)
  listing("-l -5 -1",16,20)
  listing("-ln -2 -1",19,20,true)
  listing("-l -1 -3",20,18)
  listing("-l 0",20,20)
  listing("-l 21 3",1,3)
  listing("-n -l -- -2",19,20,true)
  vp.write=write
end
d.println=pl
print((BAD==0 and "ok" or "BAD").." dsh prompt "..N.." checks, "..BAD.." bad")
if BAD>0 then R.throw("exit",1) end
