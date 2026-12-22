-- SPDX-License-Identifier: MIT
-- pure/lamuse.lua: the library methods that use the value of the lambda they are given, as their last argument (spec/10
-- "Transparent grouping"). A lambda that ends in a command block alone gives null, so it is refused there: written
-- inline by the compiler (lib/fe_dsh.lua, D29), kept in a value by the runtime (lib/rt/dshcore.lua) before the first
-- call. One list for both. let and ifEmpty give the lambda's value as their own, so they use it only where their own
-- value is used: the compiler tells those apart and is not told here. A list of names, no code. MIT
return [[map mapIndexed mapNotNull flatMap filter filterNot filterIndexed sortedBy sortedByDescending sortBy groupBy
  associate associateBy associateWith distinctBy fold reduce sumOf maxBy minBy any all none count first last firstOrNull
  find partition mapValues mapKeys lastOrNull takeWhile dropWhile removeIf removeAll retainAll getOrPut replace replaceFirst joinToString
  sortByDescending sortWith sortedWith]]
