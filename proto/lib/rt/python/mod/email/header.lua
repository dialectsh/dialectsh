-- SPDX-License-Identifier: MIT
-- Python imports email.header for decoding encoded words in header values.
local M = {}
-- The next encoded word from POS on, "=?charset?q?text?=" with the text in one line: its first and last place, the
-- charset, the encoding and the text. The end is searched again only when it was passed, so the time is linear.
local function encoded_word(s,pos)
  local stop,newline
  while true do
    local i,_,charset,encoding,first=s:find("=%?([^?]*)%?([BbQq])%?()",pos)
    if not i then return end
    if not stop or stop<first then stop=s:find("?=",first,true) end
    if not stop then return end
    if not newline or newline<first then newline=s:find("\n",first,true) or #s+1 end
    if stop<newline then return i,stop+1,charset,encoding,s:sub(first,stop-1) end
    pos=i+2
  end
end
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local errors=P.import_module("email.errors",0)
  -- A line as pieces: plain text {text=}, and encoded words {text=, encoding=, charset=}. Blanks at its start go.
  local function pieces(line,words)
    local pos=#line-#H.method(line,"lstrip")+1
    while true do
      local first,last,charset,encoding,text=encoded_word(line,pos)
      local plain=line:sub(pos,(first or #line+1)-1)
      if plain~="" then words[#words+1]={text=plain} end
      if not first then return end
      words[#words+1]={text=text,encoding=encoding:lower(),charset=charset:lower()}
      pos=last+1
    end
  end
  local function plain_bytes(s)
    local out={}
    for _,cp in utf8.codes(s,true) do
      out[#out+1]=cp<256 and string.char(cp) or string.format(cp<65536 and "\\u%04x" or "\\U%08x",cp)
    end
    return table.concat(out)
  end
  local function decode(word)
    local text=word.text
    if word.encoding=="q" then
      return plain_bytes(text:gsub("_"," "):gsub("=(%x%x)",function(h) return utf8.char(tonumber(h,16)) end))
    elseif word.encoding=="b" then
      local ok,bytes=pcall(H.method,P.import_module("base64",0),"b64decode",text..("="):rep(-#text%4))
      if ok then return bytes.raw end
      if not P.is_exception(bytes) or not P.matches(bytes,P.builtins.ValueError) then error(bytes,0) end
      P.raise(H.call(P.attr(errors,"HeaderParseError"),"Base64 decoding error"))
    end
    return plain_bytes(text)
  end
  G.decode_header=P.native(function(a)
    local s=a[1]
    if not encoded_word(s,1) then return P.list({P.tuple({s,P.none})}) end
    local words,out={},{}
    for line in P.iter(H.method(s,"splitlines")) do pieces(line,words) end
    for i,word in ipairs(words) do
      local before,after=words[i-1],words[i+1]
      -- blanks between two encoded words only separate them
      local separator=not word.encoding and before and before.encoding and after and after.encoding
        and H.method(word.text,"isspace")
      if not separator then
        local bytes,prev=decode(word),out[#out]
        if prev and prev.charset==word.charset then
          if not word.charset then prev[#prev+1]=" " end
          prev[#prev+1]=bytes
        else out[#out+1]={bytes,charset=word.charset} end
      end
    end
    for i,word in ipairs(out) do out[i]=P.tuple({P.bytes(table.concat(word)),word.charset or P.none}) end
    return P.list(out)
  end)
end
return M
