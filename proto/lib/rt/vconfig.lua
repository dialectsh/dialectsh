-- SPDX-License-Identifier: MIT
-- rt/vconfig.lua: $env.config of the nu frontend. MIT
-- The value is nu 0.117's default (nu -n -c '$env.config | to nuon') with the script's changes.
-- An assignment is checked as nu checks it for the parts this frontend knows: an unknown option is nu's
-- unknown_config_option; a change of a setting that changes how nu prints or runs a script (table, filesize,
-- footer_mode, float_precision, datetime_format, ...) is refused as unsupported, since dialectsh prints with the
-- defaults; the settings of an interactive nu (banner, history, keybindings, menus, ...) and plugins are kept and
-- have no effect. plugins.dialectsh.external_table ("table" or "jsonl") is dialectsh's own (spec/05, D2).
local N = R.need("value")
local K = {}
K.DEFAULT = [==[{
  filesize: {unit: metric, show_unit: true, precision: 1},
  table: {
    mode: rounded,
    index_mode: always,
    show_empty: true,
    padding: {left: 1, right: 1},
    trim: {methodology: wrapping, wrapping_try_keep_words: true},
    header_on_separator: false,
    abbreviated_row_count: null,
    footer_inheritance: false,
    missing_value_symbol: ❎,
    batch_duration: 1000000000ns,
    stream_page_size: 1000
  },
  ls: {use_ls_colors: true, clickable_links: true},
  clip: {resident_mode: true, default_raw: false},
  color_config: {
    shape_globpattern: cyan_bold,
    shape_bool: light_cyan,
    shape_glob_interpolation: cyan_bold,
    shape_external_resolved: light_yellow_bold,
    int: default,
    shape_nothing: light_cyan,
    semver-range: cyan_bold,
    shape_variable: purple,
    status_line_error: red,
    shape_custom: green,
    leading_trailing_space_bg: {attr: n},
    binary_ascii_other: purple_bold,
    header: green_bold,
    cell-path: default,
    shape_externalarg: green_bold,
    binary_non_ascii: yellow_bold,
    shape_internalcall: cyan_bold,
    shape_string_interpolation: cyan_bold,
    shape_literal: blue,
    row_index: green_bold,
    shape_datetime: cyan_bold,
    float: default,
    shape_record: cyan_bold,
    filesize: cyan,
    binary_printable: cyan_bold,
    semver: cyan_bold,
    shape_closure: green_bold,
    string: default,
    nothing: default,
    shape_table: blue_bold,
    shape_raw_string: light_purple,
    shape_garbage: {fg: default, bg: red, attr: b},
    shape_list: cyan_bold,
    shape_string: green,
    shape_redirection: purple_bold,
    duration: default,
    range: default,
    shape_operator: yellow,
    shape_binary: purple_bold,
    glob: cyan_bold,
    selection_cursor: {attr: n},
    datetime: purple,
    shape_range: yellow_bold,
    shape_vardecl: purple,
    shape_signature: green_bold,
    shape_float: purple_bold,
    binary: default,
    shape_filepath: cyan,
    shape_int: purple_bold,
    empty: blue,
    record: default,
    block: default,
    shape_match_pattern: green,
    bool: light_cyan,
    binary_null_char: "grey42",
    list: default,
    closure: green_bold,
    search_result: {bg: red, fg: default},
    shape_matching_brackets: default_underline,
    shape_directory: cyan,
    shape_block: blue_bold,
    hints: dark_gray,
    shape_external: cyan,
    separator: default,
    binary_whitespace: green_bold,
    shape_keyword: cyan_bold,
    selection: {attr: r},
    shape_pipe: purple_bold,
    shape_flag: blue_bold
  },
  footer_mode: 25,
  float_precision: 2,
  recursion_limit: 50,
  use_ansi_coloring: auto,
  completions: {
    sort: smart,
    case_sensitive: false,
    quick: true,
    partial: true,
    persistent_menus: false,
    algorithm: prefix,
    external: {enable: true, max_results: 100, completer: null},
    use_ls_colors: true,
    cache_size: 100
  },
  edit_mode: emacs,
  show_hints: true,
  hinter: {closure: null},
  status_line: {enable: true, errors: true, signature: true, type: true, preview: true},
  history: {
    max_size: 100000,
    sync_on_enter: true,
    file_format: plaintext,
    isolation: false,
    path: "",
    ignore_space_prefixed: true
  },
  keybindings: [
    [name, modifier, keycode, event, mode];
    [
      completion_menu,
      none,
      tab,
      {until: [{send: menu, name: completion_menu}, {send: menunext}, {edit: complete}]},
      [emacs, vi_normal, vi_insert, vi_visual, helix_normal, helix_select, helix_insert]
    ],
    [
      ide_completion_menu,
      control,
      space,
      {until: [{send: menu, name: ide_completion_menu}, {send: menunext}, {edit: complete}]},
      [emacs, vi_normal, vi_insert, vi_visual, helix_normal, helix_select, helix_insert]
    ],
    [
      completion_previous,
      shift,
      backtab,
      {send: menuprevious},
      [emacs, vi_normal, vi_insert, vi_visual, helix_normal, helix_select, helix_insert]
    ],
    [
      history_menu,
      control,
      char_r,
      {send: menu, name: history_menu},
      [emacs, vi_normal, vi_insert, vi_visual, helix_normal, helix_select, helix_insert]
    ],
    [
      next_page_menu,
      control,
      char_x,
      {send: menupagenext},
      [emacs, vi_normal, vi_insert, vi_visual, helix_normal, helix_select, helix_insert]
    ],
    [
      undo_or_previous_page_menu,
      control,
      char_z,
      {until: [{send: menupageprevious}, {edit: undo}]},
      [emacs, vi_normal, vi_insert, vi_visual, helix_normal, helix_select, helix_insert]
    ],
    [
      help_menu,
      none,
      "f1",
      {send: menu, name: help_menu},
      [emacs, vi_normal, vi_insert, vi_visual, helix_normal, helix_select, helix_insert]
    ],
    [
      search_history,
      control,
      char_q,
      {send: searchhistory},
      [emacs, vi_normal, vi_insert, vi_visual, helix_normal, helix_select, helix_insert]
    ]
  ],
  abbreviations: {},
  menus: [
    [name, marker, only_buffer_difference, input_mode, output_mode, style, type, source];
    [
      completion_menu,
      "| ",
      false,
      null,
      null,
      {text: green, selected_text: green_reverse, description_text: yellow},
      {layout: columnar, columns: 4, col_width: 20, col_padding: 2, tab_traversal: horizontal},
      null
    ],
    [
      ide_completion_menu,
      "| ",
      false,
      null,
      null,
      {
        text: green,
        selected_text: {attr: r},
        description_text: yellow,
        match_text: {attr: u},
        selected_match_text: {attr: ur}
      },
      {
        layout: ide,
        min_completion_width: 0,
        max_completion_width: 50,
        max_completion_height: 10,
        padding: 0,
        border: true,
        cursor_offset: 0,
        description_mode: prefer_right,
        min_description_width: 15,
        max_description_width: 50,
        max_description_height: 10,
        description_offset: 1,
        correct_cursor_pos: false
      },
      null
    ],
    [
      history_menu,
      "? ",
      true,
      null,
      null,
      {text: green, selected_text: green_reverse, description_text: yellow},
      {layout: list, page_size: 10},
      null
    ],
    [
      help_menu,
      "? ",
      true,
      null,
      null,
      {text: green, selected_text: green_reverse, description_text: yellow},
      {layout: description, columns: 4, col_width: 20, col_padding: 2, selection_rows: 4, description_rows: 15},
      null
    ]
  ],
  hooks: {
    pre_prompt: [],
    pre_execution: [],
    env_change: {},
    display_output: "if (term size).columns >= 100 { table -e } else { table }",
    command_not_found: null
  },
  rm: {always_trash: false},
  shell_integration: {
    "osc2": true,
    "osc7": true,
    "osc8": true,
    "osc9_9": false,
    "osc133": true,
    "osc633": true,
    reset_application_mode: true
  },
  buffer_editor: null,
  show_banner: true,
  bracketed_paste: true,
  render_right_prompt_on_last_line: false,
  explore: {
    selected_cell: {bg: light_blue},
    highlight: {fg: black, bg: yellow},
    status: {success: {fg: black, bg: green}, error: {fg: white, bg: red}},
    try: {reactive: false}
  },
  tui: {
    surface: {bg: default},
    button: {fg: white, bg: blue},
    border: {fg: dark_gray},
    border_type: single,
    muted: {fg: dark_gray},
    backdrop: {bg: default},
    header: {fg: green, attr: b},
    border_focused: {fg: cyan},
    progress: {fg: green},
    selected: {attr: r},
    title_bar: {fg: white, bg: blue, attr: b},
    status_bar: {fg: white, bg: dark_gray},
    tab_active: {fg: cyan, attr: bu},
    highlight: {fg: yellow, attr: b},
    tab_inactive: {fg: dark_gray}
  },
  cursor_shape: {
    emacs: inherit,
    vi_insert: inherit,
    vi_normal: inherit,
    vi_visual: inherit,
    helix_normal: inherit,
    helix_select: inherit,
    helix_insert: inherit
  },
  datetime_format: {normal: null, table: null},
  error_style: fancy,
  error_lines: 1,
  display_errors: {exit_code: false, termination_signal: true},
  use_kitty_protocol: false,
  highlight_resolved_externals: false,
  auto_cd_implicit: false,
  duration_max_unit: wk,
  max_last_result_size: 0b,
  plugins: {},
  plugin_gc: {default: {enabled: true, stop_after: 10000000000ns}, plugins: {}}
}]==]
-- sections whose content is free (any keys)
local FREE = {plugins = true, abbreviations = true, color_config = true, keybindings = true, menus = true, hooks = true, explore = true, tui = true}
-- top-level settings that do not change what a script prints or does here
local INERT = {show_banner = true, edit_mode = true, show_hints = true, hinter = true, status_line = true, history = true,
  completions = true, keybindings = true, menus = true, abbreviations = true, cursor_shape = true, buffer_editor = true,
  shell_integration = true, bracketed_paste = true, render_right_prompt_on_last_line = true, explore = true, tui = true,
  use_kitty_protocol = true, highlight_resolved_externals = true, auto_cd_implicit = true, max_last_result_size = true,
  plugins = true, plugin_gc = true, clip = true, ls = true, color_config = true, use_ansi_coloring = true, hooks = true}
