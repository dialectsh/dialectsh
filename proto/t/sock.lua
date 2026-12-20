-- SPDX-License-Identifier: MIT
-- The server sockets of the vp module (core/vp_sock.c): bind, listen, accept, sockname, sockopt over IPv4, IPv6
-- and Unix-domain sockets, connected to by vp.inet; datagram sockets (core/vp_dgram.c): sendto, recvfrom, send, recv
-- over UDP and Unix-domain datagram sockets; every call refused once the strand is untrusted. Loopback only.
-- Run by t/check.sh: build/dialectsh --dialect lua t/sock.lua
local bad = 0
local function check(name, cond, ...)
  if cond then
    print("ok " .. name)
  else
    bad = bad + 1
    print("BAD " .. name, ...)
  end
end
local function readable(fd, ms)
  local ready = vp.waitset({fds = {{fd = fd, r = true}}, ms = ms})
  return ready[1] ~= nil
end

local function serve(family, host, name)
  local l, msg = vp.socket(family)
  if not l then return check(name .. "-socket", false, msg) end
  check(name .. "-reuseaddr", vp.sockopt(l, "reuseaddr", true) and vp.sockopt(l, "reuseaddr") == 1)
  local okb, bmsg = vp.bind(l, host, 0)
  if not okb then
    vp.close(l)
    if family == "inet6" then return print("skip " .. name .. ": no IPv6 loopback (" .. tostring(bmsg) .. ")") end
    return check(name .. "-bind", false, bmsg)
  end
  check(name .. "-listen", vp.listen(l, 4))
  local fam, h, port = vp.sockname(l)
  check(name .. "-sockname", fam == family and h == host and math.type(port) == "integer" and port > 0, fam, h, port)
  local none, _, e = vp.accept(l)
  check(name .. "-accept-empty", none == nil and e == 11, e)
  check(name .. "-not-readable", not readable(l, 0))
  local c, cmsg = vp.inet(host, tostring(port))
  check(name .. "-connect", c, cmsg)
  check(name .. "-readable", readable(l, 5000))
  local a, pf, ph, pp = vp.accept(l)
  check(name .. "-accept", a and pf == family and ph == host and pp > 0, pf, ph, pp)
  local _, sh, sp = vp.sockname(a)
  local _, qh, qp = vp.sockname(c, true)
  check(name .. "-names", sh == host and sp == port and qh == host and qp == port)
  local _, ch, cp = vp.sockname(c)
  check(name .. "-peer", ch == ph and cp == pp)
  vp.write(c, "ping")
  check(name .. "-read", vp.read(a, 4) == "ping")
  vp.write(a, "pong")
  check(name .. "-reply", vp.read(c, 4) == "pong")
  vp.close(c)
  check(name .. "-eof", vp.read(a, 4) == "")
  local l2 = vp.socket(family)
  local taken, _, e2 = vp.bind(l2, host, port)
  check(name .. "-in-use", taken == nil and e2 == 98, e2)
  vp.close(l2)
  vp.close(a)
  vp.close(l)
end
serve("inet", "127.0.0.1", "inet")
serve("inet6", "::1", "inet6")

