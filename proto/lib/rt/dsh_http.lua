-- SPDX-License-Identifier: MIT
-- the effects of dialectsh scripts' http (spec/16 §5): trusted Lua over core/mod_http.c (dhttp). MIT
-- lib/pure/dnet.lua (the http object, clients, Response, HttpFailure, in the script's own state at level 3) calls
-- http(op, …) here; level 3 through the bridge (lib/rt/dsh3.lua, O.http). Arguments and results are plain: text,
-- numbers, Booleans, dsh lists and maps. A failure comes back as nil, why, message, status, headers, body.
--   send(req) -> status, headers, url, body        the whole exchange, redirects and retries included
--   open(req) -> id, status, headers, url          the same up to the headers of the last response; then
--   read(id) -> bytes | nil (the end)              its body in pieces, and close(id)
-- req: a dsh map: method, url, headers (list of "Name: value"), body, timeout, connectTimeout, idleTimeout (s), maxSize,
--   maxRedirects, follow (false: a 3xx is the answer), retries, caFile, insecure, compressed (false: no Accept-Encoding).
-- The policy (spec/16 §5.3): a `net` event of phase request per hop (fields from the transfer's own curl_url handle; the
-- path decoded and normalised as a server reads it, lib/rt/netpol.lua), then one of phase connect (or proxy) per
-- address inside curl, before connect, and again for a reused connection before the request goes out on it; R.net's
-- list and, untrusted, the default private ranges. A control tag raised in a hook (Ctrl-C) is re-raised here after
-- curl returns. Timeouts: one deadline for the whole exchange (redirects, retries and their waits included).
local R, vp = R, vp
local type, tostring, pcall, error, concat, tonumber = type, tostring, pcall, error, table.concat, tonumber
-- loaded on the first transfer: a build with DSH_HTTP=0 has no dhttp, and its hashes (dhash) still work
local dhttp
local function havehttp()
  if dhttp then return true end
  local ok, m = pcall(require, "dhttp")
  if not ok then return false, tostring(m) end
  dhttp = m return true end
local CAPATHS = {"/etc/ssl/certs/ca-certificates.crt", "/etc/pki/tls/certs/ca-bundle.crt", "/etc/ssl/ca-bundle.pem", "/etc/ssl/cert.pem"}
local IDEMPOTENT = {GET = true, HEAD = true, PUT = true, DELETE = true, OPTIONS = true}
local TLSERR = {[35] = true, [53] = true, [54] = true, [58] = true, [59] = true, [60] = true, [64] = true, [66] = true, [77] = true, [80] = true,
    [82] = true, [83] = true, [90] = true, [91] = true, [98] = true}
return function(M)
  local MAXSTR = M.MAXSTR
  local newmap, put, newlist = M.newmap, M.put, M.newlist
  local function S() return R.cur or R.newstate() end
  local multi, warned
  local function pool() if not multi then multi = dhttp.multi() end return multi end
  -- the pool's connections are descriptors of this strand: closed when the state goes back to the pool, so a later
  -- strand that gets the state makes its own (one made elsewhere is refused there)
  R.onreset(function() if multi then multi:close() multi = nil end end)
  -- the system's CA certificates (the runtime's, read with no event, as capture()'s files are), once per process state
  local sysca
  local function startenv(n) return os.getenv(n) end
  local function readall(p, max) local s = R.source(R.cur, p) if s and #s > (max or (16 << 20)) then s = s:sub(1, max or (16 << 20)) end return s end
  local function systemca()
    if sysca then return sysca end
    local f = startenv("SSL_CERT_FILE")
    if f and f ~= "" then local s = readall(f) if not s then return nil, "SSL_CERT_FILE=" .. f .. " cannot be read" end sysca = s return s end
    local d = startenv("SSL_CERT_DIR")
    if d and d ~= "" then
      local names = vp.readdir(d) or {}
      table.sort(names)
      local parts, n = {}, 0
      for _, nm in ipairs(names) do
        if nm:match("%.pem$") or nm:match("%.crt$") then
          local st = vp.stat(d .. "/" .. nm)
          if st and st.type == "f" then
            local s = readall(d .. "/" .. nm)
            if s then
              n = n + #s
              if n > 16 << 20 then
                return nil, "SSL_CERT_DIR=" .. d .. " holds more than 16 MiB of certificates"
              end parts[#parts + 1] = s
            end
          end
        end
      end
      if #parts == 0 then return nil, "SSL_CERT_DIR=" .. d .. " holds no .pem or .crt file" end
      sysca = concat(parts, "\n") return sysca end
    for _, p in ipairs(CAPATHS) do local s = readall(p) if s then sysca = s return s end end
    return nil, "no CA certificates found (" .. concat(CAPATHS, ", ") .. "); set SSL_CERT_FILE" end
  -- the URL as events and messages show it: the query cut to its keys
  local function shown(u)
    local base, q = u:match("^([^?#]*)%??([^#]*)")
    if not q or q == "" then return base end
    local keys = {} for kv in q:gmatch("[^&]+") do keys[#keys + 1] = (kv:match("^([^=]*)")) .. "=…" end
    return base .. "?" .. concat(keys, "&") end
  local NP
  local function fields(uh)
    local f = uh:get()
    local host = (f.host or ""):lower():gsub("%.$", "")
    NP = NP or R.need("netpol")
    local np, amb = NP.normpath(f.path or "/")
    return {scheme = f.scheme, host = host, port = tonumber(f.port), path = np, amb = amb, url = f.url, user = f.user, password = f.password} end
  local function plainhost(h) return h:gsub("^%[(.*)%]$", "%1") end
  local function noproxy(list, host)
    if not list or list == "" then return false end
    for w in list:gmatch("[^,%s]+") do
      if w == "*" then return true end
      w = w:lower():gsub("^%.", "")
      if host == w or host:sub(-#w - 1) == "." .. w then return true end end
    return false end
  local function proxyfor(scheme, host, untrusted, rules)
    if untrusted and rules and rules.proxy then return rules.proxy end
    local p = startenv(scheme .. "_proxy") or startenv(scheme:upper() .. "_PROXY")
    if p and p ~= "" and not noproxy(startenv("no_proxy") or startenv("NO_PROXY"), host) then return p end
    return nil end
  local function fail(why, msg, status, hdrs, body) return {why, msg, status, hdrs, body} end
  -- one hop: asks the request event, starts the transfer with the connect hook; -> x, uh, f or a failure record
  -- the deadline: the seconds left of timeout, or nil (none)
  local function left(deadline) return deadline and deadline - vp.now() end
  -- connections (spec/16 §5.2): at most 8 per host and 64 in all, as curl's own caps; a transfer past them waits here,
  -- before it starts, so time in that queue never counts against timeout or connectTimeout (curl's queue would). The
  -- wait is a suspension point; with no task to wake it (main code, no fiber) curl queues as before
  local HOSTMAX, ALLMAX = 8, 64
  local held, perhost, nall = setmetatable({}, {__mode = "k"}), {}, 0
  local function slot(key, what)
    local function free() return nall < ALLMAX and (perhost[key] or 0) < HOSTMAX end
    -- every waiter wakes when one slot frees: each tests again
    while not free() and M.hostcanwait() do M.hostwait{test = free, what = what} end end
  local function take(x, key) held[x] = key perhost[key] = (perhost[key] or 0) + 1 nall = nall + 1 end
  local function drop(x)
    local key = held[x]
    if key then held[x] = nil nall = nall - 1 local n = perhost[key] - 1 perhost[key] = n > 0 and n or nil end
    x:abort() end
  -- url: text, or a curl_url handle (a resolved Location); dl.t: the deadline, set when the first hop starts
  local function start(r, url, method, headers, body, stream, dl)
    local uh, e = url, nil
    if type(url) == "string" then uh, e = dhttp.url(url) end
    -- a malformed URL is the script's mistake, not the server's: a plain error, as a missing scheme is
    if not uh then
      return nil, fail("usage", "bad URL " .. shown(url)
          .. ((e == nil or e == "Error") and " (it does not parse as a URL; a space or other character must be percent-encoded)" or ": " .. tostring(e)))
    end
    local f = fields(uh)
    if f.scheme ~= "http" and f.scheme ~= "https" then return nil, fail("protocol", "the scheme '" .. tostring(f.scheme) .. "' is not HTTP or HTTPS") end
    if f.user or f.password then return nil, fail("protocol", "the URL has a user name or password; give them with basic = [user, password]") end
    local untrusted = vp.untrusted() and true or false
    -- untrusted without R.net: the empty list, so the proxy rules and the default private ranges still apply
    local rules = R.netrules() or (untrusted and NP.empty() or nil)
    local proxy = proxyfor(f.scheme, f.host, untrusted, rules)
    if proxy then
      local sc = proxy:match("^(%a[%w+.-]*)://")
      if sc and sc ~= "http" then
        return nil, fail("protocol", "the proxy " .. proxy:gsub("//[^@/]*@", "//") .. " is " .. sc .. "://; only http:// proxies are built")
      end
    end
    local em, emwhy = R.eventmode("net")
    if em == "deny" then return nil, fail("policy", emwhy) end
    local rq = {scheme = f.scheme, host = plainhost(f.host), port = f.port, path = f.path, amb = f.amb, proxied = proxy ~= nil and untrusted}
    if em == "ask" then
      local ev = {kind = "net", phase = "request", method = method, url = shown(f.url), scheme = f.scheme, host = plainhost(f.host), port = f.port,
          path = f.path, proxy = proxy and proxy:gsub("//[^@/]*@", "//") or nil}
      if rules then local why, ni = rules:request(rq) if why then return nil, fail("policy", "denied by policy: " .. why) end rq.needip = ni end
      local d = R.fileask(S(), ev) if d then return nil, fail("policy", d) end end
    local hook
    if em == "ask" then
      -- the peer: the socket's ip and port (the proxy's in phase proxy), before connect and before a reused connection is used
      hook = function(phase, ip, port)
        if phase == "connect" and rules then local why = rules:connect(ip, port, rq, untrusted) if why then return "denied by policy: " .. why end end
        local d = R.fileask(S(), {kind = "net", phase = phase, method = method, url = shown(f.url), scheme = f.scheme, host = plainhost(f.host),
            port = port, path = f.path, ip = ip, proxy = proxy and proxy:gsub("//[^@/]*@", "//") or nil})
        return d end end
    local ca, insecure = nil, false
    if f.scheme == "https" or proxy then
      if r.caFile then local s, w, m = M.hostfs("read", r.caFile, 16 << 20) if not s then return nil, fail("tls", "caFile: " .. tostring(m or w)) end ca = s
      elseif rules and rules.ca then ca = rules.ca
      else local s, m = systemca() if not s then return nil, fail("tls", m) end ca = s end
      insecure = (r.insecure == true) or (untrusted and rules and rules.insecure) or false
      if r.insecure == true and not warned then warned = true io.stderr:write("dialectsh: warning: insecure = true: TLS certificates are not checked\n") end end
    local key = proxy or (f.host .. ":" .. tostring(f.port))
    slot(key, method .. " " .. shown(f.url) .. " (waiting for one of " .. HOSTMAX .. " connections to " .. plainhost(f.host) .. ")")
    if r.timeout and not dl.t then dl.t = vp.now() + r.timeout end
    local tl = left(dl.t)
    if tl and tl <= 0 then return nil, fail("timeout", method .. " " .. shown(f.url) .. ": the timeout of " .. tostring(r.timeout) .. " s ran out") end
    local x = pool():start(uh, {method = method, headers = headers, body = body, timeout = tl and math.max(1, math.ceil(tl * 1000)) or nil,
      connecttimeout = math.max(1, math.floor((r.connectTimeout or 30) * 1000)), idle = math.floor((r.idleTimeout or 60) * 1000), maxsize = r.maxSize,
          cablob = ca, insecure = insecure,
      proxy = proxy, encoding = r.compressed ~= false and "gzip, zstd" or nil, stream = stream, hook = hook})
    take(x, key)
    return x, uh, f end
  -- the headers of the last response: a list of {name, value} (names lower-case), and the status text
  local function parseheaders(raw)
    local l, reason = newlist(), ""
    local first = true
    for line in raw:gmatch("([^\r\n]*)\r?\n") do
      if first then reason = line:match("^HTTP/%S+%s+%d+%s*(.*)$") or "" first = false
    elseif line ~= "" then
      local n, v = line:match("^([^:]+):%s*(.*)$")
      if n then
        v = v:sub(1, (v:find("%S%s*$")) or 0)
        local p = newlist() p.n = 2 p[1] = n:lower() p[2] = v l.n = l.n + 1 l[l.n] = p
      end
    end
  end
    return l, reason end
  local function header(l, name) for i = 1, l.n do if l[i][1] == name then return l[i][2] end end end
  -- the headers of the final response are in (streamed transfers stop there)
  local function headersin(x) local h = x:headers() return x:status() >= 200 and (h:sub(-4) == "\r\n\r\n" or h:sub(-2) == "\n\n") end
  -- the waits go through M.hostwait (lib/rt/dsh.lua): in an async task they suspend it (spec/16 §8.2)
  local function nap(s) local t = vp.now() + s while true do local l = t - vp.now() if l <= 0 then return end M.hostwait{ms = l * 1000} end end
  local function run(x, stream)
    local m = pool()
    while not x:done() and not (stream and headersin(x)) do
      m:perform()
      if x:done() then break end
      local fds, ms = m:fds()
      -- another task's perform may finish this transfer: the test sees that without a ready descriptor
      M.hostwait{fds = fds, ms = (ms >= 0 and ms < 1000) and ms or 1000, test = function() return x:done() ~= nil or stream and headersin(x) end} end end
  -- after curl returns: a control tag from a hook is raised again (Ctrl-C stays a signal)
  local function hookerr(x)
    local e = x:hookerror()
    if e ~= nil and type(e) == "table" and (e.k == "sig" or e.k == "cancel") then error(e, 0) end end
  local function whyof(x, code, msg, r)
    local den = x:denied()
    if den then return "policy", den end
    local big = x:toobig()
    if big == 1 then return "tooLarge", "the body is larger than maxSize = " .. tostring(r.maxSize) end
    if big == 2 then return "tooLarge", "the response headers are larger than 1 MiB" end
    -- curl's own cap on a response's header block (300 KB) and on one header line
    if code == 100 or msg:find("Too large response headers", 1, true) then return "tooLarge", "the response headers are too large: " .. msg end
    if code == 6 or code == 5 then return "dns", msg end
    if code == 7 then return "connect", msg end
    if x:idle() then return "idle", "no data for idleTimeout = " .. tostring(r.idleTimeout or 60) .. " s" end
    if code == 28 then return "timeout", msg end
    if TLSERR[code] then return "tls", msg end
    return "protocol", msg end
  -- the back-off before retry n: 1, 2, 4 … seconds, at most 30 (as Retry-After), so no shift overflows
  local function expwait(n) return math.min(1 << math.min(n - 1, 5), 30) end
  local function hops(r, stream)
    local method, url = r.method, r.url
    local headers, body = r.headers, r.body
    local maxr = r.maxRedirects or 10
    local retries = r.retries or 0
    local dl = {}
    local origin
    for hop = 0, maxr do
      local tries = 0
      while true do
        local x, uh, f = start(r, url, method, headers, body, stream, dl)
        if not x then return nil, uh end
        url = f.url
        origin = origin or (f.scheme .. "://" .. f.host .. ":" .. tostring(f.port))
        -- a wait before a retry, inside the deadline
        local function backoff(wait, what)
          local tl = left(dl.t)
          if tl and wait >= tl then
            return fail("timeout", method .. " " .. shown(url) .. ": " .. what .. "; the timeout of " .. tostring(r.timeout) .. " s runs out before a retry")
          end
          nap(wait) end
        -- to the end of the headers first: a redirect or a retry drops the body unread
        local ok, e = pcall(run, x, true)
        if not ok then drop(x) error(e, 0) end
        hookerr(x)
        local code, msg = x:done()
        local status = x:status()
        local hl, reason, redir, again
        -- a body over maxSize fails the exchange only when it is the final response's
        if not code or code == 0 or x:toobig() == 1 and headersin(x) then
          hl, reason = parseheaders(x:headers())
          again = (status == 429 or (status >= 502 and status <= 504)) and tries < retries and IDEMPOTENT[method]
          redir = r.follow ~= false and (status == 301 or status == 302 or status == 303 or status == 307 or status == 308) and header(hl, "location") ~= nil
          -- a known length over an explicit maxSize fails when the headers are in, before the body comes;
          -- a coded body's length is not its size, so that one is left to the count
          local cl = method ~= "HEAD" and status ~= 304 and not again and not redir and r.maxSize and not header(hl,
              "content-encoding") and tonumber(header(hl, "content-length") or "")
          if cl and cl > r.maxSize then
            drop(x)
            return nil, fail("tooLarge", method .. " " .. shown(url) .. ": the body is " .. string.format("%d", cl)
                .. " bytes (Content-Length), larger than maxSize = " .. tostring(r.maxSize), status, hl)
          end
          if not again and not redir and not code then
            ok, e = pcall(run, x, stream)
            if not ok then drop(x) error(e, 0) end
            hookerr(x)
            code, msg = x:done() end end
        if code and code ~= 0 and not again and not redir then
          local why, m = whyof(x, code, msg, r)
          drop(x)
          if why == "connect" and tries < retries and IDEMPOTENT[method] then
            tries = tries + 1
            local bf = backoff(expwait(tries), m)
            if bf then
              return nil, bf
            end
          else return nil, fail(why, method .. " " .. shown(url) .. ": " .. m, hl and status, hl) end
        elseif again then
          tries = tries + 1
          local wait = expwait(tries)
          local ra = tonumber(header(hl, "retry-after") or "")
          if ra and ra >= 0 then wait = math.min(ra, 30) end
          drop(x) local bf = backoff(wait, "status " .. status) if bf then return nil, bf end
        elseif not redir then return x, f, status, hl, reason
        else
            local loc = header(hl, "location")
            drop(x)
            if hop == maxr then
              return nil, fail("redirects", method .. " " .. shown(r.url) .. ": more than maxRedirects = " .. maxr
                  .. " redirects (followRedirects = false gives the 3xx response itself)", status, hl)
            end
            -- RFC 3986 5.2 against the URL this response came from, as curl_url parsed and normalised it
            local nu, ne = dhttp.url(loc, uh)
            if not nu then return nil, fail("redirects", method .. " " .. shown(url) .. ": a bad Location '" .. shown(loc) .. "': " .. tostring(ne), status) end
            local nf = fields(nu)
            if nf.scheme ~= "http" and nf.scheme ~= "https" then
              return nil, fail("redirects", method .. " " .. shown(url) .. ": a redirect to the scheme '" .. tostring(nf.scheme) .. "' is refused", status)
            end
            if f.scheme == "https" and nf.scheme == "http" then
              return nil, fail("redirects", method .. " " .. shown(url) .. ": a redirect from https to http (" .. shown(nf.url) .. ") is refused", status)
            end
            -- a change of scheme, host or port drops the credentials
            if nf.scheme .. "://" .. nf.host .. ":" .. tostring(nf.port) ~= origin then
              local kept = newlist()
              for i = 1, headers.n do
                local h = headers[i]
                local n = h:match("^([^:]*)"):lower()
                if n ~= "authorization" and n ~= "cookie" then
                  kept.n = kept.n + 1 kept[kept.n] = h
                end
              end
              headers = kept origin = nf.scheme .. "://" .. nf.host .. ":" .. tostring(nf.port) end
            if (status == 301 or status == 302 or status == 303) and method ~= "HEAD" then
              if method ~= "GET" then
                local kept = newlist()
                for i = 1, headers.n do
                  local h = headers[i]
                  local n = h:match("^([^:]*)"):lower()
                  if n ~= "content-type" then
                    kept.n = kept.n + 1 kept[kept.n] = h
                  end
                end headers = kept
              end
              method, body = "GET", nil end
            url = nu
            break end end end
    return nil, fail("redirects", method .. " " .. shown(r.url) .. ": more than maxRedirects = " .. maxr .. " redirects") end
  local function req(m, stream)
    local r = {}
    for _, k in ipairs(m.k) do r[k] = m.v[k] end
    if type(r.url) ~= "string" or type(r.method) ~= "string" then error("http: a bad request", 0) end
    if r.headers == nil then r.headers = newlist() end
    -- the script's input checks again on this side (at level 3 the request comes over the bridge): CR, LF or NUL in the
    -- method, URL or a header would split the request
    local bad
    if r.compressed ~= nil and type(r.compressed) ~= "boolean" or r.follow ~= nil and type(r.follow) ~= "boolean" then return nil, "http: a bad request" end
    for _, k in ipairs {"method", "url"} do local v = r[k] if v ~= nil and (type(v) ~= "string" or v:find("[\r\n%z]")) then bad = bad or k end end
    for i = 1, r.headers.n do local h = r.headers[i] if type(h) ~= "string" or h:find("[\r\n%z]") then bad = bad or "a header" end end
    if bad then return nil, "http: " .. bad .. " has a CR, LF or NUL byte, which would split the request" end
    if vp.untrusted() and (r.caFile ~= nil or (r.insecure ~= nil and r.insecure ~= false)) then
      return nil, "http: caFile and insecure are the policy's in an untrusted script (R.net.ca, R.net.insecure)"
    end
    -- the cap of a value in memory is for the buffered form; a streamed body (the lambda form: saveTo, lineSequence) has
    -- no default limit, its reads into memory keep their own caps and an untrusted script's writes its write budget
    local cap = MAXSTR
    if not stream and (r.maxSize == nil or r.maxSize > cap and vp.untrusted()) then r.maxSize = r.maxSize and math.min(r.maxSize, cap) or cap end
    return r end
  local streams, nextid = {}, 0
  local H = {}
  function H.send(m)
    local r, ue = req(m)
    -- a refused option is the script's mistake: lib/pure/dnet.lua raises it at the call's line
    if not r then return nil, "usage", ue end
    local hv, he = havehttp()
    if not hv then return nil, "usage", he end
    local x, f, status, hl, reason = hops(r, false)
    if not x then return nil, f[1], f[2], f[3], f[4] end
    local body = x:take() local url = (x:info())
    drop(x)
    return status, hl, url, body, reason end
  function H.open(m)
    local r, ue = req(m, true)
    -- a refused option is the script's mistake: lib/pure/dnet.lua raises it at the call's line
    if not r then return nil, "usage", ue end
    local hv, he = havehttp()
    if not hv then return nil, "usage", he end
    local x, f, status, hl, reason = hops(r, true)
    if not x then return nil, f[1], f[2], f[3], f[4] end
    nextid = nextid + 1
    local id = nextid
    -- an owned object of this side: closed when the script ends however it ends (level 3: also when its state stops
    -- answering before the lambda's close)
    local s = {x = x, r = r}
    streams[id] = s s.reg = M.own(s, function() H.close(id) end)
    return nextid, status, hl, (x:info()), reason end
  function H.read(id)
    local s = streams[id] if not s then return nil end
    local x = s.x
    while true do
      local b = x:take()
      if b ~= "" then return b end
      local code, msg = x:done()
      if code then
        local ok, he = pcall(hookerr, x)
        local why, m if ok and code ~= 0 then why, m = whyof(x, code, msg, s.r) end
        H.close(id)
        if not ok then error(he, 0) end
        if code ~= 0 then return false, why, m end
        return nil end
      local m = pool()
      m:perform()
      if not x:done() then
        local fds, ms = m:fds()
        local ok, e = pcall(M.hostwait, {fds = fds, ms = (ms >= 0 and ms < 1000) and ms or 1000, test = function()
          return x:pending() > 0 or x:done() ~= nil
        end})
        if not ok then
          H.close(id) error(e, 0)
        end
      end
    end
  end
  function H.close(id) local s = streams[id] if s then streams[id] = nil M.disown(s.reg, s) drop(s.x) end return true end
  -- hashes (spec/16 §6.1): C behind the bridge at level 3
  local dhash = require("dhash")
  function H.digest(alg, s) local r, e = dhash.digest(alg, s) if not r then return nil, e end return r end
  function H.hmac(alg, k, s) local r, e = dhash.hmac(alg, k, s) if not r then return nil, e end return r end
  return function(op, ...)
    local f = H[op] if not f then error("http: no such operation", 0) end
    return f(...) end
end
