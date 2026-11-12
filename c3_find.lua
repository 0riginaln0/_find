-- mod-version:3

--[[

This plugin can go-to:

1. Callables (fn macro)
2. Methods
  The user will be prompted for a struct name
3. Modules
  Searches for the all files where module is defined. Goes to, when there is only one.
5. Submodules
  Searches for every module which is a submodule of the selected one.
6. Types
  struct|union|interface|enum|bitstruct|alias|typedef|constset
7. Excuses
8. Constants

--]]

local core = require "core"
local command = require "core.command"
local keymap = require "core.keymap"
local common = require "core.common"

-- TODO: `add std directory into project` command
-- TODO: regression tests for REGEX queries

local c3 = {
  extensions = {"c3", "c3i"},
}

-------------------
-- Configuration --
-------------------

local include_list = {
  "**.c3",
  "**.c3i",
}
local exclude_list = {
  --"build/*",
}

-----------------------
-- Configuration end --
-----------------------


-----------------------------
-- Regex builders & runner --
-----------------------------

local function regex_callable(word, kwds)
  local preprefix
  if not kwds then
    preprefix = "(fn|macro)"
  else
    preprefix = "("..table.concat(kwds, "|")..")"
  end
  return "\\b"..preprefix.."\\s+(?:[\\w[\\]*:.<>?]+\\s+)?"..word.."(?=\\()"
end

local function regex_method(struct_name, method_name, kwds)
  if #struct_name > 0 then
    return regex_callable(struct_name.."."..method_name, kwds)
  end
  return "\\b(fn|macro)\\s+[\\w[\\]*:.<>?]+\\s+[\\w[\\]*:.<>?]+\\."..method_name.."\\("
end

local function regex_types(word, kwds)
  local preprefix
  if not kwds then
    preprefix = "(struct|union|interface|enum|bitstruct|alias|typedef|constset|constdef)"
  else
    preprefix = "("..table.concat(kwds, "|")..")"
  end
  return "^\\s*"..preprefix.."\\s+\\b"..word.."\\b"
end

local function regex_module(word)
  return "module .*?\\b"..word.."\\b(?!::).*;"
end

local function regex_submodule(word)
  return "module .*?\\b"..word.."\\b.*;"
end

local function regex_faultdef(word)
  return "(?<!::)\\b"..word.."\\b(?=\\s*(?:@\\w+\\s*)?[,;])"
end

local function regex_word_space(word)
  return word.." "
end


local function run_regex_query(regex_query)
  -- open global search
  command.perform "project-search:find"

  -- get a reference to the current view
  ---@type core.view | widget
  local current_view = core.active_view
  core.add_thread(function()
    -- wait until project search becomes active active
    while not current_view.parent do
      coroutine.yield()
      current_view = core.active_view
    end
    ---@type plugins.projectsearch.resultsview
    local search_view = current_view.parent -- this holds the ref to searchview
    search_view.regex_toggle:set_toggle(true)
    search_view.sensitive_toggle:set_toggle(true)
    search_view.find_text:set_text(regex_query)

    search_view.filters_toggle:set_toggle(true)
    search_view.includes_text:set_text(table.concat(include_list, ", "))
    search_view.excludes_text:set_text(table.concat(exclude_list, ", "))

    search_view:refresh()
    -- wait until there are search results.
    while search_view.searching do coroutine.yield() end

    -- select first result
    search_view:swap_active_child()
    search_view.results_list:select_next()
    search_view.results_list:select_next()

    if search_view.results_list.total_results == 1 then
      search_view:open_selected_result()
      command.perform "project-search:find"
    end
  end)
end

---------------------------------
-- Regex builders & runner end --
---------------------------------


------------------------------------------
-- Input handling & identifier dispatch --
------------------------------------------

