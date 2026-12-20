-- SPDX-License-Identifier: MIT
-- nu/errors.lua: nu's tagged errors. Every error site of the nu frontend names nu's own code (nu::parser::*,
-- nu::compile::*, nu::shell::*), a message and a span; fe_nu prints it in the shape of nu's `--error-style plain`. MIT
--
-- A span is {file = id, s = first byte, e = byte after the last} with byte offsets from 1 into the file's source,
-- as registered with E.file; e == s is an empty span (a point, as "expected `]` here" at the end of input).
-- An error is the table {k="nu", code=, m=, span=, help=, label=, pass=}; E.raise throws it with error(t, 0).
local E = {}

-- The codes the conformance suite expects (t/nu/conformance/tests, `# error:` headers; count in the suite after
-- the message) and the pass that raises each: parse (lex.lua and parse.lua), type (check.lua; nu reports these
-- from its parser, hence nu::parser::), compile (gen.lua), runtime (rt/). msg is nu's own text, {..} a hole the
-- raiser fills; help likewise. A code missing here may still be raised: it gets pass "parse" or "runtime" by
-- its prefix and no default text.
E.CODES = {
  -- lexing, delimiters, literals
  ["nu::parser::unclosed_delimiter"] = {pass="parse", msg="Unclosed delimiter."},
  ["nu::parser::unbalanced_delimiter"] = {pass="parse", msg="Unbalanced delimiter."},
  ["nu::parser::extra_token_after_closing_delimiter"] = {pass="parse", msg="Invalid characters after closing delimiter",
      help="Remove these characters, or check that a delimiter closed too early above."},
  ["nu::parser::unexpected_eof"] = {pass="parse", msg="Unexpected end of code."},
  ["nu::parser::invalid_binary_string"] = {pass="parse", msg="Invalid binary string."},
  ["nu::parser::literal_too_large"] = {pass="parse", msg="Invalid literal"},
  ["nu::parser::non_utf8"] = {pass="parse", msg="Non-UTF8 string."},
  ["nu::parser::shell_andand"] = {pass="parse", msg="The '&&' operator is not supported in Nushell",
      help="use ';' instead of the shell '&&', or 'and' instead of the boolean '&&'"},
  ["nu::parser::shell_oror"] = {pass="parse", msg="The '||' operator is not supported in Nushell",
      help="use 'try' instead of the shell '||', or 'or' instead of the boolean '||'"},
  ["nu::parser::shell_err"] = {pass="parse", msg="The '2>' shell operation is 'err>' in Nushell."},
  ["nu::parser::shell_outerr"] = {pass="parse", msg="The '2>&1' shell operation is 'out+err>' in Nushell.",
      help="Nushell redirection will write all of stdout before stderr."},
  ["nu::parser::incomplete_math_expression"] = {pass="parse", msg="Incomplete math expression."},
  ["nu::parser::unexpected_redirection"] = {pass="parse", msg="Unexpected redirection."},
  ["nu::parser::multiple_redirections"] = {pass="parse", msg="Multiple redirections provided for {0}."},
  ["nu::parser::missing_columns"] = {pass="parse", msg="Missing columns."},
  ["nu::parser::extra_columns"] = {pass="parse", msg="Extra columns."},
  ["nu::parser::column_defined_twice"] = {pass="parse", msg="Record field or table column used twice: {0}"},
  -- signature-driven argument parsing
  ["nu::parser::parse_mismatch"] = {pass="parse", msg="Parse mismatch: expected {0}."},
  ["nu::parser::parse_mismatch_with_full_string_msg"] = {pass="parse", msg="Parse mismatch: expected {0}."},
  ["nu::parser::parse_mismatch_with_did_you_mean"] = {pass="parse", msg="Parse mismatch: expected {0}."},
  ["nu::parser::missing_positional"] = {pass="parse", msg="Missing required positional argument.", help="Usage: {usage}. Use `--help` for more information."},
  ["nu::parser::extra_positional"] = {pass="parse", msg="Extra positional argument.", help="Usage: {usage}"},
  ["nu::parser::unknown_flag"] = {pass="parse", msg="The `{0}` command doesn't have flag `{1}`."},
  ["nu::parser::missing_flag_param"] = {pass="parse", msg="Missing flag argument."},
  ["nu::parser::unexpected_spread_arg"] = {pass="parse", msg="This command does not have a ...rest parameter"},
  ["nu::parser::keyword_missing_arg"] = {pass="parse", msg="Missing argument to `{1}`."},
  ["nu::parser::expected_keyword"] = {pass="parse", msg="Expected keyword."},
  ["nu::parser::unexpected_keyword"] = {pass="parse", msg="Unexpected keyword.", help="'{0}' keyword is allowed only in a module."},
  ["nu::parser::incorrect_value"] = {pass="parse", msg="Incorrect value"},
  ["nu::parser::unknown_command"] = {pass="parse", msg="Unknown command."},
  ["nu::parser::error"] = {pass="parse"},
  -- names, scope, definitions
  ["nu::parser::variable_not_found"] = {pass="parse", msg="Variable not found."},
  ["nu::parser::assignment_requires_mutable_variable"] = {pass="parse", msg="Assignment to an immutable variable.",
      help="declare the variable with `mut`, or shadow it again with `let`"},
  ["nu::parser::assignment_mismatch"] = {pass="parse"},
  ["nu::parser::name_is_keyword"] = {pass="parse", msg="Can't use parser keyword `{0}` as {1} name."},
  ["nu::parser::name_is_builtin_var"] = {pass="parse", msg="`{0}` used as variable name."},
  ["nu::parser::duplicate_parameter"] = {pass="parse", msg="Duplicate parameter or flag."},
  ["nu::parser::duplicate_command_def"] = {pass="parse", msg="Duplicate command definition within a block."},
  ["nu::parser::required_after_optional"] = {pass="parse", msg="Required positional parameter after optional parameter"},
  ["nu::parser::positional_after_rest"] = {pass="parse", msg="Positional parameter after the rest parameter."},
  ["nu::parser::multiple_rest_params"] = {pass="parse", msg="Multiple rest params."},
  ["nu::parser::missing_type"] = {pass="parse", msg="Missing type."},
  ["nu::parser::unknown_type"] = {pass="parse", msg="Unknown type."},
  ["nu::parser::non_constant_default_value"] = {pass="parse", msg="Default values should be constant expressions."},
  ["nu::parser::unknown_state"] = {pass="parse", msg="Unknown state."},
  ["nu::parser::attribute_requires_definition"] = {pass="parse", msg="Attributes must be followed by a definition.",
      help="try following this line with a `def` or `extern` definition"},
  ["nu::parser::cant_alias_keyword"] = {pass="parse", msg="Can't create alias to parser keyword.", help="Only the following keywords can be aliased: {0}."},
  ["nu::parser::cant_alias_expression"] = {pass="parse", msg="Can't create alias to expression.", help="Only command calls can be aliased."},
  -- modules, overlays, files
  ["nu::parser::wrong_import_pattern"] = {pass="parse", msg="Wrong import pattern structure."},
  ["nu::parser::module_not_found"] = {pass="parse", msg="Module not found."},
  ["nu::parser::export_not_found"] = {pass="parse", msg="Export not found."},
  ["nu::parser::named_as_module"] = {pass="parse", msg="Can't export {0} named same as the module."},
  ["nu::parser::sourced_file_not_found"] = {pass="parse", msg="File not found", help="sourced files need to be available before your script is run"},
  ["nu::parser::cant_hide_default_overlay"] = {pass="parse", msg="Cannot hide default overlay."},
  -- types (check.lua)
  ["nu::parser::operator_unsupported_type"] = {pass="type", msg="The '{op}' operator does not work on values of type '{unsupported}'."},
  ["nu::parser::operator_incompatible_types"] = {pass="type", msg="Types '{lhs}' and '{rhs}' are not compatible for the '{op}' operator."},
  ["nu::parser::type_mismatch"] = {pass="type", msg="Type mismatch during operation."},
  ["nu::parser::input_type_mismatch"] = {pass="type", msg="Command does not support {0} input."},
  ["nu::parser::output_type_mismatch"] = {pass="type", msg="Command output doesn't match {0}."},
  -- compile (gen.lua)
  ["nu::compile::not_in_a_loop"] = {pass="compile"},
  ["nu::compile::invalid_literal"] = {pass="compile", msg="Invalid literal"},
  ["nu::compile::invalid_keyword_call"] = {pass="compile", msg="Encountered invalid `{keyword}` keyword call."},
  -- runtime (rt/)
  ["nu::shell::external_command"] = {pass="runtime", msg="External command failed"},
  ["nu::shell::type_mismatch"] = {pass="runtime", msg="Type mismatch."},
  ["nu::shell::operator_overflow"] = {pass="runtime", msg="Operator overflow."},
  ["nu::shell::operator_incompatible_types"] = {pass="runtime", msg="Types '{lhs}' and '{rhs}' are not compatible for the '{op}' operator."},
  ["nu::shell::division_by_zero"] = {pass="runtime", msg="Division by zero."},
  ["nu::shell::variable_not_found"] = {pass="runtime", msg="Variable not found"},
  ["nu::shell::cant_convert"] = {pass="runtime", msg="Can't convert to {to_type}."},
  ["nu::shell::range_to_countable"] = {pass="runtime", msg="Can't convert range to countable values"},
  ["nu::shell::column_not_found"] = {pass="runtime", msg="Cannot find column '{col_name}'"},
  ["nu::shell::column_defined_twice"] = {pass="runtime", msg="Record field or table column used twice: {col_name}"},
  ["nu::shell::cannot_spread_as_list"] = {pass="runtime", msg="Not a list"},
  ["nu::shell::cannot_spread_as_record"] = {pass="runtime", msg="Not a record"},
  ["nu::shell::access_beyond_end"] = {pass="runtime", msg="Row number too large (max: {max_idx})."},
  ["nu::shell::incorrect_value"] = {pass="runtime", msg="Incorrect value."},
  ["nu::shell::invalid_value"] = {pass="runtime", msg="Invalid value for {path}"},
  ["nu::shell::match_guard_not_bool"] = {pass="runtime", msg="Match guard not bool", help="Match guards should evaluate to a boolean"},
  ["nu::shell::only_supports_this_input_type"] = {pass="runtime", msg="Input type not supported."},
  ["nu::shell::error"] = {pass="runtime"},
  -- runtime codes the rt/ files raise beyond the suite's (RC)
  ["nu::shell::operator_unsupported_type"] = {pass="runtime", msg="The '{op}' operator does not work on values of type '{unsupported}'."},
  ["nu::shell::access_empty_content"] = {pass="runtime", msg="Cannot access empty content."},
  ["nu::shell::incompatible_path_access"] = {pass="runtime", msg="Data cannot be accessed with a cell path"},
  ["nu::shell::not_a_list"] = {pass="runtime", msg="Not a list value"},
  ["nu::shell::column_already_exists"] = {pass="runtime", msg="Column already exists"},
  ["nu::shell::unsupported_input"] = {pass="runtime", msg="Unsupported input"},
  ["nu::shell::missing_parameter"] = {pass="runtime", msg="Missing parameter: {0}."},
  ["nu::shell::cannot_pass_list_to_external"] = {pass="runtime", msg="Lists are not automatically spread when calling external commands"},
  ["nu::shell::recursion_limit_reached"] = {pass="runtime", msg="Recursion limit ({0}) reached"},
  ["nu::shell::non_zero_exit_code"] = {pass="runtime", msg="External command had a non-zero exit code"},
  ["nu::shell::needs_positive_value"] = {pass="runtime", msg="Negative value passed when positive one is required"},
  ["nu::shell::invalid_unit"] = {pass="runtime", msg="Invalid unit"},
  ["nu::shell::datetime_parse_error"] = {pass="runtime", msg="Unable to parse datetime: [{0}]."},
  ["nu::shell::env_variable_not_found"] = {pass="runtime", msg="Environment variable '{0}' not found"},
  ["nu::shell::io::file_not_found"] = {pass="runtime", msg="File not found"},
  ["nu::shell::io::directory_not_found"] = {pass="runtime", msg="Directory not found"},
  ["nu::shell::io::not_a_directory"] = {pass="runtime", msg="I/O error"},
  ["nu::compile::automatic_env_var_set_manually"] = {pass="compile", msg="'{0}' cannot be changed manually."},
}

