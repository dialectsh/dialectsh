-- SPDX-License-Identifier: MIT
-- Share types and constants with the primitive module.
local skip = R.need("python/stream_skip")
local M = {}
function M.init(P,G)
  local module = P.import_module("_lzma",0)
  for key in ([[
    LZMAError LZMACompressor LZMADecompressor compress decompress is_check_supported
    FORMAT_AUTO FORMAT_XZ FORMAT_ALONE FORMAT_RAW PRESET_DEFAULT PRESET_EXTREME
    CHECK_NONE CHECK_CRC32 CHECK_CRC64 CHECK_SHA256 CHECK_UNKNOWN
    FILTER_LZMA1 FILTER_LZMA2 FILTER_DELTA FILTER_X86 FILTER_POWERPC FILTER_IA64
    FILTER_ARM FILTER_ARMTHUMB FILTER_SPARC MODE_FAST MODE_NORMAL
    MF_HC3 MF_HC4 MF_BT2 MF_BT3 MF_BT4
  ]]):gmatch("%S+") do G[key] = P.attr(module,key) end
  local H = R.need("python/stdlib")(P)
  local io = P.import_module("io",0)
  local N,fail = P.none,P.fail
  local ns = {__module__="lzma"}
  G.LZMAFile = P.class("LZMAFile",{P.Binary},ns)
  ns.read1 = P.native_method(function(a,k)
    local opts = H.bind(a,k,{"self","size"})
    local size = P.index(opts.size or -1)
    return H.method(a[1],"read",size<0 and 8192 or size)
  end)
  ns.peek = P.native_method(function(a,k)
    local opts = H.bind(a,k,{"self","size"})
    if opts.size ~= nil then P.index(opts.size) end
    local s = a[1].stream
    if s.closed then fail("ValueError","I/O operation on closed file") end
    if not s.readable then P.raise(P.make_exception(P.UnsupportedOperation,{"not readable"})) end
    if s.at>#s.buf then s.buf,s.at = s.pull(),1 end
    return P.bytes(s.buf:sub(s.at))
  end)
  local short = "Compressed file ended before the end-of-stream marker was reached"
  local following = R.need("python/lzma_xz").following
  local function install_reader(s,file,decoder,make,raw)
    local pos,done = 0,false
    local function more() return P.buffer(H.method(file,"read",8192)) end
    function s.pull()
      while not done do
        local input = P.bytes("")
        if decoder.attrs.eof then
          local data,wrong = decoder.attrs.unused_data.raw,nil
          if data == "" then data = more() end
          if not raw then data,wrong = following(data,more) end
          if wrong then fail("EOFError",short) end
          if not data or data == "" then done = true; break end
          decoder,input = make(),P.bytes(data)
        elseif decoder.attrs.needs_input then
          input = H.method(file,"read",8192)
          if #P.buffer(input) == 0 then fail("EOFError",short) end
        end
        local text = P.buffer(H.method(decoder,"decompress",input,65536))
        pos = pos+#text
        if #text>0 then return text end
      end
      return ""
    end
    function s.tell() return pos-(#s.buf-s.at+1) end
    function s.seek(offset,origin)
      if origin == "end" then
        while s.pull() ~= "" do end
        offset = pos+offset
        s.buf,s.at = "",1
      end
      if offset < s.tell() then
        H.method(file,"seek",0)
        decoder,pos,done,s.buf,s.at = make(),0,false,"",1
      end
      return skip(s,offset)
    end
  end
  local function open(a,k,public)
    if #a>2 then P.bad_call(a, nil, 0, 2) end
    local fields = {"filename","mode","format","check","preset","filters"}
    if public then fields[7],fields[8],fields[9] = "encoding","errors","newline" end
    local v = H.bind(a,k,fields)
    if v.filename == nil then P.missing_arguments(v, {"filename"}, 1) end
    local mode = H.optional(v.mode,"rb")
    if type(mode) ~= "string" then fail("TypeError", "invalid mode: "..P.repr(mode)) end
    local base,flag = mode:match("^([rwax])([bt]?)$")
    if not base or flag=="t" and not public then fail("ValueError","Invalid mode") end
    local text = {H.optional(v.encoding,N),H.optional(v.errors,N),H.optional(v.newline,N)}
    for _,value in ipairs(text) do
      if flag~="t" and value~=N then fail("ValueError","Unsupported argument for binary mode") end
    end
    local reading = base=="r"
    local format,filters = v.format,H.optional(v.filters,N)
    if format==nil or format==N then format = reading and G.FORMAT_AUTO or G.FORMAT_XZ end
    local check,preset = H.optional(v.check,-1),H.optional(v.preset,N)
    local s = {mode=reading and "rb" or "wb",binary=true,readable=reading,writable=not reading}
    local file = v.filename
    local own = H.get(file,"read")==N and H.get(file,"write")==N
    local encoder,decoder
    local function make() return H.call(G.LZMADecompressor,format,N,filters) end
    if reading then
      if check~=-1 or preset~=N then fail("ValueError","Cannot specify a check or preset for reading") end
      decoder = make()
    else
      encoder = H.call(G.LZMACompressor,format,check,preset,filters)
      local pos = 0
      function s.push(raw)
        H.method(file,"write",H.method(encoder,"compress",P.bytes(raw)))
        pos = pos+#raw
      end
      function s.tell() return pos end
    end
    if own then
      file = H.call(P.builtins.open,file,base.."b")
    end
    if reading then install_reader(s,file,decoder,make,format==G.FORMAT_RAW) end
    s.name = H.get(file,"name")
    if type(file)=="table" and file.stream then s.fd = file.stream.fd end
    function s.close()
      if encoder then H.method(file,"write",H.method(encoder,"flush")) end
      if own then H.method(file,"close") end
    end
    local obj = P.stream(s,G.LZMAFile)
    if flag=="t" then return H.method(io,"TextIOWrapper",obj,table.unpack(text)) end
    return obj
  end
  G.LZMAFile.constructor = P.native(function(a,k) return open(a,k,false) end)
  G.open = P.native(function(a,k) return open(a,k,true) end)
end
return M
