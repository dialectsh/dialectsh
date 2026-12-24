-- SPDX-License-Identifier: MIT
-- Adapt binary input to the stream reader, retaining unread bytes across calls.
return function(P,G,H)
  local bind=R.need("python/testargs")(P)
  local function unsupported(message)
    P.raise(H.call(P.UnsupportedOperation,message))
  end
  G.BufferedReader,G.BufferedRandom=P.BufferedReader,P.Binary
  for _,cls in ipairs({G.BufferedReader,G.BufferedRandom}) do
    local random=cls==G.BufferedRandom
    cls.constructor=P.native(function(a,k)
      local opts=bind(a,k,"raw buffer_size",1)
      local raw=opts.raw
      local size=P.index(H.optional(opts.buffer_size,G.DEFAULT_BUFFER_SIZE))
      if size<=0 then P.fail("ValueError","buffer size must be strictly positive") end
      if type(raw)~="table" or not raw.stream or not raw.stream.binary then
        P.fail("AttributeError", "'"..P.type_name(raw).."' object has no attribute 'readable'")
      end
      local source=raw.stream
      if source.closed then P.fail("ValueError","I/O operation on closed file") end
      if random and not source.seek then unsupported("File or stream is not seekable.") end
      if not source.readable then unsupported("File or stream is not readable.") end
      if random and not source.writable then unsupported("File or stream is not writable.") end
      local s={binary=true,readable=true,writable=random,name=source.name,mode=source.mode,fd=source.fd}
      local function unread() return #s.buf-s.at+1 end
      function s.pull()
        return P.buffer(H.method(raw,"read",size))
      end
      if source.tell then
        function s.tell() return H.method(raw,"tell")-unread() end
      end
      if source.seek then
        function s.seek(n,where)
          local pos=H.method(raw,"seek",n,where=="end" and 2 or 0)
          s.buf,s.at="",1
          return pos
        end
      end
      if random then
        local function sync()
          if unread()>0 then s.seek(s.tell(),"set") end
        end
        function s.push(bytes)
          sync()
          H.method(raw,"write",P.bytes(bytes))
        end
        function s.truncate(n)
          sync()
          return H.method(raw,"truncate",n)
        end
      end
      function s.close() H.method(raw,"close") end
      local obj=P.stream(s,cls)
      obj.attrs.raw=raw
      return obj
    end)
  end
end