-- datagram sockets: sendto and recvfrom with the peer's address, connect, send and recv, the options; never blocking
local function dgram(family, host, name)
  local a, msg = vp.socket(family, true)
  if not a then return check(name .. "-socket", false, msg) end
  local okb, bmsg = vp.bind(a, host, 0)
  if not okb then
    vp.close(a)
    if family == "inet6" then return print("skip " .. name .. ": no IPv6 loopback (" .. tostring(bmsg) .. ")") end
    return check(name .. "-bind", false, bmsg)
  end
  check(name .. "-type", vp.sockopt(a, "type") == 2)
  local _, _, port = vp.sockname(a)
  local b = vp.socket(family, true)
  check(name .. "-bind-b", vp.bind(b, host, 0))
  local _, _, bport = vp.sockname(b)
  local none, _, e = vp.recvfrom(a)
  check(name .. "-empty", none == nil and e == 11, e)
  check(name .. "-not-readable", not readable(a, 0))
  check(name .. "-sendto", vp.sendto(b, "ping", host, port) == 4)
  check(name .. "-readable", readable(a, 5000))
  local d, f, h, p = vp.recvfrom(a)
  check(name .. "-recvfrom", d == "ping" and f == family and h == host and p == bport, d, f, h, p)
  check(name .. "-sendto-service", vp.sendto(b, "x", host, tostring(port)) == 1 and readable(a, 5000))
  check(name .. "-recv", vp.recv(a) == "x")
  check(name .. "-empty-datagram", vp.sendto(b, "", host, port) == 0 and readable(a, 5000) and vp.recv(a) == "")
  vp.sendto(b, "0123456789", host, port)
  readable(a, 5000)
  check(name .. "-cut", vp.recvfrom(a, 4) == "0123")
  check(name .. "-connect", vp.connect(b, host, port))
  local _, ph, pp = vp.sockname(b, true)
  check(name .. "-peer", ph == host and pp == port, ph, pp)
  check(name .. "-send", vp.send(b, "pong") == 4 and readable(a, 5000) and vp.recv(a, 100) == "pong")
  vp.sendto(a, "back", host, bport)
  check(name .. "-connected-recv", readable(b, 5000) and vp.recv(b) == "back")
  local _, _, e2, nm = vp.sendto(b, "x", host, "no-such-service")
  check(name .. "-sendto-unresolved", e2 == 22 and nm == "no-such-service", e2, nm)
  check(name .. "-negative", not pcall(vp.recv, a, -1))
  vp.close(b)
  vp.close(a)
end
dgram("inet", "127.0.0.1", "udp")
dgram("inet6", "::1", "udp6")

local o = vp.socket("inet", true)
check("broadcast", vp.sockopt(o, "broadcast") == 0 and vp.sockopt(o, "broadcast", true) and vp.sockopt(o, "broadcast") == 1)
check("rcvbuf", vp.sockopt(o, "rcvbuf", 65536) and vp.sockopt(o, "rcvbuf") >= 65536)
check("sndbuf", vp.sockopt(o, "sndbuf", 65536) and vp.sockopt(o, "sndbuf") >= 65536)
local nb, _, ne = vp.send(o, "x")
check("send-unconnected", nb == nil and ne == 89, ne)
vp.close(o)

-- send and recv on a connected stream socket; recvfrom there gives the data alone
do
  local l = vp.socket("inet")
  vp.bind(l, "127.0.0.1", 0)
  vp.listen(l)
  local _, _, port = vp.sockname(l)
  local c = vp.inet("127.0.0.1", tostring(port))
  readable(l, 5000)
  local a = vp.accept(l)
  check("stream-send", vp.send(c, "abc") == 3 and readable(a, 5000))
  local d, f = vp.recvfrom(a, 10)
  check("stream-recvfrom", d == "abc" and f == nil, d, f)
  vp.close(c)
  check("stream-recv-eof", readable(a, 5000) and vp.recv(a) == "")
  vp.close(a)
  vp.close(l)
end

local s = vp.socket("inet")
check("nodelay-unbound", vp.sockopt(s, "nodelay", 1) and vp.sockopt(s, "nodelay") ~= 0)
check("type", vp.sockopt(s, "type") == 1)
local okb, _, e, name = vp.bind(s, "127.0.0.1", "no-such-service")
check("bind-unresolved", okb == nil and e == 22 and name == "no-such-service", e, name)
vp.close(s)
check("bad-family", not pcall(vp.socket, "ipx"))
check("bad-option", not pcall(vp.sockopt, 0, "nosuch"))

local dir = os.getenv("TMPDIR") or "/tmp"
local path = dir .. "/sock-test-" .. os.time() .. "-" .. math.random(1000000)
local u = vp.socket("unix")
check("unix-bind", vp.bind(u, path))
check("unix-listen", vp.listen(u))
local fam, p = vp.sockname(u)
check("unix-sockname", fam == "unix" and p == path, fam, p)
local uc = vp.socket("unix")
check("unix-connect", vp.connect(uc, path))
local ua, uf, up = vp.accept(u)
check("unix-accept", ua and uf == "unix" and up == "", uf, up)
vp.write(uc, "hi")
check("unix-read", vp.read(ua, 2) == "hi")
check("unix-shutdown", vp.shutdown(uc, "w") and vp.read(ua, 2) == "")
vp.close(ua)
vp.close(uc)
check("unix-refused", vp.connect(vp.socket("unix"), path .. "-none") == nil)
check("unix-long", vp.bind(vp.socket("unix"), dir .. "/" .. string.rep("x", 200)) == nil)
vp.close(u)
os.remove(path)

