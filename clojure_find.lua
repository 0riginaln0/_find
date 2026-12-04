-- mod-version:3

--[[

This plugin can go-to `(def` initions.

The actual match should be always there, but expect some false positives around it.

--]]

local core = require "core"
local command = require "core.command"
local keymap = require "core.keymap"
local common = require "core.common"

local clojure = {
  extensions = { "clj", "cljc" },
}

-------------------
-- Configuration --
-------------------

local include_list = {
  "**.clj",
  "**.cljc",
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

local function regex_escape(s)
  -- must turn ? into \? and ! into \!
  return (s:gsub("([?!*])", "\\%1"))
end

local function regex_clojure_definition(word)
  local escaped = regex_escape(word)
  return "^(?:\\(def[^()]*?\\s" .. escaped .. "(?=$|[\\s(\\[])|\\s{1,2}" .. escaped .. "(?=$|\\s))"
  -- return "^\\(def(?:(?!\\(def)[\\s\\S])*?\\s" .. regex_escape(word) .. "(?=$|[\\s(\\[])"
  -- or "^\\s+" .. regex_escape(word) .. and cannot have right after anything but newline or a space
end


local function run_regex_query(regex_query, include, exclude)
  include = include or include_list
  exclude = exclude or exclude_list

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
    search_view.includes_text:set_text(table.concat(include, ", "))
    search_view.excludes_text:set_text(table.concat(exclude, ", "))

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

local function get_identifier_under_cursor(dv)
  ---@cast dv core.docview
  command.perform "doc:select-word"
  local res = {}
  res.word = dv.doc:get_selection_text(1)

  local line1, col1, line2, col2 = dv.doc:get_selection(true)
  res.char_after = dv.doc:get_char(line2, col2)

  return res
end

------------------------------------------
-- Input handling & identifier dispatch --
------------------------------------------

function clojure.find(dv)
  local id = get_identifier_under_cursor(dv)
  if not id then return end
  return run_regex_query(regex_clojure_definition(id.word))
end

----------------------------------------------
-- Input handling & identifier dispatch end --
----------------------------------------------

-----------
-- Tests --
-----------

local function self_test()
  -- mirrors worker_find_in_file in data/plugins/projectsearch.lua
  local function matches(pattern, text)
    local re = regex.compile(pattern)
    if not re then return false end
    local found = false
    for line in (text .. "\n"):gmatch("(.-)\n") do
      local s, e = nil, 1
      local success = pcall(function()
        repeat
          s, e = regex.cmatch(re, line, e)
          if s then found = true end
        until not s
      end)
      if not success then return false end
      if found then return true end
    end
    return found
  end

  local cases = {
    -- { name, word, text, expected }
    {
      name = "defn with metadata",
      word = "with-zone",
      text = [[
(defn ^{:doc "Returns this temporal entity with the specified `ZoneId`"} with-zone ([o z] (java-time.core/with-zone o z)))
]],
      expected = true,
    },
    {
      name = "defn",
      word = "println",
      text = [[
(defn println
  "Same as print followed by (newline)"
  {:added "1.0"
   :static true}
  [& more]
    (binding [*print-readably* nil]
      (apply prn more)))
]],
      expected = true,
    },
    {
      name = "def multiline",
      word = "instance?",
      text = [[
(def
 ^{:arglists '([^Class c x])
   :doc "Evaluates x and tests if it is an instance of the class
    c. Returns true or false"
   :added "1.0"}
 instance? (fn instance? [^Class c x] (. c (isInstance x))))
]],
      expected = true,
    },
  }

  local failures = 0
  for _, c in ipairs(cases) do
    local ok, result = pcall(matches, regex_clojure_definition(c.word), c.text)
    if not ok or result ~= c.expected then
      failures = failures + 1
      core.error("[clojure_find] FAIL %s: expected %s, got %s", c.name,
                                                                tostring(c.expected),
                                                                tostring(ok and result or result))
    end
  end
  if failures == 0 then
    core.log("[clojure_find] all %d self-tests passed", #cases)
  end
end

-- self_test()

---------------
-- Tests end --
---------------

return clojure
