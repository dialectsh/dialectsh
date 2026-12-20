-- SPDX-License-Identifier: MIT
-- __future__ directives also perform an ordinary import. Keep the public
-- feature object per interpreter and let the usual import hook bind aliases.
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local M = {filename="<frozen __future__>"}

function M.init(P, G)
  local function release(field)
    return P.native_method(function(args, kw)
      checkPositional(P, args, kw, 1)
      return P.attr(args[1], field)
    end)
  end
  local fields = {
    __module__ = "__future__",
    getOptionalRelease = release("optional"),
    getMandatoryRelease = release("mandatory"),
    __repr__ = P.native_method(function(args, kw)
      checkPositional(P, args, kw, 1)
      local obj = args[1]
      local parts = {P.attr(obj, "optional"), P.attr(obj, "mandatory"), P.attr(obj, "compiler_flag")}
      return "_Feature" .. P.repr(P.tuple(parts))
    end),
  }
  local feature = P.class("_Feature", {}, fields, {"__module__", "getOptionalRelease", "getMandatoryRelease", "__repr__"})
  G._Feature = feature
  local names, public = {}, {"all_feature_names"}
  local function define(name, flag, bits, optional, mandatory)
    local obj = P.instance(feature)
    P.write_attribute(obj, "optional", P.tuple(optional))
    P.write_attribute(obj, "mandatory", mandatory and P.tuple(mandatory) or P.none)
    P.write_attribute(obj, "compiler_flag", bits)
    G[flag], G[name] = bits, obj
    names[#names+1], public[#public+1] = name, name
  end
  local first = {3, 0, 0, "alpha", 0}
  define("nested_scopes", "CO_NESTED", 16, {2, 1, 0, "beta", 1}, {2, 2, 0, "alpha", 0})
  define("generators", "CO_GENERATOR_ALLOWED", 0, {2, 2, 0, "alpha", 1}, {2, 3, 0, "final", 0})
  define("division", "CO_FUTURE_DIVISION", 0x20000, {2, 2, 0, "alpha", 2}, first)
  define("absolute_import", "CO_FUTURE_ABSOLUTE_IMPORT", 0x40000, {2, 5, 0, "alpha", 1}, first)
  define("with_statement", "CO_FUTURE_WITH_STATEMENT", 0x80000, {2, 5, 0, "alpha", 1}, {2, 6, 0, "alpha", 0})
  define("print_function", "CO_FUTURE_PRINT_FUNCTION", 0x100000, {2, 6, 0, "alpha", 2}, first)
  define("unicode_literals", "CO_FUTURE_UNICODE_LITERALS", 0x200000, {2, 6, 0, "alpha", 2}, first)
  define("barry_as_FLUFL", "CO_FUTURE_BARRY_AS_BDFL", 0x400000, {3, 1, 0, "alpha", 2}, {4, 0, 0, "alpha", 0})
  define("generator_stop", "CO_FUTURE_GENERATOR_STOP", 0x800000, {3, 5, 0, "beta", 1}, {3, 7, 0, "alpha", 0})
  define("annotations", "CO_FUTURE_ANNOTATIONS", 0x1000000, {3, 7, 0, "beta", 1})
  G.all_feature_names = P.list(names)
  G.__all__ = P.list(public)
end

return M
