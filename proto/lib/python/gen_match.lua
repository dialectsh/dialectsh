-- SPDX-License-Identifier: MIT
-- Emit match statements for gen.lua. Adds the pattern methods to its generator class.
local reject = require("diagnostics").reject

return function(Gen, unpack_call, strings)
  function Gen:require_match(test, failure)
    self:put("if not (" .. test .. ") then goto " .. failure .. " end")
  end

  local function wildcard(pattern)
    return (pattern.kind == "MatchAs" or pattern.kind == "MatchStar") and not pattern.name
  end

  function Gen:sequence_pattern(pattern, value, captures, failure)
    local items, star = pattern.patterns, pattern.star
    local count = #items
    self:require_match("P.match_sequence(" .. value .. ", " .. count .. ", " .. tostring(star ~= nil) .. ")", failure)
    local discard = star and wildcard(items[star])
    local unpacked
    for i, sub in ipairs(items) do
      if not wildcard(sub) then
        local item
        if discard then
          -- With *_ CPython indexes just the required items. A failed
          -- prefix must not trigger indexing or length checks for the tail.
          local index = i - 1
          if i > star then index = "P.length(" .. value .. ") - " .. (count - i + 1) end
          item = self:temp("P.get(" .. value .. ", " .. index .. ")")
        else
          unpacked = unpacked or self:temp(unpack_call(value, count, star))
          item = unpacked .. "[" .. i .. "]"
        end
        self:pattern(sub, item, captures, failure)
      end
    end
  end

  function Gen:mapping_pattern(pattern, value, captures, failure)
    self:require_match("P.match_mapping(" .. value .. ", " .. #pattern.keys .. ")", failure)
    local keys = "{}"
    if #pattern.keys > 0 then
      keys = self:temp(self:vector(pattern.keys))
      local values = self:temp("P.match_keys(" .. value .. ", " .. keys .. ")")
      self:require_match(values, failure)
      for i, sub in ipairs(pattern.patterns) do
        self:pattern(sub, values .. "[" .. i .. "]", captures, failure)
      end
    end
    if pattern.rest then
      self:put(captures[pattern.rest] .. " = P.match_rest(" .. value .. ", " .. keys .. ")")
    end
  end

  function Gen:or_pattern(pattern, value, captures, failure)
    local done = self:label()
    for i, sub in ipairs(pattern.patterns) do
      if i == #pattern.patterns then
        self:pattern(sub, value, captures, failure)
      else
        local next_arm = self:label()
        self:pattern(sub, value, captures, next_arm)
        self:put("goto " .. done)
        self:put("::" .. next_arm .. "::")
      end
    end
    self:put("::" .. done .. "::")
  end

  function Gen:class_pattern(pattern, value, captures, failure)
    local cls = self:expr(pattern.cls)
    local count, names = #pattern.patterns, strings(pattern.kwd_attrs)
    local attrs = self:temp("P.match_class(" .. value .. ", " .. cls .. ", " .. count .. ", " .. names .. ")")
    self:require_match(attrs, failure)
    for i, sub in ipairs(pattern.patterns) do
      self:pattern(sub, attrs .. "[" .. i .. "]", captures, failure)
    end
    for i, sub in ipairs(pattern.kwd_patterns) do
      self:pattern(sub, attrs .. "[" .. (count + i) .. "]", captures, failure)
    end
  end

  function Gen:pattern(pattern, value, captures, failure)
    local kind = pattern.kind
    self:set_line(pattern.line)
    if kind == "MatchAs" or kind == "MatchStar" then
      if pattern.pattern then self:pattern(pattern.pattern, value, captures, failure) end
      if pattern.name then self:put(captures[pattern.name] .. " = " .. value) end
    elseif kind == "MatchValue" then
      self:require_match("P.truth(P.eq(" .. value .. ", " .. self:expr(pattern.value) .. "))", failure)
    elseif kind == "MatchSingleton" then
      self:require_match(value .. " == " .. self:expr(pattern.value), failure)
    elseif kind == "MatchOr" then
      self:or_pattern(pattern, value, captures, failure)
    elseif kind == "MatchSequence" then
      self:sequence_pattern(pattern, value, captures, failure)
    elseif kind == "MatchMapping" then
      self:mapping_pattern(pattern, value, captures, failure)
    elseif kind == "MatchClass" then
      self:class_pattern(pattern, value, captures, failure)
    else
      reject(pattern)
    end
  end

  -- Each case has a failure label, shared by nested patterns and the guard.
  -- OR alternatives jump to their next arm on failure.
  function Gen:match_statement(stmt)
    local subject = self:expr(stmt.subject)
    local done = self:label()
    for _, case in ipairs(stmt.cases) do
      local failure, captures = self:label(), {}
      self:open("do")
      -- Stage by spelling so alternatives can bind in different orders.
      -- Commit after the full pattern succeeds, even if its guard is false.
      for _, target in ipairs(case.targets) do captures[target.capture] = self:fresh() end
      self:pattern(case.pattern, subject, captures, failure)
      for _, target in ipairs(case.targets) do self:store(target, captures[target.capture]) end
      if case.guard then
        self:set_line(case.guard.line)
        self:require_match(self:condition(case.guard), failure)
      end
      self:clear_slots(1)
      self:block(case.body)
      self:put("goto " .. done)
      self:close()
      self:put("::" .. failure .. "::")
    end
    self:put("::" .. done .. "::")
  end
end