-- listen on a descriptor that is no socket fails and leaves it blocking (a terminal or pipe shared with others)
local function flags(fd)
  local f = io.open("/proc/thread-self/fdinfo/" .. fd)
  local t = f and f:read("a") or ""
  if f then f:close() end
  return tonumber(t:match("flags:%s*(%d+)") or "", 8)
end
local pr, pw = vp.pipe()
check("listen-pipe-fails", vp.listen(pr, 1) == nil)
local pfl = flags(pr)
check("listen-pipe-blocking", pfl and pfl & 0x800 == 0, pfl)
vp.close(pr)
vp.close(pw)

-- Unix-domain datagram sockets: a named and an unnamed sender, connect, send and recv
local dpath = path .. "-dg"
local ud = vp.socket("unix", true)
check("unix-dgram-bind", vp.bind(ud, dpath))
local anon = vp.socket("unix", true)
check("unix-dgram-sendto", vp.sendto(anon, "hey", dpath) == 3 and readable(ud, 5000))
local ad, af, ap = vp.recvfrom(ud)
check("unix-dgram-unnamed", ad == "hey" and af == "unix" and ap == "", ad, af, ap)
local named = vp.socket("unix", true)
vp.bind(named, dpath .. "2")
vp.sendto(named, "yo", dpath)
readable(ud, 5000)
local nd, nf, np = vp.recvfrom(ud)
check("unix-dgram-named", nd == "yo" and nf == "unix" and np == dpath .. "2", nd, nf, np)
check("unix-dgram-reply", vp.sendto(ud, "re", np) == 2 and readable(named, 5000) and vp.recv(named) == "re")
check("unix-dgram-connect", vp.connect(anon, dpath) and vp.send(anon, "c") == 1 and readable(ud, 5000))
check("unix-dgram-recv", vp.recv(ud) == "c")
local nr, _, nre = vp.sendto(anon, "x", dpath .. "-none")
check("unix-dgram-nobody", nr == nil and nre == 2, nre)
vp.close(named)
vp.close(anon)
vp.close(ud)
os.remove(dpath)
os.remove(dpath .. "2")

-- a port that does not resolve and is not a string (a number, a __tostring) is named by its text, which stays alive
-- while the error is made (it was popped first, so the collector could free it: a use after free under ASan)
do
  local gc = collectgarbage("incremental", 1, 1000, 0)
  local fd, bad = vp.socket("inet", true), 0
  for i = 1, 3000 do
    local _, _, e, nm = vp.sendto(fd, "x", "127.0.0.1", i + 0.5)
    local tos = setmetatable({}, {__tostring = function() return "no-svc-" .. i end})
    local _, _, e2, nm2 = vp.connect(fd, "127.0.0.1", tos)
    if e ~= 22 or nm ~= tostring(i + 0.5) or e2 ~= 22 or nm2 ~= "no-svc-" .. i then bad = bad + 1 end
  end
  collectgarbage("incremental", 200, 100, 13)
  if gc == "generational" then collectgarbage("generational") end
  vp.close(fd)
  check("dgram-port-text-alive", bad == 0, bad)
end

-- untrusted: everything that makes or uses a server socket is refused with EACCES, as vp.inet is
vp.untrusted(true)
local function refused(what, r, _, err)
  check("untrusted-" .. what, r == nil and err == 13, r, err)
end
refused("socket", vp.socket("inet"))
refused("bind", vp.bind(0, "127.0.0.1", 0))
refused("listen", vp.listen(0, 1))
refused("accept", vp.accept(0))
refused("sockopt", vp.sockopt(0, "reuseaddr", 1))
refused("connect", vp.connect(0, "/nonexistent"))
refused("inet", vp.inet("127.0.0.1", "1"))
refused("dgram-socket", vp.socket("inet", true))
refused("connect-inet", vp.connect(0, "127.0.0.1", 1))
refused("sendto", vp.sendto(0, "x", "127.0.0.1", 1))
refused("recvfrom", vp.recvfrom(0))
refused("send", vp.send(0, "x"))
refused("recv", vp.recv(0))
if bad > 0 then os.exit(1) end