-- the pass of a code: from the table, else by prefix
function E.pass(code)
  local c = E.CODES[code]
  if c then return c.pass end
  if code:find("^nu::compile::") then return "compile" end
  if code:find("^nu::parser::") then return "parse" end
  return "runtime"
end

-- source files, so a span can be shown: E.file(name, src) -> id. ids grow; a compiler is reused across the
-- scripts and lines of a session. Live ASTs retain their sources; otherwise only the newest KEEP stay
-- (an older runtime span prints without its excerpt).
local files, recent, nfiles, KEEP = setmetatable({}, {__mode="v"}), {}, 0, 64
function E.file(name, src)
  nfiles = nfiles + 1
  files[nfiles] = {name=name, src=src}
  recent[nfiles % KEEP] = files[nfiles]
  return nfiles
end
function E.source(id) local f = files[id] if f then return f.src, f.name end end
function E.retain(id) return files[id] end

function E.span(file, s, e) return {file=file, s=s, e=e or s} end

-- a default text with its holes filled from fill (keys "0", "1", "usage", ...); nil when a hole stays empty,
-- so a raw {0} never reaches the user
local function filled(t, fill)
  local miss = false
  local r = t:gsub("{(%w+)}", function(k)
    local v = fill and fill[k]
    if v == nil then miss = true return "" end
    return tostring(v)
  end)
  if miss then return nil end
  return r
