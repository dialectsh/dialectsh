-- SPDX-License-Identifier: MIT
-- The declarative network list of a policy, R.net (spec/16 §5.3): checked once at load, then matched for each `net`
-- event. Trusted code (lib/runtime.lua loads it, lib/rt/dsh_http.lua asks it). MIT
--   netpol.load(t) -> rules (or raises the load error)       t: {allow = {…}, deny = {…}, proxy = "http://h:p", ca = path, insecure = bool}
--   netpol.normpath(path) -> path, ambiguous      the path as a server reads it (below); rules judge only this form
--   rules:request(ev) -> nil | reason, needip     ev: scheme, host, port, path (normpath's), amb, proxied. needip: only
--                                                 an IP/CIDR allow entry can pass it
--   rules:connect(ip, port, ev, untrusted) -> nil | reason   the peer before connect (or before a reused connection
--                                                 carries the request): every field of an IP entry against ev; the
--                                                 default private ranges when untrusted
-- An entry is a shape {scheme =, host =, port =, path =} (host required), a host pattern ("api.github.com",
-- "*.example.org": one or more labels), or an IP / CIDR ("10.0.0.0/8", "::1", "fe80::/10"). Deny wins.
local M = {}
local type, tostring, pairs, ipairs, tonumber, mtype = type, tostring, pairs, ipairs, tonumber, math.type

-- addresses as byte strings: 4 bytes (IPv4) or 16 (IPv6); nil when the text is no literal address
local function v4(s)
  local a, b, c, d = s:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
  if not a then return nil end
  local o = {}
  for i, x in ipairs {a, b, c, d} do if #x > 3 or (#x > 1 and x:sub(1, 1) == "0") then return nil end local n = tonumber(x) if n > 255 then return nil end o[i] = string.char(n) end
  return table.concat(o) end
local function v6(s)
  s = s:gsub("^%[(.*)%]$", "%1"):gsub("%%.*$", "")
  if not s:find(":", 1, true) then return nil end
  local tail4 = s:match(":(%d+%.%d+%.%d+%.%d+)$")
  if tail4 then local b = v4(tail4) if not b then return nil end s = s:sub(1, -#tail4 - 1) .. ("%x:%x"):format(b:byte(1) * 256 + b:byte(2), b:byte(3) * 256 + b:byte(4)) end
  local head, rest = s:match("^(.-)::(.*)$")
  local function groups(t) local o = {} if t == "" then return o end for g in (t .. ":"):gmatch("([^:]*):") do if not g:match("^%x%x?%x?%x?$") then return nil end o[#o + 1] = tonumber(g, 16) end return o end
  local h, r
  if head then h, r = groups(head), groups(rest) if s:find("::.*::") then return nil end else h, r = groups(s), {} end
  if not h or not r then return nil end
  local n = #h + #r
  if (head and n > 7) or (not head and n ~= 8) then return nil end
  local all = {}
  for _, g in ipairs(h) do all[#all + 1] = g end
  for _ = 1, 8 - n do all[#all + 1] = 0 end
  for _, g in ipairs(r) do all[#all + 1] = g end
  local o = {} for i, g in ipairs(all) do o[i] = string.char(g >> 8, g & 255) end
  return table.concat(o) end
local function addr(s) return v4(s) or v6(s) end
M.addr = addr
-- the IPv4 address inside an IPv4-mapped or NAT64 IPv6 address, as the connect hook normalises it
local MAPPED, NAT64 = ("\0"):rep(10) .. "\255\255", "\0\100\255\155" .. ("\0"):rep(8)
local function norm(b) if #b == 16 and (b:sub(1, 12) == MAPPED or b:sub(1, 12) == NAT64) then return b:sub(13) end return b end
local function cidr(s)
  local a, bits = s:match("^(.-)/(%d+)$")
  local b = addr(a or s)
  if not b then return nil end
  local n = bits and tonumber(bits) or #b * 8
  if n > #b * 8 then return nil end
  return {net = b, bits = n} end
local function covers(c, b)
  if #c.net ~= #b then return false end
  local full = c.bits // 8
  if b:sub(1, full) ~= c.net:sub(1, full) then return false end
  local rem = c.bits % 8
  if rem == 0 then return true end
  local mask = (0xff << (8 - rem)) & 0xff
  return (b:byte(full + 1) & mask) == (c.net:byte(full + 1) & mask) end
M.covers = covers
-- the ranges an untrusted script never reaches by default (loopback, link-local, RFC 1918, ULA, CGNAT, multicast,
-- and the unspecified address)
local PRIVATE = {}
for _, s in ipairs {"127.0.0.0/8", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16", "100.64.0.0/10", "224.0.0.0/4", "0.0.0.0/8",
  "255.255.255.255/32", "::1/128", "::/128", "fe80::/10", "fc00::/7", "ff00::/8"} do PRIVATE[#PRIVATE + 1] = cidr(s) end
function M.private(b) b = norm(b) for _, c in ipairs(PRIVATE) do if covers(c, b) then return true end end return false end

-- the path as a server reads it: a %XX of any byte but '/', '\', '%' and NUL decoded, then the dot segments removed
-- (RFC 3986 5.2.4); ambiguous when an encoded '/', '\', '%' or NUL, or a plain '\', is left, which servers read
-- differently, so no path rule can judge it
function M.normpath(p)
  p = p:gsub("%%(%x%x)", function(h) local c = tonumber(h, 16) if c == 0x2f or c == 0x5c or c == 0x25 or c == 0 then return nil end return string.char(c) end)
  local segs, out, last = {}, {}, nil
  for seg in (p:sub(2) .. "/"):gmatch("([^/]*)/") do segs[#segs + 1] = seg end
  for i, seg in ipairs(segs) do
    if seg == "." or seg == ".." then
      if seg == ".." and #out > 0 then out[#out] = nil end
      if i == #segs then last = true end
    else out[#out + 1] = seg end end
  local r = "/" .. table.concat(out, "/")
  if last and r:sub(-1) ~= "/" then r = r .. "/" end
  local l = r:lower()
  return r, (l:find("%2f", 1, true) or l:find("%5c", 1, true) or l:find("%25", 1, true) or l:find("%00", 1, true) or r:find("\\", 1, true)) ~= nil end
local function err(m) error("R.net: " .. m, 0) end
local SHAPE = {scheme = "string", host = "string", port = "number", path = "string"}
local function pattern(s, where)
  if s:find("^%*%.") then local rest = s:sub(3) if not rest:match("^[%w%-%.]+$") or rest:find("%*") or rest:find("%.%.") then err(where .. ": a bad host pattern '" .. s .. "' (\"*.example.org\")") end return {suffix = "." .. rest:lower():gsub("%.$", "")} end
  if s:find("*", 1, true) then err(where .. ": a '*' only as the first label of a host pattern (\"*.example.org\"), not '" .. s .. "'") end
  if not s:match("^[%w%-%.]+$") then err(where .. ": a bad host '" .. s .. "'") end
  return {host = s:lower():gsub("%.$", "")} end
local function entry(e, where)
  if type(e) == "string" then
    if e:find("/", 1, true) or addr(e) then local c = cidr(e) if not c then err(where .. ": a bad IP or CIDR '" .. e .. "'") end return {ip = c} end
    return pattern(e, where) end
  if type(e) ~= "table" then err(where .. ": an entry is a host pattern, an IP or CIDR (text) or a shape {host = …}, not " .. type(e)) end
  for k, v in pairs(e) do
    if not SHAPE[k] then err(where .. ": unknown key '" .. tostring(k) .. "'; a shape has scheme, host, port and path") end
    if type(v) ~= SHAPE[k] then err(where .. "." .. k .. " is " .. (SHAPE[k] == "number" and "a number" or "text") .. ", not " .. type(v)) end end
  if e.host == nil then err(where .. ": a shape needs host (\"*.example.org\" for any name under it)") end
  local o
  if e.host:find("/", 1, true) or addr(e.host) then local c = cidr(e.host) if not c then err(where .. ".host: a bad IP or CIDR '" .. e.host .. "'") end o = {ip = c} else o = pattern(e.host, where .. ".host") end
  if e.scheme then if e.scheme ~= "http" and e.scheme ~= "https" then err(where .. ".scheme is \"http\" or \"https\", not '" .. e.scheme .. "'") end o.scheme = e.scheme end
  if e.port then if mtype(e.port) ~= "integer" or e.port < 1 or e.port > 65535 then err(where .. ".port is a port number (1 to 65535)") end o.port = e.port end
  if e.path then
    if e.path:sub(1, 1) ~= "/" then err(where .. ".path starts with '/'") end
    local np, amb = M.normpath(e.path)
    if amb then err(where .. ".path: an encoded '/', '\\', '%' or NUL, or a '\\', cannot be judged: '" .. e.path .. "'") end
    o.path = np end
  return o end
local function list(t, name)
  if t == nil then return nil end
  if type(t) ~= "table" then err(name .. " is a list of entries") end
  local n = 0 for _ in pairs(t) do n = n + 1 end
  local o = {}
  for i = 1, n do if t[i] == nil then err(name .. " is a list without holes") end o[i] = entry(t[i], name .. "[" .. i .. "]") end
  return o end

local R = {}
R.__index = R
function M.load(t)
  if type(t) ~= "table" then err("R.net is a table: {allow = {…}, deny = {…}, proxy = …, ca = …, insecure = …}") end
  local KEYS = {allow = true, deny = true, proxy = true, ca = true, insecure = true}
  for k in pairs(t) do if not KEYS[k] then error("R.net: unknown key '" .. tostring(k) .. "'; the keys are allow, deny, proxy, ca and insecure", 0) end end
  local r = setmetatable({allow = list(t.allow, "allow"), deny = list(t.deny, "deny") or {}}, R)
  if t.proxy ~= nil then
    if type(t.proxy) ~= "string" then err("proxy is text: \"http://host:port\"") end
    local h, p = t.proxy:match("^http://([^/:@]+):(%d+)/?$")
    if not h then local sc = t.proxy:match("^(%a[%w+.-]*)://") err(sc and sc ~= "http" and ("proxy: a " .. sc .. ":// proxy is not built; only http://") or "proxy is \"http://host:port\", not '" .. t.proxy .. "'") end
    r.proxy, r.proxyhost, r.proxyport = t.proxy, h:lower(), tonumber(h and p) end
  if t.ca ~= nil then
    if type(t.ca) ~= "string" then err("ca is the path of a PEM file") end
    local f, e = io.open(t.ca, "rb") if not f then err("ca: " .. tostring(e)) end
    r.ca = f:read("a") f:close()
    if not r.ca:find("-----BEGIN CERTIFICATE-----", 1, true) then err("ca: " .. t.ca .. " holds no PEM certificate") end end
  if t.insecure ~= nil then if type(t.insecure) ~= "boolean" then err("insecure is true or false") end r.insecure = t.insecure end
  return r end

-- a path under a path rule: a prefix on '/' boundaries of the normalised path; an ambiguous one is refused
local function pathok(rule, p, amb)
  if amb then return false, "the path has an encoded '/', '\\', '%' or NUL, or a '\\', which a path rule cannot judge" end
  if p == rule or p:sub(1, #rule) == rule and (rule:sub(-1) == "/" or p:sub(#rule + 1, #rule + 1) == "/") then return true end
  return false end
local function hostmatch(e, host)
  if e.host then return host == e.host end
  if e.suffix then return #host > #e.suffix and host:sub(-#e.suffix) == e.suffix end
  return false end
-- an entry against the request (before DNS); an IP entry matches only an IP-literal host
local function reqmatch(e, ev)
  if e.scheme and e.scheme ~= ev.scheme then return false end
  if e.port and e.port ~= ev.port then return false end
  if e.ip then local b = addr(ev.host) if not b or not covers(e.ip, norm(b)) then return false end
  elseif not hostmatch(e, ev.host) then return false end
  if e.path then local ok, why = pathok(e.path, ev.path, ev.amb) if not ok then return false, why end end
  return true end
-- an IP entry against the request's other fields (scheme, port, path), for an address that is not in the URL
local function ipfields(e, ev, port)
  if e.scheme and e.scheme ~= ev.scheme then return false end
  if e.port and e.port ~= port then return false end
  if e.path then local ok, why = pathok(e.path, ev.path, ev.amb) if not ok then return false, why end end
  return true end
local PRIV = " is a private, loopback or link-local address; an R.net.allow entry that is an IP or CIDR admits it"
function R:request(ev)
  -- deny wins; a path it cannot judge is refused, since it may hide what the rule denies
  for i, e in ipairs(self.deny) do local m, w = reqmatch(e, ev) if m then return "R.net.deny[" .. i .. "] matches" elseif w then return "R.net.deny[" .. i .. "]: " .. w end end
  local b = addr(ev.host)
  if not self.allow then
    -- through a proxy (untrusted), which resolves names for us: nothing passes by silence
    if ev.proxied and not b then return "through a proxy a name passes only by an R.net.allow entry for it, and there is no allow list" end
    if ev.proxied and M.private(b) then return ev.host .. PRIV end
    return nil end
  local why
  for _, e in ipairs(self.allow) do local m, w = reqmatch(e, ev) if m then return nil end why = why or w end
  -- a name with IP or CIDR allow entries: the address decides at connect (never through a proxy, which resolves it)
  if not b and not ev.proxied then for _, e in ipairs(self.allow) do if e.ip and ipfields(e, ev, ev.port) then return nil, true end end end
  return why and "R.net.allow: " .. why or "no R.net.allow entry matches " .. ev.host .. (ev.proxied and not b and " (through a proxy a name passes only by an allow entry for it)" or "") end
-- the peer before connect, or before a reused connection carries the request: deny entries and the IP allow entries
-- with every field against the request, the IP allow list a name was left to, the default private ranges
function R:connect(ip, port, ev, untrusted)
  local b = addr(ip) if not b then return "the address " .. ip .. " cannot be read" end b = norm(b)
  for i, e in ipairs(self.deny) do if e.ip and covers(e.ip, b) then local m, w = ipfields(e, ev, port) if m then return "R.net.deny[" .. i .. "] covers " .. ip elseif w then return "R.net.deny[" .. i .. "]: " .. w end end end
  local byip = false
  if self.allow then for _, e in ipairs(self.allow) do if e.ip and covers(e.ip, b) and ipfields(e, ev, port) then byip = true break end end end
  if ev.needip and not byip then return "no R.net.allow entry covers " .. ip .. " for this request" end
  if untrusted and M.private(b) and not byip then return ip .. PRIV end
  return nil end
M.empty = function() return setmetatable({deny = {}}, R) end
return M
