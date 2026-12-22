-- SPDX-License-Identifier: MIT
-- dsh sublanguage `run { … }`: the command language of dsh (spec/10-dsh.md "run { … }: commands"). MIT
-- Parses command words, dollar expansions and pipelines, then emits calls to the command runtime (spec/10 "run").
-- Values come from the host: `$name` and `${ expr }` are dsh.
-- new(H) -> {parse = parse(p0, stmt, openlen, closer) -> block, next position; emit(w, block, i) }
-- H: src, starts, lineof(p), fail(p, code, m, eof), span(kind, a, z, x) or nil,
--    name(n, p) -> frag of the value, expr(p) -> frag, position after the closing '}'  (p at the '{' of '${')
local sub, find, match, rep = string.sub, string.find, string.match, string.rep
local M = {}
local REFUSED = {cd = "use .cwd(dir) on the block", read = "use a dialectsh script value and .input(x)", export = "use env.NAME = v",
    set = "a failure already stops the script",
  source = "not in this version", ["."] = "not in this version", eval = "not in this version", exec = "not in this version",
      exit = "write exit(n) outside run { }; at the prompt, a bare exit", unset = "use env.NAME = null",
  alias = 'use a dialectsh script function; at the prompt, abbr("ll", "ls -l")',
  trap = "use onExit { } for the end of the script, or try { } finally { } around the code", wait = "use val j = run { … }.start() and j.wait()",
      shift = "use args", ["return"] = "use dialectsh script", ["break"] = "use dialectsh script",
  continue = "use dialectsh script", time = "not in this version",
  jobs = "a job is a value: val j = run { … }.start(), then j.wait() or j.kill()", fg = "a job is a value: val j = run { … }.start(), then j.wait()",
  bg = "a job is a value: val j = run { … }.start()"}
-- sh's command lookup builtins: a script asks which(1), a program, which prints the path and fails when there is none
for w in ("command type hash"):gmatch("%S+") do
  REFUSED[w] = "to find a program write run { which NAME }.text() for its path, or run { which NAME >/dev/null }.ok() to test for it"
end
for w in ("if then else elif fi for while until do done case esac function val var fun try throw when"):gmatch("%S+") do
  REFUSED[w] = "use the dialectsh script statement"
end
M.MAXARGS = 16
local function q(s) return (string.format("%q", s):gsub("\\\n", "\\n"):gsub("\r", "\\13")) end
M.q = q