end
-- msg nil: the code's default text, its holes filled from fill; help nil: the code's default help, false: none.
-- A default message with a hole left empty falls back to the code's name, a default help to none.
function E.err(code, msg, span, help, label, fill)
  local c = E.CODES[code]
  if help == nil and c and c.help then help = filled(c.help, fill) or false end
  if msg == nil and c and c.msg then msg = filled(c.msg, fill) end
  return {k="nu", code=code, m=msg or code, span=span, help=help or nil, label=label, pass=E.pass(code)}
end
function E.raise(...) error(E.err(...), 0) end
function E.is(e) return type(e) == "table" and e.k == "nu" end

-- of two errors (one may be nil), the one that starts first in the source: both passes report, the lowest span wins
function E.first(a, b)
  if not a then return b end
  if not b then return a end
  local sa, sb = a.span, b.span
  if not sa then return b end
  if not sb then return a end
  if sa.file ~= sb.file then return a end
  return sb.s < sa.s and b or a
end

-- line (1-based), column in characters (1-based), the line's text
local function locate(src, pos)
  local ln, ls = 1, 1
  local p = 1
  while true do
    local nl = src:find("\n", p, true)
    if not nl or nl >= pos then break end
    ln = ln + 1 ls = nl + 1 p = nl + 1
  end
  local le = src:find("\n", ls, true) or #src + 1
  local pre = src:sub(ls, pos - 1)
  local col = (utf8.len(pre) or #pre) + 1
  return ln, col, src:sub(ls, le - 1), pre
end

-- nu's help text, wrapped by words at 80 columns under "  help: "
local function helplines(help)
  local o, cur = {}, "  help:"
  for word in help:gmatch("%S+") do
    if #cur + 1 + #word > 80 and #cur > 8 then o[#o + 1] = cur cur = "       " end
    cur = cur.." "..word
  end
  o[#o + 1] = cur
  return table.concat(o, "\n")
end
-- the text nu prints for this error (NO_COLOR): the first line "Error: <code>" is what the conformance runner
-- judges; the source excerpt follows miette's layout for one label: the line before and after as context, the span
-- underlined with its middle marked, the label under the mark.
function E.render(e)
  local o = {"Error: "..e.code, "", "  x "..tostring(e.m)}
  local sp = e.span
  local src, name = nil, nil
  if sp then src, name = E.source(sp.file) end
  if src then
    local s = math.max(1, math.min(sp.s, #src + 1))
    local ln, col, text, pre = locate(src, s)
    -- context: the line before, and the line after when one follows (not the empty end after a final newline)
    local ls = s - #pre
    local before, after
    if ln > 1 then local pe = ls - 1 local ps = (src:sub(1, pe - 1):match(".*\n()") or 1) before = src:sub(ps, pe - 1) end
    local le = ls + #text
    if le < #src then after = src:sub(le + 1):match("^[^\n]*") end
    local w = #tostring(after and ln + 1 or ln)
    local gut = (" "):rep(w + 2)
    local function row(n, t) return " "..(" "):rep(w - #tostring(n))..n.." | "..t end
    o[#o + 1] = gut..",-["..name..":"..ln..":"..col.."]"
    if before then o[#o + 1] = row(ln - 1, before) end
    o[#o + 1] = row(ln, text)
    local lead = gut..": "..(" "):rep(utf8.len(pre) or #pre)
    local seg = src:sub(s, math.max(s, math.min(sp.e, s + #text - #pre)) - 1)
    local n = math.max(1, utf8.len(seg) or #seg)
    local mid = n // 2
    o[#o + 1] = lead..("^"):rep(mid).."|"..("^"):rep(n - mid - 1)
    if e.label then o[#o + 1] = lead..(" "):rep(mid).."`-- "..e.label end
    if after then o[#o + 1] = row(ln + 1, after) end
    o[#o + 1] = gut.."`----"
  end
  -- a runtime error without a span still shows its detail
  if not src and e.label then o[#o + 1] = "  "..e.label end
  if e.help then o[#o + 1] = helplines(e.help) end
  -- nu ends every diagnostic with an empty line
  return table.concat(o, "\n").."\n\n"
end

return E
