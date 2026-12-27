-- SPDX-License-Identifier: MIT
-- Python imports http.server for HTTP server classes and request handlers built on socketserver.
local defineDictClass = R.need("python/mod/native-helpers").defineDictClass
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local nativeMethod,N=P.native_method,P.none
  local client=P.import_module("http.client",0)
  local ss=P.import_module("socketserver",0)
  local base,simple={protocol_version="HTTP/1.0",server_version="BaseHTTP/0.6",sys_version="Python/3.13.0"},{}
  base.monthname=P.list({N,"Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"})
  local server={allow_reuse_address=1}
  G.HTTPServer=defineDictClass(P, "HTTPServer",{P.attr(ss,"TCPServer")},server)
  server.server_bind=nativeMethod(function(a)
    local x=a[1]
    H.call(P.attr(P.attr(ss,"TCPServer"),"server_bind"),x)
    local addr=P.attr(x,"server_address")
    local host,port=P.get(addr,0),P.get(addr,1)
    x.attrs.server_name=H.method(P.import_module("socket",0),"getfqdn",host)
    x.attrs.server_port=port
    return N
  end)
  G.ThreadingHTTPServer=defineDictClass(P, "ThreadingHTTPServer",{P.attr(ss,"ThreadingMixIn"),G.HTTPServer},{daemon_threads=true})
  G.BaseHTTPRequestHandler=defineDictClass(P, "BaseHTTPRequestHandler",{P.attr(ss,"StreamRequestHandler")},base)
  G.SimpleHTTPRequestHandler=defineDictClass(P, "SimpleHTTPRequestHandler",{G.BaseHTTPRequestHandler},simple)
  simple.__init__=nativeMethod(function(a,k)
    local rest,dir={},N
    for _,pair in ipairs(k) do
      if pair[1]=="directory" then dir=pair[2] else rest[#rest+1]=pair end
    end
    if dir==N then dir=H.method(P.import_module("os",0),"getcwd") end
    a[1].attrs.directory=H.method(P.import_module("os",0),"fspath",dir)
    local up=P.call(P.builtins.super,{G.SimpleHTTPRequestHandler,a[1]},{})
    P.call(P.attr(up,"__init__"),{table.unpack(a,2)},rest)
    return N
  end)
  -- one request per connection (HTTP/1.0): close_connection stays true
  base.handle=nativeMethod(function(a)
    local x=a[1]
    x.attrs.close_connection=true
    H.method(x,"handle_one_request")
    while not P.truth(P.attr(x,"close_connection")) do H.method(x,"handle_one_request") end
    return N
  end)
  base.handle_one_request=nativeMethod(function(a)
    local x=a[1]
    local t=x.attrs
    t.close_connection,t.requestline,t.command=true,"",N
    t.raw_requestline=H.method(t.rfile,"readline",65537)
    if #t.raw_requestline.raw==0 then return N end
    t.requestline=t.raw_requestline.raw:match("^(.*[^\r\n])") or ""
    t.command,t.path,t.request_version=t.requestline:match("^(%S+) +(%S+) +(HTTP/%d+%.%d+)$")
    if not t.command then return H.method(x,"send_error",400) end
    local major,minor=t.request_version:match("HTTP/(%d+)%.(%d+)")
    if #major>10 or #minor>10 then return H.method(x,"send_error",400) end
    if tonumber(major)>=2 then return H.method(x,"send_error",505) end
    t.headers=H.method(client,"parse_headers",t.rfile)
    local handler=H.get(x,"do_"..t.command)
    if handler==N then return H.method(x,"send_error",501) end
    H.call(handler)
    return N
  end)
  local function reason(code)
    return H.method(P.attr(client,"responses"),"get",code,"")
  end
  base.address_string=nativeMethod(function(a) return P.get(P.attr(a[1],"client_address"),0) end)
  base.log_date_time_string=nativeMethod(function(a)
    local d=os.date("*t")
    local mon=P.get(P.attr(a[1],"monthname"),d.month)
    return string.format("%02d/%3s/%04d %02d:%02d:%02d",d.day,mon,d.year,d.hour,d.min,d.sec)
  end)
  base.log_message=nativeMethod(function(a)
    local x=a[1]
    local msg=P.bin("Mod",a[2],P.tuple({table.unpack(a,3)}))
    msg=msg:gsub("[%z\1-\31\127]",function(c) return string.format("\\x%02x",c:byte()) end)
    local line=P.show(H.method(x,"address_string")).." - - ["..H.method(x,"log_date_time_string").."] "..msg.."\n"
    H.method(P.attr(P.import_module("sys",0),"stderr"),"write",line)
    return N
  end)
  base.log_request=nativeMethod(function(a)
    local code,size=H.optional(a[2],"-"),H.optional(a[3],"-")
    local line=P.attr(a[1],"requestline")
    H.method(a[1],"log_message",'"%s" %s %s',line,P.show(code),P.show(size))
    return N
  end)
  base.log_error=nativeMethod(function(a) return P.call(P.attr(a[1],"log_message"),{table.unpack(a,2)},{}) end)
  base.version_string=nativeMethod(function(a) return P.attr(a[1],"server_version").." "..P.attr(a[1],"sys_version") end)
  base.date_time_string=nativeMethod(function(a) return H.method(P.import_module("email.utils",0),"formatdate",a[2] or N,false,true) end)
  base.send_response_only=nativeMethod(function(a)
    local msg=a[3] or N
    if msg==N then msg=reason(a[2]) end
    if msg:find("[\r\n]") then P.fail("ValueError", "a header must not contain a line break") end
    a[1].lines={P.attr(a[1],"protocol_version").." "..a[2].." "..msg}
    return N
  end)
  base.send_response=nativeMethod(function(a)
    local x=a[1]
    H.method(x,"log_request",a[2])
    H.method(x,"send_response_only",a[2],a[3])
    H.method(x,"send_header","Server",H.method(x,"version_string"))
    H.method(x,"send_header","Date",H.method(x,"date_time_string"))
    return N
  end)
  base.send_header=nativeMethod(function(a)
    local s=a[2]..": "..P.show(a[3])
    if s:find("[\r\n]") then P.fail("ValueError", "a header must not contain a line break") end
    table.insert(a[1].lines,s)
    return N
  end)
  base.end_headers=nativeMethod(function(a)
    local x=a[1]
    local s=table.concat(x.lines,"\r\n").."\r\n\r\n"
    H.method(x.attrs.wfile,"write",P.bytes(P.codec.encode(s,"latin-1")))
    x.lines={}
    return N
  end)
  base.send_error=nativeMethod(function(a)
    local x=a[1]
    local msg=a[3] or reason(a[2])
    local s=msg.."\n"
    H.method(x,"log_error","code %d, message %s",a[2],msg)
    H.method(x,"send_response",a[2],a[3])
    H.method(x,"send_header","Content-Type","text/plain; charset=utf-8")
    H.method(x,"send_header","Content-Length",#s)
    H.method(x,"end_headers")
    if x.attrs.command~="HEAD" then H.method(x.attrs.wfile,"write",P.bytes(s)) end
    return N
  end)
  -- (a packed file is sent as that, not as what is in it; other names are mimetypes' matter)
  local packed={[".gz"]="application/gzip",[".Z"]="application/octet-stream",[".bz2"]="application/x-bzip2",
    [".xz"]="application/x-xz"}
  local function serve(a)
    local x=a[1]
    local path=P.import_module("posixpath",0)
    local root=H.method(path,"realpath",x.attrs.directory)
    local s=H.method(P.import_module("urllib.parse",0),"unquote",x.attrs.path:match("^[^?#]*"))
    if s:find("%z") then return H.method(x,"send_error",400) end
    local file=H.method(path,"realpath",root.."/"..s)
    if H.method(path,"isdir",file) then file=H.method(path,"realpath",file.."/index.html") end
    if root~="/" and file:sub(1,#root+1)~=root.."/" or not H.method(path,"isfile",file) then return H.method(x,"send_error",404) end
    local f=H.call(P.builtins.open,file,"rb")
    local data=H.method(f,"read")
    H.method(f,"close")
    local ext=file:match("%.[^./]+$") or ""
    local mime=packed[ext] or packed[ext:lower()] or P.get(H.method(P.import_module("mimetypes",0),"guess_file_type",file),0)
    H.method(x,"send_response",200)
    H.method(x,"send_header","Content-Type",mime==N and "application/octet-stream" or mime)
    H.method(x,"send_header","Content-Length",#data.raw)
    H.method(x,"end_headers")
    if x.attrs.command=="GET" then H.method(x.attrs.wfile,"write",data) end
    return N
  end
  simple.do_GET=nativeMethod(serve)
  simple.do_HEAD=simple.do_GET
end
return M