local DEF
function K.default(S)
  if not DEF then DEF = N.C["from nuon"].fn(S, K.DEFAULT) end
  return DEF
end
-- nu reports a bad config as invalid_config first, then the error itself (here its label)
local function cfgfail(label) N.fail("nu::shell::invalid_config", "Encountered 1 error(s) when updating config", label) end
local function isrec(v) return type(v) == "table" and v.t == "rec" end
-- unknown keys of v against the default d, below path
local function known(v, d, path)
  for _, k in ipairs(v.k) do
    local dv = d.v[k]
    if dv == nil then
      cfgfail("Unknown config option: "..path.."."..k)
    end
    if isrec(dv) and isrec(v.v[k]) and not FREE[k] then known(v.v[k], dv, path.."."..k) end
  end
end
-- the config after `$env.config = v`: a record; the keys it lacks keep their defaults
function K.set(S, v)
  if not isrec(v) then cfgfail("Type mismatch at $env.config") end
  local d = K.default(S)
  known(v, d, "$env.config")
  local r = N.copyrec(d)
  for _, k in ipairs(v.k) do
    local nv = v.v[k]
    if not INERT[k] and not N.eq(nv, d.v[k]) then
      N.throw("unsupported: $env.config."..k.." changed (this nu prints and runs with the default settings)")
    end
    N.rset(r, k, nv)
  end
  return r
end
-- how a table, list or record goes to an external: "table" (nu's bordered text) or "jsonl"
function K.external(S)
  local x = S.vars.config
  if not x or not isrec(x.nv) then return "table" end
  local p = x.nv.v.plugins
  local d = isrec(p) and p.v.dialectsh
  local m = isrec(d) and d.v.external_table
  if m == nil or m == N.NULL then return "table" end
  if m ~= "table" and m ~= "jsonl" then N.throw("$env.config.plugins.dialectsh.external_table is \"table\" or \"jsonl\", not "..N.to_nuon(m)) end
  return m
end
return K