function M.new(H)
  local src, starts, lineof, fail, span = H.src, H.starts, H.lineof, H.fail, H.span
  local BLANK = "^[ \t\r\v\f]*()"
  local CL = "}"                                -- the character that closes the block being read
  local function ch(p) return sub(src, p, p) end
  local parseblock

  local function dollar(p, parts, quoted)       -- p at "$"
    local c = ch(p + 1)
    if span and (c == "(" or c == "{") then span("interp", p, p + 1) end
    if c == "(" then
      if ch(p + 2) == "(" then fail(p, "E16", "no $(( )) arithmetic; write ${ expression }") end
      local b, e = parseblock(p, false, 2, ")")
      parts[#parts + 1] = {t = "val", blk = b, line = lineof(p), quoted = quoted} return e
    elseif c == "{" then
      if find(src, "^%s*}", p + 2) then fail(p, "E16", "empty ${ }") end
      -- ${x?}: null or an empty list gives no argument, an empty text an empty piece; ${x!}: the value may be an option
      local fr, e, maybe, opts = H.expr(p + 1, true)
      parts[#parts + 1] = {t = "val", frag = fr, line = lineof(p), quoted = quoted, maybe = maybe and p, opts = opts and p}
      return e
    end
    local n = match(src, "^[%a_][%w_]*", p + 1)
    if n then
      if span then span("var", p, p + #n, n) end
      local e = p + 1 + #n
      if ch(e) == "?" and not quoted then fail(p, "E17", "unclear: write ${" .. n .. "?} for 'maybe nothing', or \"$" .. n .. "\"? for a pattern") end
      if find(src, "^%.[%w_]", e) or ch(e) == "[" then
        fail(p, "E17", "unclear where the name ends: write ${" .. n .. "}" .. (match(src, "^%.[%w_]+", e) or "[…]") .. " or ${" .. n
            .. (match(src, "^%.[%w_]+", e) or "[…]") .. "}")
      end
      parts[#parts + 1] = {t = "val", frag = H.name(n, p), line = lineof(p), quoted = quoted}
      return e
    end
    if p >= #src then fail(p, "E1", "unfinished command", true) end
    -- "… $1 …" given to sh -c: sh's positional parameter belongs in single quotes, where run { } takes no $
    if quoted and find(c, "[%d@*#]") then
      fail(p, "E16", "'$" .. c .. "' in double quotes: run { } has no positional parameters; for text that sh -c reads put it in single "
        .. "quotes ('… $" .. c .. " …') or write \\$" .. c .. "; the script's arguments are args")
    end
    if quoted then fail(p, "E16", "'$' needs a name, '(' or '{'; a plain dollar is \\$") end
    fail(p, "E16", c == "?" and "no $? here: the prompt shows a failed status ([1] ▷); in code ask the block: run { … }.status()" or find(c,
        "[%d@*#$!]") and "no $" .. c .. " here; use args and .status()" or "'$' needs a name, '(' or '{'; a plain dollar is '$' in single quotes")
  end

  local function maybeat(w) for _, x in ipairs(w) do if x.maybe then return x.maybe end end end   -- where a word has ${x?}
  local function lit(parts, s, quoted)
    local l = parts[#parts]
    if l and l.t == "lit" then
      l.s = l.s .. s l.bare = l.bare and not quoted
    else
      parts[#parts + 1] = {t = "lit", s = s, bare = not quoted}
    end
  end
  -- one word at p; returns {parts}, next position
  local function word(p, literalPath)
    local w, start = {line = lineof(p), at = p}, p
    if span then span("wordat", p, p) end
    while true do
      local c = ch(p)
      if c == "" or find(c, "[ \t\r\v\f\n|;&<>()]") or (c == "}" and CL == "}" and not literalPath) then break end
      local run = match(src, "^[%w_%-%./:=@%+,%%%^\128-\255#!]+", p)
      if run then
        if span then span("part", p, p + #run - 1) end lit(w, run) p = p + #run
      elseif c == "'" then
        local e = find(src, "'", p + 1, true) if not e then fail(p, "E1", "unfinished quote", true) end
        local s = sub(src, p + 1, e - 1) if find(s, "\0", 1, true) then fail(p, "E14", "NUL byte") end
        if span then span("sq", p, e) end lit(w, s, true) w.quoted = true p = e + 1
      elseif c == '"' then
        local q0 = p p = p + 1 lit(w, "", true) w.quoted = true
        while true do
          local s = match(src, '^[^"\\$%z]+', p)
          if s then lit(w, s, true) p = p + #s end
          if span and s then span("dq", p - #s, p - 1) end
          local d = ch(p)
          if d == "" then fail(q0, "E1", "unfinished quote", true)
          elseif d == '"' then p = p + 1 break
          elseif d == "$" then p = dollar(p, w, true)
          elseif d == "\\" then local x = ch(p + 1)
            if x == "" then fail(q0, "E1", "unfinished quote", true) end
            if find(x, '[\\"$`]') then lit(w, x, true) elseif find(x, "%p") or x == " " then lit(w, "\\" .. x, true)
            else fail(p, "E15", "'\\' before " .. (x == "\n" and "a line end" or "'" .. x .. "'") .. "; write \\\\ for a backslash or use single quotes"
              .. ((x == "n" or x == "t") and ": printf '…\\" .. x .. "' passes \\" .. x
                  .. " to printf as typed (in \"…\" dialectsh would read it as a " .. (x == "n" and "line end" or "tab") .. ", sh as a backslash and "
                  .. x .. ")" or ""))
            end
            p = p + 2
          else fail(p, "E14", "NUL byte") end
        end
      elseif c == "$" then
        if ch(p + 1) == "'" then fail(p, "E16", "no $'…'; use ${\"\\n\"} for escapes") end
        p = dollar(p, w, false)
      elseif c == "\\" then local x = ch(p + 1)
        if x == "" then fail(p, "E1", "unfinished command", true) end
        if x == "\n" then if p == start then break end fail(p, "E15", "put a blank before '\\' at the end of the line") end
        if find(src, "^[ \t\r\v\f]+\n", p + 1) then fail(p, "E15", "blanks after '\\' at the end of the line; remove them") end
        if find(x, "[%p \t]") then lit(w, x, true) w.quoted = true p = p + 2 else fail(p, "E15", "'\\' before '" .. x .. "'; quote it") end
      elseif literalPath and (find(c, "[*?%[%]{}]") or (c == "~" and find(src, "^[^/%s]", p + 1))) then
        lit(w, c) p = p + 1
      elseif c == "*" or c == "?" then
        if find(src, "^%*%*", p) then fail(p, "E14", "'**' is not supported") end
        w[#w + 1] = {t = "pat", s = c} w.pat = w.pat or p p = p + 1
      elseif c == "[" then
        local s = match(src, "^%[[!^]?%]?[^%]%s|;&<>()'\"$`\\]*%]", p)
        if s and #s > 2 then w[#w + 1] = {t = "pat", s = s} w.pat = w.pat or p p = p + #s else lit(w, "[") p = p + 1 end
      elseif c == "]" then lit(w, "]") p = p + 1
      elseif c == "{" and ch(p + 1) == "}" then lit(w, "{}") p = p + 2
      elseif c == "~" then
        if p == start then
          if find(src, "^[/ \t\r\v\f\n|;&<>()}]", p + 1) or p == #src then w[#w + 1] = {t = "val", home = true, line = lineof(p)} p = p + 1
          else fail(p, "E14", "~user is not supported; quote the ~") end
        else lit(w, "~") p = p + 1 end
      elseif c == "`" then fail(p, "E14", "no backquotes; use $(…)")
      elseif c == "{" or c == "}" then fail(p, "E14", "no brace expansion; quote '" .. c .. "'")
      else fail(p, "E14", "unexpected character; quote it") end
    end
    if p == start then return nil, p end
    for _, x in ipairs(w) do
      if x.opts and (#w > 1 or w.quoted) then
        fail(x.opts, "E17", "${x!} passes a value or a list as whole words that may be options; it stands alone, not in quotes or with other text")
      end
    end
    if #w == 1 and w[1].t == "lit" then w.text = w[1].s w.plain = not w.quoted and w.text or nil end
    return w, p
  end

  -- p0 at the opener; the block's text starts at p0 + openlen and ends at the matching `closer`
  function parseblock(p0, stmt, openlen, closer)
    local saved = CL CL = closer
    local p = p0 + openlen
    local B = {at = p0, cmds = {}, line = lineof(p0)}
    local form = match(src, "^[ \t\r\v\f]*\n", p) ~= nil
    local indent
    local dashes, lastdash = {}, nil
    local function eofcheck(p) if p > #src then fail(p0, "E1", "unfinished command block", true) end end
    local function lines(p) local crossed = false
      while true do p = match(src, BLANK, p) local c = ch(p)
        if c == "\n" then p = p + 1 crossed = true
        elseif (c == "#" or sub(src, p, p + 1) == "//") and match(src, "^[ \t\r\v\f]*()", starts[lineof(p)]) == p then p = find(src, "\n", p, true) or #src + 1
        else eofcheck(p) return p, crossed end end end

    local function stage(p)
      local st = {items = {}, at = p}
      if span then span("stage", p, p) end
      local cmd, cmdend                           -- cmdend: just after the command word (println( right there is dsh code)
      local function add(i) st.items[#st.items + 1] = i end
      while true do
        p = match(src, BLANK, p)
        local c = ch(p) eofcheck(p)
        if c == "\\" and ch(p + 1) == "\n" then
          p = p + 2 if find(src, "^[ \t\r\v\f]*#", p) then fail(p, "E7", "a comment cannot follow '\\'") end
        elseif c == CL or c == "\n" or c == ";" or c == "|" then break
        else
          local digits = match(src, "^(%d+)[<>]", p)
          if digits or c == "<" or c == ">" or find(src, "^&>", p) then
            local at = p
            if digits and #digits > 1 then fail(p, "E11", "descriptors go from 0 to 9") end
            local fd = digits and tonumber(digits) if digits then p = p + 1 end
            local both = ch(p) == "&" if both then p = p + 1 if ch(p + 1) == ">" then fail(at, "E11", "write >> file 2>&1") end end
            local op = ch(p) p = p + 1 local n = ch(p)
            if span then span("redir", at, p - 1) end
            if op == "<" then
              if n == "<" then
                fail(at, "E11", "no here-documents; use .input(text)")
              elseif n == "(" then
                fail(at, "E11", "no process substitution")
              elseif n == "&" or n == ">" then
                fail(at, "E11", "'<" .. n .. "' is not supported")
              end
            else
              if n == ">" and not both then
                op = ">>" p = p + 1
              elseif n == "(" then
                fail(at, "E11", "no process substitution")
              elseif n == "|" then
                fail(at, "E11", "'>|' is not supported; write >")
              elseif n == "&" and not both then
                local d = match(src, "^(%d)", p + 1)
                if not d or find(src, "^[^ \t\r\v\f\n|;&<>()}]", p + 2) then fail(at, "E11", "after >& a descriptor is expected; for a file write &> file") end
                add{redir = true, fd = fd or 1, op = ">&", target = tonumber(d), line = lineof(at)} p = p + 2 goto next end
            end
            p = match(src, BLANK, p)
            if ch(p) == "#" then fail(p, "E7", "a comment needs its own line; quote the # if it is text") end
            local w, e = word(p)
            if not w then eofcheck(p) fail(at, "E12", "a file name must follow '" .. op .. "'") end
            if w.pat then fail(w.pat, "E12", "a redirect target cannot be a pattern") end
            if maybeat(w) then fail(maybeat(w), "E12", "${x?} is for arguments; a redirect target is one file name") end
            if w.plain and find(w.plain, "^%d+$") then fail(at, "E12", "'" .. w.plain .. "' is a file name here; for a descriptor write >&" .. w.plain) end
            if op == "<" and (w.text == "/dev/stdin" or w.text == "/dev/fd/0") then
              fail(at, "E20", "reopening standard input starts files again; use .input(...)")
            end
            if op == "<" then st.stdin = true end
            add{redir = true, fd = fd or (op == "<" and 0 or 1), op = op, target = w, line = lineof(at)}
            if both then add{redir = true, fd = 2, op = ">&", target = 1, line = lineof(at)} end
            p = e
          elseif c == "&" then fail(p, "E10", ch(p + 1) == "&" and "no &&; use separate commands or: if (run { … }.ok())" or "no &; use run { … }.start()")
          elseif c == "(" then local w = cmdend == p and cmd.plain and match(cmd.plain, "^[%a_][%w_]*$")   -- println("x"): dsh code in a command block
            fail(p, "E14", w and "'" .. w
                .. "(' is not a command: commands take no '('. dialectsh script goes outside run { } (which is not Kotlin's scope function: for x ?: run { … } write an if, or x ?: throw \"…\"); at the prompt, start it with ':'"
                or "unexpected '('; quote it")
          elseif c == "#" then fail(p, "E7", "a comment needs its own line; quote the # if it is text")
          -- `// note` after a command: the dialectsh script comment, which a command would
          -- get as arguments; refused as '#' is there (a line of its own that starts with // or # is a comment)
          -- a /* … */ comment has a blank before its */; a word without one (/*/*/bin) is a glob, as sh reads it
          elseif sub(src, p, p + 1) == "//" or (sub(src, p, p + 1) == "/*" and find(match(src, "^[^\n]*", p), "^/%*.-%s.-%*/")) then
            fail(p, "E7", "a comment needs its own line in a command block; here " .. sub(src, p, p + 1)
                .. " and the words after it would be arguments of the command; for the text quote it: '" .. sub(src, p, p + 1) .. "'")
          else
            local n = not cmd and match(src, "^([%a_][%w_]*)=", p)
            if n then
              local w, e = word(p + #n + 1)
              if w and w.pat then fail(w.pat, "E13", "no pattern in an assignment") end
              if w and maybeat(w) then fail(maybeat(w), "E13", "${x?} is for arguments; an assignment always has a value") end
              add{env = n, value = w, line = lineof(p)} p = w and e or p + #n + 1
            else
              local w, e = word(p)
              if not w then fail(p, "E14", "unexpected character; quote it") end
              if not cmd then
                local f = w[1]
                if w.plain == "!" then fail(p, "E10", "no !; use: if (!run { … }.ok())") end
                if w.pat then fail(p, "E8", "the command word cannot be a pattern") end
                if f.t == "lit" and find(src, "^[-=]", p) then
                  fail(p, "E8", "a command cannot start with '" .. ch(p) .. "'; to continue the line above, end it with \\")
                end
                if w.plain and REFUSED[w.plain] then fail(p, "E19", "'" .. w.plain .. "' is not a command here; " .. REFUSED[w.plain]) end
                cmd, cmdend = w, e if span then span("cmd", p, e - 1, w.text) end st.name = w.text and match(w.text, "[^/]*$")
              end
              if lastdash and lastdash == lineof(p) then dashes[#dashes + 1] = {p, lastdash} end
              if w.plain and find(w.plain, "^%-%-+$") then lastdash = lineof(p) end
              if span then span("word", p, e - 1, w) end
              add{word = w} p = e
            end
          end
        end
        ::next::
      end
      if not cmd then
        if #st.items > 0 then fail(st.at, "E13", "a command must follow; to set a variable write env.NAME = v") end
        return nil, p
      end
      return st, p
    end

    local crossed, semi
    p, crossed = lines(p)
    if ch(p) == CL then fail(p0, "E2", "empty command block") end
    while true do
      if crossed and form then
        local ls = starts[lineof(p)] local ind = sub(src, ls, p - 1)
        if not indent then indent = ind
        elseif not semi and ind ~= indent and ch(p) ~= "|" then
          if #B.cmds > 0 and not stmt then fail(p, "E4", "one pipeline here; end the line above with \\ or | to continue it") end
          fail(p, "E5", "a command must start below the first one; to continue the line above, end it with \\") end
      end
      local c = {line = lineof(p)}
      if ch(p) == "|" then fail(p, #B.cmds == 0 and not crossed and "E2" or "E9", "put the '|' at the end of the line above") end
      while true do
        local st st, p = stage(p)
        if not st then
          if ch(p) == ";" then fail(p, "E2", "a command must stand before ';'") end
          if ch(p) == "|" then fail(p, "E9", "a command must stand before '|'") end
          fail(p, #c > 0 and "E9" or "E2", #c > 0 and "a command must follow '|'" or "command expected") end
        c[#c + 1] = st
        if ch(p) ~= "|" then break end
        if ch(p + 1) == "|" then fail(p, "E9", "no ||; use: if (!run { … }.ok())") end
        if span then span("pipe", p, p) end
        p = p + 1 if ch(p) == "&" then st.items[#st.items + 1] = {redir = true, fd = 2, op = ">&", target = 1, line = lineof(p)} p = p + 1 end
        p = lines(p)
        if ch(p) == CL then fail(p, "E9", "a command must follow '|'") end
        if ch(p) == "|" then fail(p, "E9", "a command must stand between two '|'") end
      end
      B.cmds[#B.cmds + 1] = c
      semi = false
      local e = ch(p)
      if e == CL then break
      elseif e == ";" then
        if not stmt then fail(p, "E4", "one pipeline here; ';' works only in a statement") end
        p = match(src, BLANK, p + 1) eofcheck(p) semi = true crossed = false
        if find(ch(p), "[;\n]") or ch(p) == CL then fail(p, "E2", "a command must follow ';'") end
      else
        local nl = p
        p = lines(p)
        crossed = true
        if ch(p) == CL then break end
        if ch(p) == "|" then fail(p, "E9", "put the '|' at the end of the line above") end
        if not form then
          fail(nl, "E3", "the line ends the command; end it with \\ or | to continue, or start the block with a line end for several commands")
        end
        if not stmt then fail(p, "E4", "one pipeline here; end the line above with \\ or | to continue it") end
      end
    end
    for _, d in ipairs(dashes) do
      if d[2] ~= lineof(p) then
        fail(d[1], "E6", "'--' is not a comment here; quote it as '--' or put a # comment on its own line")
      end
    end
    B.close = p
    CL = saved
    return B, p + 1
  end

  -- emission into a host writer w: w.sync(line), w.put(text or frag)
  local emitblock
  local function list(w, n, first, emit) -- calls with at most MAXARGS arguments
    w.put(first) for i = 1, n do if i > 1 then if (i - 1) % M.MAXARGS == 0 then w.put("):add(") else w.put(", ") end end emit(i) end w.put(")") end
  local function emitval(w, v)
    w.sync(v.line)
    if v.blk then emitblock(w, v.blk) w.put(":text()")
    elseif v.home then w.put("__sh.home()")
    elseif v.maybe then w.put("__sh.maybe(__d.arg(") w.put(v.frag) w.put("))")
    elseif v.opts then w.put("__sh.opts(__d.arg(") w.put(v.frag) w.put("))")
    else w.put("__d.arg(") w.put(v.frag) w.put(")") end end
  local function emitword(w, wd)
    if not wd.pat and wd.text then w.put(q(wd.text)) return end
    if #wd == 1 and wd[1].t == "val" and not wd[1].quoted and not wd.quoted then w.put("__sh.v(") emitval(w, wd[1]) w.put(")") return end
    local parts, cur = {}, ""
    for _, x in ipairs(wd) do
      if x.t == "val" then parts[#parts + 1] = cur parts[#parts + 1] = x cur = ""
      elseif x.t == "pat" then cur = cur .. x.s
      else cur = cur .. (wd.pat and x.s:gsub("[%*%?%[%]\\]", "\\%0") or x.s) end
    end
    parts[#parts + 1] = cur
    -- --${flag?}: unquoted, its text only dashes, every value maybe-nothing: the option, or no argument
    local dash = not wd.pat and not wd.quoted
    if dash then local lit = "" for i, x in ipairs(parts) do if type(x) == "string" then lit = lit .. x elseif not x.maybe then dash = false end end
      dash = dash and lit:find("^%-+$") ~= nil end
    list(w, #parts, wd.pat and "__sh.pat(" or dash and "__sh.wd(" or "__sh.w(", function(i) local x = parts[i]
      if type(x) == "string" then w.put(q(x)) else emitval(w, x) end end)
  end
  local function emititem(w, it)
    if it.word then w.sync(it.word.line) emitword(w, it.word)
    elseif it.env then w.sync(it.line) w.put("__sh.env(" .. q(it.env) .. ", ") if it.value then emitword(w, it.value) else w.put('""') end w.put(")")
  else
    w.sync(it.line) w.put("__sh.redir(" .. it.fd .. ", " .. q(it.op) .. ", ")
    if type(it.target) == "number" then
      w.put(tostring(it.target))
    else
      w.sync(it.target.line) emitword(w, it.target)
    end w.put(")")
  end
  end
  local function emitcmd(w, c)
    for i, st in ipairs(c) do list(w, #st.items, i == 1 and "__sh.cmd(" or ":pipe(", function(k) emititem(w, st.items[k]) end) end
  end
  function emitblock(w, b) emitcmd(w, b.cmds[1]) end
  return {parse = parseblock, word = word, emitcmd = emitcmd}
end

-- the methods after a command block (run { } and sh { }): modifiers, then one verb
local MOD, VERB = {}, {}
for w in ("cwd env input allow ignore timeout capture"):gmatch("%S+") do MOD[w] = true end
for w in ("run text lines stream status ok result start"):gmatch("%S+") do VERB[w] = true end
M.METHODS = {detach = "job", run = "null", text = "string", lines = "list of strings", stream = "lines as they come", status = "integer", ok = "Boolean",
  result = "map: status, out, err", start = "job"}
for k in pairs(MOD) do M.METHODS[k] = "the block, changed" end
-- how many arguments each takes (nil: any, as allow(codes…)); more is E22 when compiled
local ARGS = {capture = 0, detach = 0, run = 0, text = 0, lines = 1, stream = 1, status = 0, ok = 0, result = 0, start = 0, cwd = 1, env = 1, input = 1,
    ignore = 0, timeout = 1}
-- w holds the command; info: many (several commands), stdin (the first reads '<'). Returns the fragment.
function M.chain(C, b, w, chain, info)
  local fail, J, F = C.fail, C.J, C.F
  local verb, mods, isbool = nil, {}, false
  for _, c in ipairs(chain) do local n, at, a = c.n, c.at, c.args
    if n == "detach" then if verb ~= "start" or mods.detach then fail(at, "E22", "'.detach()' follows '.start()'") end
    elseif verb then fail(at, "E22", "'." .. n .. "' cannot follow '." .. verb .. "'" .. (MOD[n] and "; modifiers stand before the verb" or "")) end
    if info.many then fail(at, "E23", "methods need one command in the block") end
    if ARGS[n] and #a > ARGS[n] then fail(at, "E22", "'." .. n .. "()' takes " .. (ARGS[n] == 0 and "no arguments" or "one argument") .. ", not " .. #a) end
    if n == "detach" then mods.detach = true
    elseif MOD[n] then mods[n] = true if n == "input" and info.stdin then fail(at, "E22", ".input with '<' on the first command") end
    else verb = n
      if n == "ok" then isbool = true if mods.ignore then fail(at, "E22", ".ignore() makes .ok() always true") end end end
    local text = n == "input" or n == "env" or n == "cwd"   -- text: numbers as dsh shows them, a fraction refused (dshcore textnums)
    local wrapped = {} for i, x in ipairs(a) do wrapped[i] = J(text and "__d.lua(__d.textnums(" or "__d.lua(", x, text and "))" or ")") end
    w.put(":" .. n .. "(") w.put(C.joinargs(wrapped)) w.put(")")
  end
  if mods.capture and verb ~= "start" then
    fail(b.at, "E22", ".capture() goes with .start(): val j = " .. b.name .. " { … }.capture().start(), then j.text()")
  end
  if mods.capture and mods.detach then fail(b.at, "E22", "a captured job cannot be detached: its output is read by text(), lines() or result()") end
  if b.stmt then
    if verb and verb ~= "run" and not (verb == "start" and mods.detach) then
      fail(b.at, "E24", verb == "start" and "the job is lost: val j = " .. b.name .. " { … }.start(), or add .detach()" or "the answer of ." .. verb
          .. "() is ignored")
    end
    if not verb and not info.many then w.put(":run()") end
  elseif not verb then w.put(b.ctx == "iterate" and ":stream()" or ":text()") end   -- a for loop reads the lines as they come
  local f = w.frag()
  if verb == "lines" then f = J(F(b.line, "__d.collect("), f, ")") end
  -- .stream(): a Sequence of lines (spec/16 §15.3)
  if verb == "stream" then f = J(F(b.line, "__d.streamseq("), f, ")") end
  f.call = true f.bool = isbool f.runstmt = b.stmt
  f.capture = not b.stmt and (verb == nil or verb == "text") and b.ctx ~= "iterate" or nil
  if not b.stmt then
    f.kind = (verb == nil or verb == "text") and b.ctx ~= "iterate" and "string" or verb == "lines" and "list" or verb == "status" and "integer"
        or verb == "ok" and "Boolean" or nil
  end
  return f
end

M.block = {methods = M.METHODS, commands = true,
  parse = function(C, b)
    local R = M.new{src = C.src, starts = C.starts, lineof = C.lineof, fail = C.fail, span = C.span, name = C.name, expr = C.expr}
    local blk, e = R.parse(b.open, b.stmt, 1, "}")
    return {R = R, blk = blk}, e end,
  lower = function(C, b, node, chain)
    local R, blk = node.R, node.blk
    local many = #blk.cmds > 1
    if many and not b.stmt then C.fail(b.open, "E4", "one pipeline here; several commands work only in a statement") end
    local w = C.writer() w.sync(b.line)
    -- several commands with methods: .cwd(dir) and .env(map) apply to
    -- each of them, their values taken once; .timeout(s) is the whole block's budget, each command getting what is
    -- left; any other method is E23, since it could mean the block or its last command
    if many and #chain > 0 then
      local mods, tmo = {}, nil
      for _, c in ipairs(chain) do
        if c.n == "cwd" or c.n == "env" or c.n == "timeout" then
          if #c.args ~= 1 then C.fail(c.at, "E22", "'." .. c.n .. "()' takes one argument, not " .. #c.args) end
          if c.n == "timeout" then tmo = c else mods[#mods + 1] = c end
        elseif c.n == "input" then
          C.fail(c.at, "E23", "a block of several commands has no one standard input: give .input(…) to the command that reads it, in a block of its own (" .. b.name .. " { cmd }.input(text)), or pipe it in the block (printf … | cmd)")
        elseif c.n ~= "run" then
          C.fail(c.at, "E23", "a block of several commands takes .cwd(dir), .env(map) and .timeout(seconds), which apply to each command in it (the timeout to the whole block); ." .. c.n .. "() could mean the block or its last command: give that command a block of its own, " .. b.name .. " { … }." .. c.n .. "(…)")
        end
      end
      w.put("do ")
      for i, c in ipairs(mods) do w.put("local __bm" .. i .. " = ") w.put(C.J("__d.lua(__d.textnums(", c.args[1], "))")) w.put("; ") end
      if tmo then w.put("local __bdl = __d.bdeadline(") w.put(C.J("__d.lua(", tmo.args[1], ")")) w.put("); ") end
      for i, c in ipairs(blk.cmds) do if i > 1 then w.put("; ") w.sync(c.line) end R.emitcmd(w, c)
        for k, m in ipairs(mods) do w.put(":" .. m.n .. "(__bm" .. k .. ")") end
        if tmo then w.put(":timeout(__d.bleft(__bdl), __d.bbudget(__bdl))") end w.put(":run()") end
      w.put(" end")
      local f = w.frag() f.call = true f.runstmt = true return f end
    for i, c in ipairs(blk.cmds) do if i > 1 then w.put("; ") w.sync(c.line) end R.emitcmd(w, c) if many then w.put(":run()") end end
    return M.chain(C, b, w, chain, {many = many, stdin = blk.cmds[1][1].stdin}) end}
return M
