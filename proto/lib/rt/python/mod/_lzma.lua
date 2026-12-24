-- SPDX-License-Identifier: MIT
-- XZ and single-filter FORMAT_RAW LZMA2 streams. The writer emits stored chunks.
local M = {}
function M.init(P,G)
  local H = R.need("python/stdlib")(P)
  local lzma2 = R.need("python/lzma2")
  local xz = R.need("python/lzma_xz")
  local N,fail = P.none,P.fail
  G.FORMAT_AUTO,G.FORMAT_XZ,G.FORMAT_ALONE,G.FORMAT_RAW = 0,1,2,3
  G.CHECK_NONE,G.CHECK_UNKNOWN,G.FILTER_LZMA2 = 0,16,33
  G.CHECK_CRC32,G.CHECK_CRC64,G.CHECK_SHA256 = 1,4,10
  G.PRESET_DEFAULT,G.PRESET_EXTREME = 6,0x80000000
  G.FILTER_LZMA1,G.FILTER_DELTA = 0x4000000000000001,3
  G.FILTER_X86,G.FILTER_POWERPC,G.FILTER_IA64 = 4,5,6
  G.FILTER_ARM,G.FILTER_ARMTHUMB,G.FILTER_SPARC = 7,8,9
  G.MODE_FAST,G.MODE_NORMAL = 1,2
  G.MF_HC3,G.MF_HC4,G.MF_BT2,G.MF_BT3,G.MF_BT4 = 3,4,18,19,20
  G.is_check_supported = P.native(function(a,k)
    if #a ~= 1 or #k ~= 0 then P.bad_call(a, k, 1, 1) end
    return xz.supported[P.index(a[1])] or false
  end)
  G.LZMAError = P.class("LZMAError",{P.builtins.Exception},{__module__="_lzma"})
  local function invalid(why)
    P.raise(P.make_exception(G.LZMAError,{why or "Corrupt input data"}))
  end
  local function unsupported()
    fail("NotImplementedError","only FORMAT_XZ and FORMAT_RAW with a single LZMA2 filter is supported")
  end
  local function options(opts,writing)
    local fmt = opts.format == nil and (writing and 1 or 0) or P.index(opts.format)
    local chain = opts.filters
    local filtered = chain ~= nil and chain ~= N
    local check = opts.check == nil and -1 or P.index(opts.check)
    if fmt == G.FORMAT_ALONE then unsupported() end
    if fmt == G.FORMAT_RAW then
      if check ~= -1 and check ~= 0 then fail("ValueError","Integrity checks are only supported by FORMAT_XZ") end
      if opts.memlimit ~= nil and opts.memlimit ~= N then fail("ValueError","Cannot specify memory limit with FORMAT_RAW") end
      if not filtered then fail("ValueError","Must specify filters for FORMAT_RAW") end
      check = nil
    elseif fmt ~= G.FORMAT_XZ and (writing or fmt ~= G.FORMAT_AUTO) then
      fail("ValueError","Invalid container format: "..fmt)
    elseif not writing then
      if filtered then fail("ValueError","Cannot specify filters except with FORMAT_RAW") end
      return
    else
      if check == -1 then check = G.CHECK_CRC64 end
      if not xz.supported[check] then invalid("Unsupported integrity check") end
    end
    local preset = opts.preset
    if not filtered then
      local level = (preset == nil or preset == N) and 6 or P.index(preset)
      local power = ({[0]=18,20,21,22,22,23,23,24,25,26})[level & ~G.PRESET_EXTREME]
      if not power then invalid("Invalid compression preset: "..level) end
      return 1 << power,check
    end
    if preset ~= nil and preset ~= N then fail("ValueError","Cannot specify both preset and filter chain") end
    local n = P.length(chain)
    if n == 0 then invalid("Internal error") end
    if n ~= 1 then unsupported() end
    local spec = P.payload(P.get(chain,0))
    if P.kind(spec) ~= "dict" then fail("TypeError","Filter specifier must be a dict") end
    local id = P.lookup(spec,"id")
    if id == nil then fail("ValueError",'Filter specifier must have an "id" entry') end
    if P.index(id) ~= G.FILTER_LZMA2 then unsupported() end
    for _,key in ipairs(spec.keys) do
      if key ~= "id" and key ~= "dict_size" then unsupported() end
    end
    local value = P.lookup(spec,"dict_size")
    local window = value == nil and 8388608 or P.index(value)
    if window < 0 or window > 0xffffffff or writing and window < 4096 then invalid("Invalid or unsupported options") end
    return math.max(4096,window),check
  end

  local compressor = {__module__="_lzma"}
  local decoder = {__module__="_lzma"}
  G.LZMACompressor = P.class("LZMACompressor",{},compressor)
  G.LZMADecompressor = P.class("LZMADecompressor",{},decoder)

  local function writer(opts)
    local window,check = options(opts,true)
    local obj = P.instance(G.LZMACompressor)
    if check then obj.xz = xz.encoder(window,check) end
    obj.pending,obj.control = "",1
    return obj
  end
  local function write(obj,input,final)
    local data,out = obj.pending .. input,{}
    local i = 1
    while i <= #data and (final or #data-i+1 >= 65536) do
      local count = math.min(65536,#data-i+1)
      out[#out+1] = string.pack(">BI2",obj.control,count-1)
      out[#out+1] = data:sub(i,i+count-1)
      obj.control,i = 2,i+count
    end
    obj.pending = data:sub(i)
    if final then
      obj.closed = true
      out[#out+1] = "\0"
    end
    local result = table.concat(out)
    return obj.xz and obj.xz(input,result,final) or result
  end
  G.LZMACompressor.constructor = P.native(function(a,k)
    return writer(H.bind(a,k,{"format","check","preset","filters"}))
  end)
  compressor.compress = P.native_method(function(a,k)
    if #a ~= 2 or #k ~= 0 then P.bad_call(a, k, 2, 2) end
    if a[1].closed then fail("ValueError","Compressor has been flushed") end
    return P.bytes(write(a[1],P.buffer(a[2]),false))
  end)
  compressor.flush = P.native_method(function(a,k)
    if #a ~= 1 or #k ~= 0 then P.bad_call(a, k, 1, 1) end
    if a[1].closed then fail("ValueError","Repeated call to flush()") end
    return P.bytes(write(a[1],"",true))
  end)
  G.compress = P.native(function(a,k)
    local opts = H.bind(a,k,{"data","format","check","preset","filters"})
    return P.bytes(write(writer(opts),P.buffer(opts.data),true))
  end)

  local function reader(opts)
    local obj = P.instance(G.LZMADecompressor)
    local window = options(opts,false)
    obj.input,obj.pending = "",""
    obj.attrs.check,obj.attrs.eof,obj.attrs.needs_input = 0,false,true
    if window then
      obj.next_chunk = lzma2.decoder(window,invalid)
    else
      local limit
      if opts.memlimit ~= nil and opts.memlimit ~= N then
        limit = P.index(opts.memlimit)
        if limit < 0 then fail("OverflowError", "can't convert negative value to unsigned int") end
      end
      obj.attrs.check = G.CHECK_UNKNOWN
      obj.next_chunk = xz.decoder(obj.attrs,limit,invalid)
    end
    obj.attrs.unused_data = P.bytes("")
    return obj
  end
  local function read(obj,input,limit)
    if obj.attrs.eof then fail("EOFError","Already at end of stream") end
    local raw = obj.input .. input
    local out,size,i = {obj.pending},#obj.pending,1
    while limit < 0 or size < limit do
      local text,nextpos,done = obj.next_chunk(raw,i)
      if not text then break end
      i = nextpos
      if done then
        obj.attrs.eof = true
        obj.attrs.unused_data = P.bytes(raw:sub(i))
        break
      end
      size = size+#text
      if size > 0x10000000 then fail("MemoryError") end
      out[#out+1] = text
    end
    obj.input = obj.attrs.eof and "" or raw:sub(i)
    obj.attrs.needs_input = not obj.attrs.eof and (limit < 0 or size < limit)
    local result = table.concat(out)
    obj.pending = ""
    if limit >= 0 and size > limit then
      obj.pending = result:sub(limit+1)
      result = result:sub(1,limit)
    end
    return result
  end
  G.LZMADecompressor.constructor = P.native(function(a,k)
    return reader(H.bind(a,k,{"format","memlimit","filters"}))
  end)
  decoder.decompress = P.native_method(function(a,k)
    local opts = H.bind(a,k,{"self","data","max_length"})
    if opts.data == nil then P.missing_arguments(opts, {"data"}, 1) end
    local limit = opts.max_length == nil and -1 or P.index(opts.max_length)
    return P.bytes(read(opts.self,P.buffer(opts.data),limit))
  end)
  G.decompress = P.native(function(a,k)
    local opts = H.bind(a,k,{"data","format","memlimit","filters"})
    local data,out = P.buffer(opts.data),{}
    local raw = opts.format ~= nil and P.index(opts.format) == G.FORMAT_RAW
    local short = "Compressed data ended before the end-of-stream marker was reached"
    repeat
      local obj = reader(opts)
      local ok,result = pcall(read,obj,data,-1)
      if not ok then
        -- (a stream without a header cannot be told from other bytes)
        if raw and #out > 0 and P.is_exception(result) and P.matches(result,G.LZMAError) then break end
        error(result,0)
      end
      if not obj.attrs.eof then invalid(short) end
      out[#out+1] = result
      local wrong
      data = obj.attrs.unused_data.raw
      if data ~= "" and not raw then data,wrong = xz.following(data,function() return "" end) end
      if wrong then invalid(short) end
    until not data or data == ""
    return P.bytes(table.concat(out))
  end)
end
return M
