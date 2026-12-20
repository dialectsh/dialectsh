-- SPDX-License-Identifier: MIT
-- Invert the pickletools catalogue for the pickle reader and writer.
local op = {}
for byte, name in pairs(R.need("python/pickle_codes")) do
  op[name] = byte
end
return op
