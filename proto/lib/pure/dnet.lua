-- SPDX-License-Identifier: MIT
-- http (spec/16 §5.2): the prelude object, clients, Response and HttpFailure of dialectsh scripts, after Ktor. MIT
-- Pure: lib/rt/dshcore.lua loads it on first use (M.ext("dnet")), in the script's own state at level 3. Requests are
-- sent when made; every effect goes to M.hosthttp(op, …) (lib/rt/dsh_http.lua; at level 3 through the bridge), which
-- answers plain values or nil, why, message, status: the HttpFailure record is made here, so a catch sees it the same
-- at both levels. Also digest(alg, x), hmac(alg, key, msg) and the hash methods of String and Bytes (§6.1).
local type, select, getmetatable, setmetatable, pcall, error, concat, pack, unpack, tostring = type, select, getmetatable, setmetatable, pcall, error,
    table.concat, table.pack, table.unpack, tostring
return function(M)
  local fail, kind, str, isint, put, newlist, newmap = M.fail, M.kind, M.str, M.isint, M.put, M.newlist, M.newmap
  local HTTP, CLIENT, RESP = {__name = "http"}, {__name = "http client"}, {__name = "Response"}
  local function B() return M.ext("dbytes") end
  local function C() return M.ext("codec") end
  local function isbytes(x) return getmetatable(x) == B().BYTES end
  -- the URL as messages show it: the query cut to its keys
  local function shown(u)
    local base, q = u:match("^([^?#]*)%??([^#]*)")
    if not q or q == "" then return base end
    local keys = {} for kv in q:gmatch("[^&]+") do keys[#keys + 1] = (kv:match("^([^=]*)")) .. "=…" end
    return base .. "?" .. concat(keys, "&") end
  -- HttpFailure (spec/16 §5.2): an Error with kind "http", why, status, method, url, headers, body; raised at the script's line
  local function httpfail(why, msg, status, method, url, headers, body)
    local _, e = pcall(fail, msg)
    if type(e) ~= "string" then error(e, 0) end
    local r = M.errval(e, "http") r.cls = "HttpFailure"
    put(r, "why", why or "protocol") put(r, "status", status) put(r, "method", method) put(r, "url", url) put(r, "headers", headers or newmap())
    put(r, "body", body and B().new(body) or nil)
    error(setmetatable({value = r}, M.THROWN), 0) end
  -- the arguments of a call: the positional ones, the options box (or an empty one), a trailing lambda
  local function args(name, npos, ...)
    local n = select("#", ...) local a = pack(...) local fn, box
    if n > 0 and type(a[n]) == "function" then fn = a[n] n = n - 1 end
    if n > 0 and getmetatable(a[n]) == M.NBOX then box = a[n] n = n - 1 end
    if n > npos then
      fail(name .. " takes " .. (npos == 1 and "one argument" or npos .. " arguments") .. " and named options (" .. name .. "(url, timeout = 10)), not "
          .. n .. " arguments")
    end
    for i = n + 1, npos do a[i] = nil end
    return box or {}, fn, unpack(a, 1, npos) end
  local function text(v, what) if v ~= nil and type(v) ~= "string" then fail(what .. " is text, not " .. kind(v)) end return v end
  -- seconds: an Int, an exact fraction (0.5 is one) or a Double -> a Lua float for the host
  local function num(v, what)
    if v == nil then return nil end
    local f
    if M.isnum(v) then f = M.todouble(v) end
    if f == nil or f ~= f or f < 0 or f == math.huge then fail(what .. " is a number of seconds (0 or more), not " .. str(v)) end
    return f end
  local function int(v, what) if v ~= nil and (not isint(v) or v < 0) then fail(what .. " is an integer, 0 or more, not " .. str(v)) end return v end
  local function bool(v, what) if v ~= nil and type(v) ~= "boolean" then fail(what .. " is true or false, not " .. kind(v)) end return v end
  local function clean(s, what) if s:find("[\r\n%z]") then fail(what .. " has a CR, LF or NUL byte, which would split the request") end return s end
  -- percent-encoding of a query or form part (RFC 3986 unreserved characters stay)
  local function pct(s) return (s:gsub("[^%w%-%._~]", function(c) return ("%%%02X"):format(c:byte()) end)) end
  -- a number as a template shows it: a fraction with no decimal form (1/3) is refused, whatever its width, and so are
  -- NaN and the infinities
  local function partstr(v, what)
    if type(v) == "string" then return v end
    if type(v) == "boolean" then return str(v) end
    if M.isnum(v) then
      if v ~= v or v == math.huge or v == -math.huge then fail(what .. ": " .. str(v) .. " is not a value to send; check the number first, or send text") end
      return M.shown(v) end
    fail(what .. ": a value is text, a number or a Boolean, not " .. kind(v)) end
  local function encodemap(m, what)
    if not M.ismap(m) then fail(what .. " is a map: " .. what .. " = [key: value]") end
    local o = {}
    for _, k in ipairs(m.k) do
      local v = m.v[k]
      local ks = partstr(k, what)
      if M.islist(v) then for i = 1, v.n do o[#o + 1] = pct(ks) .. "=" .. pct(partstr(v[i], what)) end
      elseif v ~= nil then o[#o + 1] = pct(ks) .. "=" .. pct(partstr(v, what)) end end
    return concat(o, "&") end
  local FORBIDDEN = {host = "the URL's host", ["content-length"] = "the body", ["transfer-encoding"] = "the body", connection = "the client",
    ["accept-encoding"] = "compressed = true (gzip, zstd, decoded; false asks for none)"}
  -- the options built (multipart, cookies and HTTP versions are not: their names are refused as unknown)
  local OPTS = {"query", "headers", "body", "json", "form", "contentType", "accept", "bearer", "basic", "expectSuccess", "followRedirects", "timeout",
      "connectTimeout",
    "idleTimeout", "maxSize", "maxRedirects", "retries", "caFile", "insecure", "compressed"}
  local COPTS = {"baseUrl", "headers", "accept", "bearer", "basic", "expectSuccess", "followRedirects", "timeout", "connectTimeout", "idleTimeout",
      "maxSize", "maxRedirects", "retries", "caFile", "insecure", "compressed"}
  -- a request as the host takes it, from the options (client defaults first); checks every input, always
  local function build(method, url, o, c)
    c = c or {}
    local function opt(k) local v = o[k] if v == nil then v = c[k] end return v end
    text(url, "the URL") if url == nil then fail("http: the URL is missing") end
    if c.baseUrl and not url:match("^%a[%w+.-]*://") then url = c.baseUrl:gsub("/+$", "") .. (url:sub(1, 1) == "/" and url or "/" .. url) end
    clean(method, "the method") clean(url, "the URL")
    if not method:match("^[A-Z]+$") then fail("the method is upper-case letters, not '" .. method .. "'") end
    local sc = url:match("^(%a[%w+.-]*)://")
    if not sc then fail("the URL needs a scheme: http:// or https://, not '" .. shown(url) .. "'") end
    if sc:lower() ~= "http" and sc:lower() ~= "https" then
      fail("the scheme '" .. sc .. "' is not HTTP or HTTPS; dialectsh scripts reach only http:// and https://")
    end
    if url:match("^%a[%w+.-]*://[^/?#]*@") then
      fail("the URL has a user name or password; give them with basic = [user, password] (a password in a URL ends up in logs)")
    end
    -- the query goes before a #fragment, not into it
    if o.query ~= nil then local q = encodemap(o.query, "query")
      if q ~= "" then local base, frag = url:match("^([^#]*)(.*)$") url = base .. (base:find("?", 1, true) and "&" or "?") .. q .. frag end end
    -- the headers of one level, the client's or the request's: headers, accept, bearer and basic, each name given once
    -- -> {{lower-case name, line}...}, the names. The request's level replaces the client's by name, case folded, and
    -- its bearer or basic (or bearer = null, basic = null) replaces the client's authorization
    local function level(src, acc, bearer, basic)
      local hs, names = {}, {}
      local function addh(n, v, what)
        n = partstr(n, what) v = partstr(v, what)
        clean(n, what .. " name") clean(v, what .. " value")
        if not n:match("^[!#$%%&'*+%-.^_`|~%w]+$") then fail(what .. ": '" .. n .. "' is not a header name") end
        local l = n:lower()
        if FORBIDDEN[l] then fail(what .. ": " .. n .. " is set from " .. FORBIDDEN[l] .. ", not by hand") end
        names[l] = true hs[#hs + 1] = {l, n .. ": " .. v} end
      if src then
        if not M.ismap(src) then fail("headers is a map: headers = [Accept: \"text/plain\"]") end
        for _, k in ipairs(src.k) do
          local v = src.v[k]
          if M.islist(v) then
            for i = 1, v.n do
              addh(k, v[i], "headers")
            end
          elseif v ~= nil then
            addh(k, v, "headers")
          end
        end
      end
      if acc ~= nil then
        text(acc, "accept")
        if names.accept then
          fail("accept = and an Accept header in headers: give one")
        end addh("Accept", acc, "accept")
      end
      if bearer ~= nil and basic ~= nil then fail("bearer and basic together: give one") end
      if (bearer ~= nil or basic ~= nil) and names.authorization then
        fail((bearer ~= nil and "bearer" or "basic") .. " = and an Authorization header in headers: give one")
      end
      if bearer ~= nil then text(bearer, "bearer") addh("Authorization", "Bearer " .. bearer, "bearer") end
      if basic ~= nil then
        if not M.islist(basic) or basic.n ~= 2 or type(basic[1]) ~= "string" or type(basic[2]) ~= "string" then fail("basic is [user, password], two texts") end
        if basic[1]:find(":", 1, true) then fail("basic: the user name cannot hold ':'") end
        addh("Authorization", "Basic " .. C().enc64(basic[1] .. ":" .. basic[2]), "basic") end
      return hs, names end
    local nul = M.NNULL[o] or {}
    local ch = level(c.headers, c.accept, c.bearer, c.basic)
    local rh, rn = level(o.headers, o.accept, o.bearer, o.basic)
    if o.bearer ~= nil or o.basic ~= nil or nul.bearer or nul.basic then rn.authorization = true end
    local hs, seen = newlist(), {}
    for _, h in ipairs(ch) do if not rn[h[1]] then seen[h[1]] = true hs.n = hs.n + 1 hs[hs.n] = h[2] end end
    for _, h in ipairs(rh) do seen[h[1]] = true hs.n = hs.n + 1 hs[hs.n] = h[2] end
    local body, ctype
    local nb = 0
    for _, k in ipairs {"body", "json", "form"} do if o[k] ~= nil then nb = nb + 1 end end
    if M.NNULL[o] and M.NNULL[o].json and o.json == nil then nb = nb + 1 end
    if nb > 1 then fail("a request has one body: body, json or form") end
    if o.body ~= nil then
      if type(o.body) == "string" then body = o.body ctype = "text/plain; charset=utf-8"
      elseif isbytes(o.body) then body = o.body.s ctype = "application/octet-stream"
    elseif M.EXT.dfile and M.EXT.dfile.isfile(o.body) then
      fail("body = a File is not streamed yet; body = f.readBytes() sends it from memory (up to " .. M.MAXSTR .. " bytes)")
      else fail("body is text or Bytes, not " .. kind(o.body) .. "; for a value as JSON write json = x") end
    elseif o.json ~= nil then body = M.tojson(o.json) ctype = "application/json"
    -- json = null is the JSON value null (for a body, null is a value, not an absent option)
    elseif M.NNULL[o] and M.NNULL[o].json then body = "null" ctype = "application/json"
    elseif o.form ~= nil then body = encodemap(o.form, "form") ctype = "application/x-www-form-urlencoded" end
    if o.contentType ~= nil then
      text(o.contentType, "contentType") clean(o.contentType, "contentType")
      if body == nil then
        fail("contentType without a body: give body =, json = or form =")
      end ctype = o.contentType
    end
    if body ~= nil and method == "GET" or body ~= nil and method == "HEAD" then fail(method .. " has no body; send it with post, put or patch") end
    if ctype and body ~= nil and not seen["content-type"] then hs.n = hs.n + 1 hs[hs.n] = "Content-Type: " .. ctype end
    local r = newmap()
    put(r, "method", method) put(r, "url", url) put(r, "headers", hs) put(r, "body", body)
    put(r, "timeout", num(opt("timeout"), "timeout")) put(r, "connectTimeout", num(opt("connectTimeout"), "connectTimeout")) put(r, "idleTimeout",
        num(opt("idleTimeout"), "idleTimeout"))
    put(r, "maxSize", int(opt("maxSize"), "maxSize")) put(r, "maxRedirects", int(opt("maxRedirects"), "maxRedirects")) put(r, "retries",
        int(opt("retries"), "retries"))
    if r.v.retries and r.v.retries > 10 then fail("retries is at most 10 (the waits are 1, 2, 4 … 30 s), not " .. r.v.retries) end
    local ca = opt("caFile") if ca ~= nil then if M.EXT.dfile and M.EXT.dfile.isfile(ca) then ca = ca.p end text(ca, "caFile") put(r, "caFile", ca) end
    put(r, "insecure", bool(opt("insecure"), "insecure")) put(r, "compressed", bool(opt("compressed"), "compressed"))
    local fr = opt("followRedirects") bool(fr, "followRedirects")
    if fr == false then
      if o.maxRedirects ~= nil then
        fail("followRedirects = false and maxRedirects: give one")
      end put(r, "follow", false)
    end
    local es = opt("expectSuccess") bool(es, "expectSuccess")
    return r, es ~= false end
  -- the response headers as a map: keys lower-case, repeats joined with ", ", set-cookie a list; a lookup ([], get,
  -- in, containsKey) folds the key's case (m.fold, lib/rt/dshcore.lua)
  local function headmap(l)
    local m = newmap() m.fold = true
    for i = 1, l.n do local n, v = l[i][1], l[i][2]
      if n == "set-cookie" then local x = m.v[n] or newlist() x.n = x.n + 1 x[x.n] = v put(m, n, x)
      elseif m.v[n] ~= nil then put(m, n, m.v[n] .. ", " .. v) else put(m, n, v) end end
    return m end
  local function firstline(b) local l = b:match("^([^\r\n]*)") or "" if #l > 200 then l = l:sub(1, 200) .. "…" end return l end
  local function statusfail(method, url, status, reason, hm, body)
    local b = body and body:sub(1, 65536) or nil
    local fl = b and firstline(b) or ""
    httpfail("status", method .. " " .. shown(url) .. ": " .. status .. (reason ~= "" and " " .. reason or "") .. (fl ~= "" and ": "
        .. fl or ""), status, method, url, hm, b)
  end
  local function host(op, method, url, ...)
    local r = pack(M.hosthttp(op, ...))
    if r[1] == nil and r[2] == "usage" then fail(r[3]) end
    if r[1] == nil and r.n >= 2 then httpfail(r[2], r[3], r[4], method, url, M.islist(r[5]) and headmap(r[5]) or nil) end
    return unpack(r, 1, r.n) end
  -- body readers: on the text of a buffered body, or on a stream read once
  local function textof(s)
    local e = #s
    while e > 0 do
      local c = s:byte(e)
      if c == 10 then
        e = e - 1
        if e > 0 and s:byte(e) == 13 then
          e = e - 1
        end
      else
        break
      end
    end
    return s:sub(1, e)
  end
  local function whole(r, what)
    if r.body ~= nil then return r.body end
    if r.closed then fail("the response was closed at the end of its block; read it inside: http.get(u) { r -> r." .. what .. "() }") end
    if r.read then fail("the body of a streamed response is read once; it was read already (keep r.bytes() in a val)") end
    r.read = true
    local parts, n = {}, 0
    while true do
      local b, why, msg = M.hosthttp("read", r.id)
      if b == false then httpfail(why, r.method .. " " .. shown(r.url) .. ": " .. tostring(msg), r.status, r.method, r.url, r.headers) end
      if b == nil then break end
      n = n + #b if n > M.MAXSTR then fail("the body is larger than a value may be (" .. M.MAXSTR .. " bytes); stream it with saveTo(f) or lineSequence()") end
      parts[#parts + 1] = b end
    return concat(parts) end
  local rm = {}
  function rm.text(r) return textof(whole(r, "text")) end
  function rm.bytes(r) return B().new(whole(r, "bytes")) end
  -- not JSON: a ParseFailure naming the request (in a parallel fetch the message tells which), with url and the place
  function rm.json(r)
    local s = whole(r, "json")
    if s == "" then M.pfail("json", (r.method or "GET") .. " " .. shown(r.url) .. ": the body is empty (status " .. tostring(r.status) .. "), not JSON") end
    local ok, v = pcall(M.parsejson, s)
    if ok then return v end
    if type(v) == "table" and getmetatable(v) ~= M.THROWN and M.control(v) then error(v, 0) end
    local pr = type(v) == "table" and getmetatable(v) == M.THROWN and M.ismap(v.value) and v.value
    local ct = r.headers.v["content-type"]
    -- JSON that dsh does not read (an integer past 64 bits, 1e400) is not "not JSON": the reader's own reason (codec bug 5)
    local why = pr and pr.v.message
    if type(why) == "string" and (why:find("does not fit in dialectsh's integers", 1, true) or why:find("past the range of a Double", 1, true)) then
      why = why:gsub("^parseJson: ", "")
      local ok2, e = pcall(M.pfail, "json", (r.method or "GET") .. " " .. shown(r.url) .. ": the JSON body, " .. why, pr.v.docLine, pr.v.docColumn)
      if type(e) == "table" and getmetatable(e) == M.THROWN and M.ismap(e.value) then put(e.value, "url", r.url) end
      error(e, 0) end
    local ok2, e = pcall(M.pfail, "json", (r.method or "GET") .. " " .. shown(r.url) .. ": the body is not JSON (" .. (ct and "Content-Type "
        .. ct or "no Content-Type") .. "; it starts " .. M.str(firstline(s)):sub(1, 80) .. ")", pr and pr.v.docLine, pr and pr.v.docColumn)
    if type(e) == "table" and getmetatable(e) == M.THROWN and M.ismap(e.value) then put(e.value, "url", r.url) end
    error(e, 0) end
  local function splitlines(s)
    local o = newlist()
    for l in (s:sub(-1) == "\n" and s or s .. "\n"):gmatch("([^\n]*)\n") do
      o.n = o.n + 1 o[o.n] = l:gsub("\r$", "")
    end
    if s == "" then
      o.n = 0
    end
    return o
  end
  function rm.lines(r) return splitlines(whole(r, "lines")) end
  function rm.lineSequence(r)
    local S = M.ext("dseq")
    if r.body ~= nil then return S.seq(S.oflist(splitlines(r.body))) end
    if r.closed then fail("the response was closed at the end of its block; read it inside: http.get(u) { r -> for (l in r.lineSequence()) … }") end
    if r.read then fail("the body of a streamed response is read once; it was read already") end
    r.read = true
    local buf, done, q, qi = "", false, {}, 0
    local function pull()
      while true do
        if qi < #q then qi = qi + 1 return true, q[qi] end
        if done then return nil end
        if r.closed then fail("the response was closed at the end of its block") end
        local b, why, msg = M.hosthttp("read", r.id)
        if b == false then httpfail(why, r.method .. " " .. shown(r.url) .. ": " .. tostring(msg), r.status, r.method, r.url, r.headers) end
        q, qi = {}, 0
        if b == nil then done = true if buf ~= "" then q[1] = buf:gsub("\r$", "") buf = "" end
        else buf = buf .. b
          -- one scan of the chunk by position and one cut: a cut per line copied the rest of the chunk each time
          local pos = 1
          while true do local e = buf:find("\n", pos, true) if not e then break end q[#q + 1] = (buf:sub(pos, e - 1):gsub("\r$", "")) pos = e + 1 end
          if pos > 1 then buf = buf:sub(pos) end
          if #buf > M.MAXSTR then fail("a line of the body is longer than a value may be (" .. M.MAXSTR .. " bytes)") end end end end
    return S.seq(S.source(pull, function() done = true end)) end
  -- saveTo(f): the exact body, written atomically; replaces f only when the whole body is in; -> the size
  -- overwrite = false: an existing f is refused (checked before reading and at commit)
  function rm.saveTo(r, f, o)
    if o ~= nil and getmetatable(o) ~= M.NBOX then fail("saveTo takes one File (and the option overwrite): saveTo(f), saveTo(f, overwrite = false)") end
    local ow = o and o.overwrite if ow ~= nil and type(ow) ~= "boolean" then fail("saveTo: overwrite is true or false, not " .. kind(ow)) end
    local p = M.EXT.dfile and M.EXT.dfile.isfile(f) and f.p or type(f) == "string" and M.ext("dfile").make(f).p
        or fail("saveTo takes a File or a path, not " .. kind(f))
    p = M.ext("dfile").target(p, "saveTo")
    if ow == false and M.hostfs("test", p, "exists") == true then
      M.ext("dfile").iofail("exists", p .. ": File exists; saveTo replaces it unless overwrite = false", 17, p)
    end
    local function fx(op, ...)
      local x = pack(M.hostfs(op, ...))
      if x[1] == nil and x.n >= 2 then
        M.ext("dfile").iofail(x[2], x[3], x[4], p)
      end
      return unpack(x, 1, x.n)
    end
    if r.body ~= nil then fx("write", p, r.body, "w", true, false, ow) return #r.body end
    if r.closed then fail("the response was closed at the end of its block; save it inside: http.get(u) { it.saveTo(f) }") end
    if r.read then fail("the body of a streamed response is read once; it was read already") end
    r.read = true
    local id = fx("wopen", p, nil, true, false, nil, false, ow)
    local n = 0
    local ok, e = pcall(function()
      while true do
        local b, why, msg = M.hosthttp("read", r.id)
        if b == false then
          httpfail(why, r.method .. " " .. shown(r.url) .. ": " .. tostring(msg) .. "; " .. p .. " is left as it was", r.status, r.method, r.url, r.headers)
        end
        if b == nil then break end
        n = n + #b fx("wput", id, b) end end)
    if not ok then pcall(M.hostfs, "wclose", id, false) error(e, 0) end
    fx("wclose", id, true) return n end
  local RG = {status = function(r)
    return r.status
  end, ok = function(r)
    return r.status >= 200 and r.status < 300
  end, headers = function(r)
    return r.headers
  end, url = function(r)
    return r.url
  end}
  local RCALLS = {text = true, json = true, bytes = true, lines = true}
  M.register(RESP, {name = "Response", m = rm, get = RG,
    arity = {text = 0, bytes = 0, json = 0, lines = 0, lineSequence = 0, saveTo = 2}, opts = {saveTo = {"overwrite"}},
    any = function(r, n)
      if RCALLS[n] then
        fail("Response." .. n .. " reads the body, so it is a call: r." .. n .. "()")
      end fail("Response has no property '" .. tostring(n)
          .. "'; it has status, ok, headers, url and the readers text(), json(), bytes(), lines(), lineSequence(), saveTo(f)")
    end,
    hint = function(n) if n == "body" or n == "bodyAsText" or n == "readText" then return "; write r.text() (or r.bytes())" end
      if n == "readJson" or n == "body" then
        return "; write r.json()"
      end
      if n == "status" or n == "headers" then
        return "; it is a property: r." .. n
      end
      return ""
    end,
    str = function(r) return "Response(" .. r.status .. " " .. shown(r.url) .. ")" end})
  -- one request: buffered, or the lambda form (streamed, closed when the lambda ends)
  local function send(method, url, o, c, fn)
    local req, expect = build(method, url, o, c)
    local u = req.v.url
    if not fn then
      local status, hl, eurl, body, reason = host("send", method, u, req)
      local hm = headmap(hl)
      if expect and status >= 400 then statusfail(method, u, status, reason or "", hm, body) end
      return setmetatable({status = status, headers = hm, url = eurl, body = body, method = method}, RESP) end
    local id, status, hl, eurl, reason = host("open", method, u, req)
    local hm = headmap(hl)
    local r = setmetatable({status = status, headers = hm, url = eurl, id = id, method = method}, RESP)
    if expect and status >= 400 then
      local b = "" pcall(function() local x = M.hosthttp("read", id) if type(x) == "string" then b = x end end)
      M.hosthttp("close", id) r.closed = true
      statusfail(method, u, status, reason or "", hm, b) end
    local res = pack(M.tpcall(fn, r))
    r.closed = true M.hosthttp("close", id)
    if not res[1] then error(res[2], 0) end
    return unpack(res, 2, res.n) end
  local VERBS = {get = "GET", post = "POST", put = "PUT", patch = "PATCH", delete = "DELETE", head = "HEAD", options = "OPTIONS"}
  local hm = {}
  for name, method in pairs(VERBS) do
    hm[name] = function(self, ...)
      local o, fn, url = args("http." .. name, 1, ...)
      return send(method, url, o, self ~= nil and getmetatable(self) == CLIENT and self.c or nil, fn)
    end
  end
  function hm.request(self, ...)
    local o, fn, method, url = args("http.request", 2, ...)
    text(method, "the method") if method == nil then fail("http.request(method, url)") end
    return send(method:upper(), url, o, getmetatable(self) == CLIENT and self.c or nil, fn) end
  function hm.client(_, ...)
    local o, fn = args("http.client", 0, ...)
    if fn then fail("http.client takes options only: http.client(baseUrl = …, bearer = …)") end
    -- the options are copied (a later change to the caller's map does not reach the client) and checked now, not at
    -- the first request
    local c = {}
    for k, v in pairs(o) do
      if M.ismap(v) then
        local m = newmap()
        for _, kk in ipairs(v.k) do
          local x = v.v[kk]
          if M.islist(x) then
            local l = newlist()
            for i = 1, x.n do
              l[i] = x[i]
            end l.n = x.n x = l
          end put(m, kk, x)
        end v = m
      elseif M.islist(v) then local l = newlist() for i = 1, v.n do l[i] = v[i] end l.n = v.n v = l end
      c[k] = v end
    if c.baseUrl ~= nil then
      text(c.baseUrl, "baseUrl")
      local sc = c.baseUrl:match("^(%a[%w+.-]*)://")
      if not sc or (sc:lower() ~= "http" and sc:lower() ~= "https") then
        fail("baseUrl is an http:// or https:// URL, not '" .. shown(c.baseUrl) .. "'")
      end
    end
    build("GET", c.baseUrl or "http://localhost/", {}, c)
    return setmetatable({c = c}, CLIENT) end
  local REFUSED = {serve = "dialectsh scripts have no server", socket = "dialectsh scripts have no raw sockets",
    newCall = "http.get(u) (requests are sent when made)", execute = "http.get(u) (requests are sent when made)",
    response = "expectSuccess = false, then r.status", status = "expectSuccess = false, then r.status", run = "the request itself: http.get(u) sends it"}
  local o = {}
  for k in pairs(VERBS) do o[k] = OPTS end
  o.request = OPTS o.client = COPTS
  local function hint(n) local r = REFUSED[n] if r then return "; " .. (r:find("^dialectsh") and r or "dialectsh script writes " .. r) end return "" end
  M.register(HTTP, {name = "http", m = hm, opts = o, str = function() return "http" end, hint = hint,
    any = function(_, n) fail("http has no member '" .. tostring(n) .. "'" .. hint(n)) end})
  local cm = {}
  for k, f in pairs(hm) do if k ~= "client" then cm[k] = f end end
  local co = {} for k in pairs(VERBS) do co[k] = OPTS end co.request = OPTS
  M.register(CLIENT, {name = "http client", m = cm, opts = co, str = function(c)
    return "http client" .. (c.c.baseUrl and " " .. c.c.baseUrl or "")
  end, hint = hint,
    any = function(_, n) fail("an http client has no member '" .. tostring(n) .. "'" .. hint(n)) end})
  -- hashes (spec/16 §6.1): digest and hmac give Bytes; the String and Bytes methods give lower-case hex
  local ALGS = "md5 sha1 sha224 sha256 sha384 sha512 sha3-224 sha3-256 sha3-384 sha3-512"
  local function raw(x, what)
    if type(x) == "string" then return x end
    if isbytes(x) then return x.s end
    if M.EXT.dfile and M.EXT.dfile.isfile(x) then
      local s, w, m, no = M.hostfs("read", x.p)
      if s == nil then
        M.ext("dfile").iofail(w, m, no, x.p)
      end
      return s
    end
    fail(what .. " takes text, Bytes or a File, not " .. kind(x)) end
  local function alg(a, what)
    if type(a) ~= "string" then fail(what .. ": the algorithm is text (" .. ALGS .. "), not " .. kind(a)) end
    if a:find("^blake2b") then fail(what .. ": " .. a .. " is not built yet; one of " .. ALGS) end
    return a end
  local function hcall(op, ...) local r, e = M.hosthttp(op, ...) if r == nil then fail(e) end return r end
  -- a File is hashed streamed on the host side (through its open path and policy), so its size has no cap
  local function isfile(x) return M.EXT.dfile and M.EXT.dfile.isfile(x) end
  local function known(a) if not (" " .. ALGS .. " "):find(" " .. a .. " ", 1, true) then fail("unknown hash algorithm '" .. a .. "'; one of " .. ALGS) end end
  local function hfile(a, x, key)
    known(a)
    local s, w, m, no = M.hostfs("digest", x.p, a, key)
    if s == nil then
      M.ext("dfile").iofail(w, m, no, x.p)
    end
    return s
  end
  local function digest(a, x) alg(a, "digest") if isfile(x) then return B().new(hfile(a, x)) end return B().new(hcall("digest", a, raw(x, "digest"))) end
  local function hmac(a, k, x)
    alg(a, "hmac")
    local key = raw(k, "hmac: the key")
    if isfile(x) then
      return B().new(hfile(a, x, key))
    end
    return B().new(hcall("hmac", a, key, raw(x, "hmac")))
  end
  local function hexof(a, x, what) if isfile(x) then return C().tohex(hfile(a, x)) end return C().tohex(hcall("digest", a, raw(x, what))) end
  return {HTTP = HTTP, RESP = RESP, http = setmetatable({}, HTTP), digest = digest, hmac = hmac, hexof = hexof}
end