--[[
    ```
     kwords   | naming               | surroundings
    ----------|----------------------|----------------------------------------
     fn macro | snake_case*          |
     types    | PascalCase           |
     modules  | snake_case           | `module` at the beginning of the line
     faultdef | SCREAMING_SNAKE_CASE | `~` after the word
     const    | SCREAMING_SNAKE_CASE |
     method   | snake_case           | `.` before the word

    *fn can also be camelCased
    ```
]]
local function identify_identifier(id)
  -- Basic validity checks
  if #id > 127 then
    core.log("C3 id can't be more than 127")
    return nil
  end
  if not id:match("^[A-Za-z0-9_]+$") then
    core.log("Identifier contains invalid characters")
    return nil
  end
  if id:match("^%d") then
    core.log("Identifier can't start with the digit")
    return nil
  end

  -- Find the first non-underscore character
  local first = id:match("^_*([A-Za-z0-9])")
  -- Only underscores (or empty) -> invalid
  if not first then
    if first == "" then
      core.log("Identifier can't be empty")
    else
      core.log("Identifier can't be only of underscores lol")
    end
    return nil
  end

  -- First non-underscore cannot be a digit
  if first:match("%d") then
    core.log("First non-underscore character can't be a digit")
    return nil
  end

  -- Classify based on first character and presence of lowercase letters
  if first:match("%l") then
    -- Starts with lowercase -> variable / parameter / function / macro
    -- I'm aware that at this point we also store camelCased ids as snake_case
    -- but it's ok since extern fns can be camselCased and so we will
    -- find it because of dispatching into callable regex
    return "snake_case"
  elseif first:match("%u") then
   -- Starts with uppercase -> either type or constant
    if id:match("[a-z]") then
      -- Contains at least one lowercase -> type
      return "PascalCase"
    else
      -- No lowercase -> global constant / enum member / fault
      return "SCREAMING_SNAKE_CASE"
    end
  else
    core.log("Unknown identifier")
    return nil
  end
end

local function escape(s)
  return (s:gsub('[%-%.%+%[%]%(%)%$%^%%%?%*]','%%%1'))
end

local function gather_info_about_identifier_under_cursor(dv)
  ---@cast dv core.docview
  command.perform "doc:select-word"
  local res = {}
  res.word = dv.doc:get_selection_text(1)
  local naming = identify_identifier(res.word)
  if not naming then
    core.log("Failed to get identifier under cursor")
    return nil
  end
  local line1, col1, line2, col2 = dv.doc:get_selection(true)
  res.naming = naming

  local line_text = dv.doc.lines[line1]

  res.module_at_line_start = line_text:match("^%s*module ")
  res.import_at_line_start = line_text:match("^%s*import ")
  res.char_after = dv.doc:get_char(line2, col2)
  res.char_after_after = dv.doc:get_char(line2, col2+1)
  res.char_before = dv.doc:get_char(line1, col1 - 1)
  
  return res
end

local function handle_method_search(id)
  local structs_in_current_doc = {}
  local doc = core.active_view.doc
  local symbol_pattern = doc:get_symbol_pattern()
  local seen = {}
  for i = 1, #doc.lines do
    for sym in doc.lines[i]:gmatch(symbol_pattern) do
      local naming = identify_identifier(sym)
      if naming == "PascalCase" and not seen[sym] then
        table.insert(structs_in_current_doc, sym)
        seen[sym] = true
      end
    end
  end

  core.command_view:enter("Struct Name", {
    submit = function(struct_name)
      if struct_name then
        run_regex_query(regex_method(struct_name, id.word))
      end
    end,
    suggest = function(text)
      local matched = common.fuzzy_match(structs_in_current_doc, text)
      local res = {}
      for i, name in ipairs(matched) do
        res[i] = { text = name }
      end
      return res
    end,
  })
end

function c3.find(dv)
  local id = gather_info_about_identifier_under_cursor(dv)
  if not id then return end

  -- Type
  if id.naming == "PascalCase" then
    return run_regex_query(regex_types(id.word))
  end

  -- A constant of some kind
  if id.naming == "SCREAMING_SNAKE_CASE" then
    -- An excuse
    if id.char_after == "~" then
      return run_regex_query(regex_faultdef(id.word))
    end
    -- Some different constant-like
    return run_regex_query(regex_word_space(id.word))
  end

  if id.naming == "snake_case" then

    -- Method
    if id.char_before == "." and id.char_after == "(" then
      return handle_method_search(id)
    end
    
    -- Submodule
    if (id.module_at_line_start or id.import_at_line_start) and
       (id.char_after == ":" and id.char_after_after == ":") then
      return run_regex_query(regex_submodule(id.word))
    end
    
    -- Module
    if id.module_at_line_start or id.import_at_line_start or
       (id.char_after == ":" and id.char_after_after == ":") then
      return run_regex_query(regex_module(id.word))
    end

    -- @macro call
    if id.char_before == "@" and id.char_after == "(" then
      return run_regex_query(regex_callable("@"..id.word))
    end

    -- function or macro call
    if id.char_after == "(" then
      return run_regex_query(regex_callable(id.word))
    end
  end

  core.log("idk how to query for "..id.word)
end

----------------------------------------------
-- Input handling & identifier dispatch end --
----------------------------------------------

return c3
