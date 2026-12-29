-- What the Ephemeral panel and launcher do, against a Noctalia made of tables. noctalia-plugin.nix
-- puts the plugin's own files in front of this, as sources.lib, sources.panel and
-- sources.launcher, with its English in `english`, and what the commands print on a small machine in
-- `real`, from _small-machine.sh. Nothing here runs a command.

local failures = 0
local function test(name, body)
  local good, why = pcall(body)
  if good then
    print("ok: " .. name)
  else
    failures += 1
    print("FAIL: " .. name .. ": " .. tostring(why))
  end
end

local function same(got, want, what)
  if got ~= want then
    error((what or "got") .. ": " .. tostring(got) .. ", not " .. tostring(want), 2)
  end
end

local function put(text, values)
  return (string.gsub(text, "{([%w_]+)}", function(name)
    return values and values[name] ~= nil and tostring(values[name]) or nil
  end))
end

-- A host, and the script running in it. A command waits in host.calls until a test answers it.
local function start(which, files)
  local host = { calls = {}, terminal = {}, copied = {}, notes = {}, files = files or {}, boxes = {}, closed = 0, starts = true, terminals = true }
  local noctalia = {
    tr = function(key, values)
      return put(english[key] or error("no English for " .. tostring(key)), values)
    end,
    trp = function(key, count, values)
      values = values or {}
      values.count = count
      return put(english[key .. (count == 1 and ".one" or ".other")] or error("no English for " .. key), values)
    end,
    isDarkMode = function()
      return host.light ~= true
    end,
    readFile = function(path)
      return host.files[path]
    end,
    -- the tests hand over tables where a command would print JSON
    json = { decode = function(data)
      return type(data) == "table" and data or nil, "not JSON"
    end },
    runAsync = function(argv, done, timeout)
      if not host.starts then
        return false
      end
      table.insert(host.calls, { argv = argv, line = table.concat(argv, " "), done = done, timeout = timeout })
      return true
    end,
    runInTerminal = function(line)
      table.insert(host.terminal, line)
      return host.terminals
    end,
    expandPath = function(path)
      return (string.gsub(path, "^~", "/home/alice"))
    end,
    copyToClipboard = function(text)
      table.insert(host.copied, text)
    end,
    notify = function(title, text)
      table.insert(host.notes, title .. " " .. text)
    end,
    notifyError = function(title, text)
      table.insert(host.notes, "error: " .. title .. " " .. text)
    end,
    fuzzyScore = function(words, text)
      return string.find(text, words, 1, true) and 1 or nil
    end,
  }
  local ui = setmetatable({}, { __index = function(_, kind)
    return function(props, children)
      return { kind = kind, props = props, children = children or {} }
    end
  end })
  local panel = {
    render = function(tree)
      host.tree = tree
      -- value is only what a box starts with; after that it has what was typed
      local boxes = {}
      local function look(node, at)
        at = at .. "/" .. node.kind .. tostring(node.props.key)
        if node.kind == "input" then
          boxes[at] = host.boxes[at] or { text = node.props.value }
          node.box = boxes[at]
        end
        for _, child in ipairs(node.children) do
          look(child, at)
        end
      end
      look(tree, "")
      host.boxes = boxes
    end,
    close = function()
      host.closed += 1
      host.onClose()
    end,
  }
  local launcher = {
    setResults = function(_, results)
      host.results = results
    end,
    setQuery = function() end,
  }
  local lib = sources.lib(noctalia)
  host.lib = lib
  local function require(name)
    assert(name == "./lib.luau", name)
    return lib
  end
  local entry = sources[which](noctalia, ui, panel, launcher, require)
  for name, fn in pairs(entry) do
    host[name] = fn
  end

  -- answers the newest call that starts with these words, or the one given
  function host.call(words)
    for i = #host.calls, 1, -1 do
      if string.sub(host.calls[i].line, 1, #words) == words then
        return host.calls[i]
      end
    end
    error("nothing ran " .. words, 2)
  end
  function host.count(words)
    local n = 0
    for _, call in ipairs(host.calls) do
      n += string.sub(call.line, 1, #words) == words and 1 or 0
    end
    return n
  end
  function host.answer(call, data, code, stderr)
    call = type(call) == "string" and host.call(call) or call
    call.done({ exitCode = code or 0, stdout = data, stderr = stderr or "", timedOut = false, stdoutTruncated = false })
  end

  local function walk(node, visit)
    visit(node)
    for _, child in ipairs(node.children) do
      walk(child, visit)
    end
  end
  function host.texts()
    local texts = {}
    walk(host.tree, function(node)
      if node.props.text then
        table.insert(texts, node.props.text)
      end
    end)
    return texts
  end
  function host.colors(glyph)
    local colors = {}
    walk(host.tree, function(node)
      if node.kind == "glyph" and node.props.name == glyph then
        table.insert(colors, node.props.color)
      end
    end)
    return table.concat(colors, " ")
  end
  function host.shows(text)
    for _, shown in ipairs(host.texts()) do
      if string.find(shown, text, 1, true) then
        return true
      end
    end
    return false
  end
  function host.must(text)
    if not host.shows(text) then
      error("doesn't show \"" .. text .. "\" but: " .. table.concat(host.texts(), " | "), 2)
    end
  end
  function host.mustNot(text)
    if host.shows(text) then
      error("shows \"" .. text .. "\"", 2)
    end
  end
  -- the button or row that says exactly this, the nth of them, or nil
  function host.find(text, nth)
    local found = {}
    walk(host.tree, function(node)
      if node.props.onClick then
        local says = node.props.text == text
        if node.kind == "row" then
          walk(node, function(inside)
            says = says or inside.props.text == text
          end)
        end
        if says then
          table.insert(found, node)
        end
      end
    end)
    return found[nth or 1]
  end
  function host.click(text, nth)
    local node = host.find(text, nth)
    if not node then
      error("nothing to click says " .. text .. " in: " .. table.concat(host.texts(), " | "), 2)
    end
    if node.props.enabled ~= false then
      node.props.onClick()
    end
  end
  function host.type(key, text)
    walk(host.tree, function(node)
      if node.kind == "input" and node.props.key == key then
        node.box.text = text
        node.props.onChange(text)
      end
    end)
  end
  function host.box(key)
    local text
    walk(host.tree, function(node)
      if node.kind == "input" and node.props.key == key then
        text = node.box.text
      end
    end)
    return text
  end
  return host
end

local function app(id, props)
  local made = { id = id, label = string.upper(id), category = "Test", description = "about " .. id, picked = false }
  for key, value in pairs(props or {}) do
    made[key] = value
  end
  return made
end

local function appList(apps, more)
  local data = { version = 1, desktop = "niri", running_desktop = "niri", needs_sudo = false, apps = apps }
  for key, value in pairs(more or {}) do
    data[key] = value
  end
  return data
end

local function facts(path, props)
  local made = {
    path = path,
    exists = "yes",
    type = "file",
    owner = "root",
    group = "root",
    mode = "644",
    classification = "ephemeral",
    mechanism = "the /root subvolume",
    declared_in = {},
    kept_inside = {},
    unknown_inside = false,
    backup_coverage = "excluded",
    backup_reason = "it isn't in an area the backups read",
  }
  made.keep = { list = props and props.type == "directory" and "directories" or "files", entry = '"' .. path .. '"' }
  for key, value in pairs(props or {}) do
    made[key] = value
  end
  return { version = 1, backup = { configured = true, last_result = "success", last_success = "2020-01-02T03:04:05+0000" }, paths = { made } }
end

local function lost(paths, props)
  local made = { version = 1, since = "2020-01-02T03:04:05+00:00", complete = true, paths = paths, rebuilt = {} }
  for key, value in pairs(props or {}) do
    made[key] = value
  end
  made.total = made.total or #paths
  made.rebuilt_total = made.rebuilt_total or #made.rebuilt
  return made
end

local keptFile = {
  version = 1,
  entries = {
    { kind = "directory", path = "/home", declaredIn = { "modules/persist.nix" } },
    { kind = "directory", path = "/var/lib/bluetooth", declaredIn = { "modules/hardware.nix", "this machine's flake: modules/mine.nix" } },
    { kind = "file", path = "/etc/machine-id", declaredIn = { "modules/persist.nix" } },
  },
}

local function opened(tab, files)
  local host = start("panel", files or {
    ["/etc/ephemeral/kept.json"] = keptFile,
    ["/etc/ephemeral/release"] = "v7.2.0\n",
    ["/etc/ephemeral/desktop"] = "niri\n",
  })
  host.onOpen(tab or "")
  return host
end

local doctor, list, walkRoot, export = "ephemeral-doctor --json", "ephemeral apps list", "ephemeral-doctor lost", "ephemeral persistence export "

---- opening, and answers that come late or not at all

test("opening shows something before any command answers, and doesn't walk /", function()
  local host = opened()
  host.must("v7.2.0 · niri")
  host.must("2 places and your home")
  host.must("not looked yet")
  same(#host.calls, 3, "commands")
  same(host.count(walkRoot), 0, "walks of /")
  host.click("Wiped")
  same(host.count(walkRoot), 1, "walks of /")
  host.click("System")
  host.click("Wiped")
  same(host.count(walkRoot), 1, "walks of / after coming back to the tab")
end)

test("every command gets more than Noctalia's 5 seconds", function()
  local host = opened("lost")
  for _, call in ipairs(host.calls) do
    assert((call.timeout or 0) > 35000, call.line)
  end
end)

test("an older answer that comes after a newer one is dropped", function()
  local host = opened("lost")
  local first = host.call(walkRoot)
  host.answer(first, lost({ "/etc/first" }))
  host.click("Refresh")
  local second = host.call(walkRoot)
  -- closed and opened again while that one runs
  host.onClose()
  host.onOpen("lost")
  host.answer(walkRoot, lost({ "/etc/new" }))
  host.answer(second, lost({ "/etc/old" }))
  host.must("/etc/new")
  host.mustNot("/etc/old")
end)

test("pressing Refresh twice looks once, and the old list stays meanwhile", function()
  local host = opened("lost")
  host.answer(walkRoot, lost({ "/etc/a" }))
  host.click("Refresh")
  host.click("Looking…")
  same(host.count(walkRoot), 2, "walks of /")
  host.must("/etc/a")
end)

test("an answer after closing draws nothing and opens no terminal", function()
  local host = opened("apps")
  host.answer(list, appList({ app("one", { state = "available" }) }))
  host.click("All")
  host.click("Add")
  local call = host.call("ephemeral apps add")
  host.onClose()
  host.tree = nil
  host.answer(call, "", 1, "sudo: a password is required")
  host.answer(doctor, { version = 1, checks = {} })
  same(host.tree, nil, "drawn")
  same(#host.terminal, 0, "terminals")
  -- the change was still seen to end
  host.onOpen("apps")
  host.answer(list, appList({ app("one", { state = "available" }) }))
  host.mustNot("Saving…")
end)

test("a command that doesn't start, fails, times out or prints something else is said, with a retry", function()
  local host = opened("lost")
  host.answer(walkRoot, nil, 1, "\27[31merror:\27[0m it\tbroke\n")
  host.must("Couldn't read it: it broke")
  host.click("Try again")
  host.call(walkRoot).done({ exitCode = -1, stdout = "", stderr = "", timedOut = true })
  host.must("over a minute")
  for _, bad in ipairs({
    "not JSON",
    {},
    { version = 2, paths = {}, rebuilt = {} },
    { version = 1, rebuilt = {} },
    { version = 1, paths = { "/a" }, rebuilt = {} },
    { version = 1, paths = { "/a", 5 }, rebuilt = {}, total = 2, rebuilt_total = 0 },
    { version = 1, paths = { [1] = "/a", [3] = "/c" }, rebuilt = {}, total = 3, rebuilt_total = 0 },
  }) do
    host.click("Try again")
    host.answer(walkRoot, bad)
    host.must("expected form")
  end
  host.starts = false
  host.click("Try again")
  host.must("didn't start")
  host.starts = true
  host.click("Try again")
  host.answer(walkRoot, lost({ "/etc/a" }))
  host.must("/etc/a")
end)

test("a kept.json that's missing or broken isn't zero kept places", function()
  for _, bad in ipairs({ false, { entries = { { path = 5 } } }, {} }) do
    local host = opened("system", { ["/etc/ephemeral/kept.json"] = bad or nil })
    host.must("couldn't be read")
    host.mustNot("0 places")
    host.click("Kept")
    host.must("kept.json is missing")
  end
end)

test("a config that doesn't keep /home isn't said to", function()
  local host = opened("system", { ["/etc/ephemeral/kept.json"] = { entries = { { kind = "file", path = "/etc/machine-id" } } } })
  host.must("1 place")
  host.mustNot("your home")
end)

---- health

local function health(checks, complete)
  local host = opened()
  host.answer(doctor, { version = 1, complete = complete, healthy = true, checks = checks }, 1)
  return host
end

test("health: only ok passes, and an unknown status is shown", function()
  local host = health({ { status = "ok", message = "fine" }, { status = "skipped", message = "something" } }, true)
  host.must("1 unclear")
  host.must("something (status: skipped)")
  host.mustNot("checks pass")
end)

test("health: no all-clear for part of the checks, or for none", function()
  local host = health({ { status = "ok", message = "a" }, { status = "ok", message = "b" } }, false)
  host.must("2 checks pass · limited checks")
  host = health({}, true)
  host.must("Nothing was checked")
end)

test("health: a warning is amber, in the shade that reads on a dark theme or a light one", function()
  local host = health({ { status = "warning", message = "Secure Boot is off" } }, true)
  same(host.colors("alert-triangle"), "#f0c27a #f0c27a", "the headline's colour and the warning's")
  host.light = true
  host.click("Kept")
  host.click("System")
  same(host.colors("alert-triangle"), "#8a5d0f #8a5d0f", "on a light theme")
end)

test("health: the first snapshot's wait isn't a warning, and details open on a click", function()
  local host = health({
    { status = "warning", waiting = true, message = "no snapshot yet" },
    { status = "warning", message = "Secure Boot is off", hint = "turn it on", details = { "a detail" } },
    { status = "failure", message = "x failed", hint = "journalctl" },
  }, true)
  host.must("1 problem · 1 warning")
  host.must("Only needs time: no snapshot yet")
  host.must("turn it on")
  host.mustNot("a detail")
  host.click("Secure Boot is off")
  host.must("turn it on")
  host.must("a detail")
end)

test("backups: what was read before isn't shown as current while it's read again", function()
  local host = opened()
  host.answer(export .. "/etc/ephemeral", facts("/etc/ephemeral"))
  host.must("Last scheduled backup finished 2020-01-02 03:04")
  host.onClose()
  host.onOpen("")
  host.mustNot("Last scheduled backup")
end)

test("backups: a failed one still says when the last good one was, and an empty journal isn't proof of none", function()
  local host = opened()
  local data = facts("/etc/ephemeral")
  data.backup.last_result = "exit-code"
  host.answer(export .. "/etc/ephemeral", data)
  host.must("ended in exit-code")
  host.must("Last scheduled backup finished 2020-01-02 03:04")
  host = opened()
  data = facts("/etc/ephemeral")
  data.backup.last_success = nil
  host.answer(export .. "/etc/ephemeral", data)
  host.must("journal")
  host.mustNot("has finished yet")
end)

---- apps

test("a Flatpak installed by hand isn't shown as missing", function()
  local host = opened("apps")
  host.answer(list, appList({ app("one", { state = "available", flatpak = true, flatpak_installed = true }) }))
  host.click("All")
  host.must("installed, but not from your picks")
  host.mustNot("not installed")
end)

test("the System line, the Apps tab and the rows agree on every state", function()
  local host = opened()
  host.answer(list, appList({
    app("one", { picked = true, state = "installed" }),
    app("two", { picked = true, state = "add" }),
    app("three", { picked = false, state = "remove" }),
    app("four", { picked = true, state = "download" }),
    app("five", { picked = false, state = "available" }),
  }))
  host.must("2, 3 waiting for a rebuild")
  host.click("Apps")
  host.must("Pending (3)")
  host.must("Add: TWO")
  host.must("Remove: THREE")
  host.must("Download again: FOUR")
  host.click("Pending (3)")
  host.must("didn't download")
  host.mustNot("ONE")
end)

test("what can't be told is neither installed nor waiting", function()
  local host = opened()
  -- no list of what's installed, and a word from some later version
  host.answer(list, appList({ app("one", { picked = false }), app("two", { picked = true, state = "unknown" }), app("three", { picked = true, state = "queued" }) }))
  host.must("2 picked, can't tell what's installed")
  host.mustNot("waiting for a rebuild")
  host.click("Apps")
  host.must("Pending (0)")
  host.must("can't tell if it's installed")
  host.mustNot("Apply")
end)

test("adds to two apps at once: each row waits for its own, and the list is read when both are in", function()
  local host = opened("apps")
  host.answer(list, appList({ app("one", { state = "available" }), app("two", { state = "available" }) }))
  host.click("All")
  host.click("Add", 1)
  local one = host.call("ephemeral apps add one")
  host.click("Add", 1)
  local two = host.call("ephemeral apps add two")
  local reads = host.count(list)
  host.answer(two, "")
  host.must("Saving…")
  same(host.count(list), reads, "reads while one is still running")
  host.answer(one, "")
  same(host.count(list), reads + 1, "reads")
  host.answer(list, appList({ app("one", { picked = true, state = "add" }), app("two", { picked = true, state = "add" }) }))
  host.must("Add: ONE, TWO")
  host.click("Undo", 1)
  host.call("ephemeral apps remove one")
end)

-- what a click on Apply would open, and what's drawn: "on", "off" or "none"
local function applies(host)
  local node = host.find("Apply")
  return node and (node.props.enabled == false and "off" or "on") or "none"
end

local two = { app("one", { state = "available" }), app("two", { picked = true, state = "add" }) }
local both = { app("one", { picked = true, state = "add" }), app("two", { picked = true, state = "add" }) }

test("Apply waits for the change, and for the list that has it", function()
  local host = opened("apps")
  host.answer(list, appList(two))
  host.click("All")
  local old = host.find("Apply")
  same(applies(host), "on")
  host.must("Saved as picks")
  host.click("Add")
  same(applies(host), "off", "while it's saved")
  host.must("once this list has what's saved")
  host.mustNot("Saved as picks")
  host.click("Apply")
  old.props.onClick()
  same(#host.terminal, 0, "terminals while it's saved")
  host.answer("ephemeral apps add one", "")
  same(applies(host), "off", "before the new list")
  host.click("Apply")
  old.props.onClick()
  same(#host.terminal, 0, "terminals before the new list")
  host.answer(list, appList(both))
  host.must("Add: ONE, TWO")
  -- the button of the old review doesn't apply the new one
  old.props.onClick()
  same(#host.terminal, 0, "terminals from the old button")
  same(applies(host), "on", "with the new list")
  host.click("Apply")
  same(#host.terminal, 0, "terminals before the list is read again")
  host.answer(list, appList(both))
  same(#host.terminal, 1, "terminals")
  assert(string.find(host.terminal[1], "'ephemeral' 'apps' 'apply';", 1, true), host.terminal[1])
end)

test("Apply: two changes at once run side by side, and it waits for both", function()
  local host = opened("apps")
  host.answer(list, appList({ app("one", { state = "available" }), app("two", { state = "available" }), app("three", { picked = true, state = "add" }) }))
  host.click("All")
  host.click("Add", 1)
  host.click("Add", 1)
  local one, second = host.call("ephemeral apps add one"), host.call("ephemeral apps add two")
  host.answer(second, "")
  same(applies(host), "off", "with one still running")
  host.answer(one, "")
  same(applies(host), "off", "before the list")
  -- another change while the list is read: that list may not have it
  local early = host.call(list)
  host.click("Undo")
  host.answer(early, appList(both))
  same(applies(host), "off", "with a list from before the last change")
  host.answer("ephemeral apps remove three", "")
  same(applies(host), "off")
  host.answer(list, appList(both))
  same(applies(host), "on")
end)

test("Apply: a list that can't be read after a change offers none, until one can", function()
  local host = opened("apps")
  host.answer(list, appList(two))
  local old = host.find("Apply")
  host.click("All")
  host.click("Add")
  local add = host.find("Undo")
  host.answer("ephemeral apps add one", "")
  host.answer(list, nil, 1, "broken")
  host.must("broken")
  same(applies(host), "none")
  old.props.onClick()
  add.props.onClick()
  same(#host.terminal, 0, "terminals")
  same(host.count("ephemeral apps remove"), 0, "changes from a list that's gone")
  host.click("Try again")
  host.answer(list, appList(both))
  same(applies(host), "on")
  -- a change that failed says nothing about what's saved, so it's read again too
  host.click("Undo", 1)
  host.answer("ephemeral apps remove one", "", 1, "no")
  same(applies(host), "off")
  host.answer(list, appList(both))
  host.must("ONE wasn't changed: no")
  same(applies(host), "on")
end)

test("Apply: closing and opening the panel doesn't bring it back early", function()
  local host = opened("apps")
  host.answer(list, appList(two))
  local old = host.find("Apply")
  host.click("All")
  host.click("Add")
  local add = host.call("ephemeral apps add one")
  host.onClose()
  host.onOpen("apps")
  same(applies(host), "none")
  -- read while the change runs, so it can be from before it
  host.answer(list, appList(two))
  same(applies(host), "off")
  local reads = host.count(list)
  host.answer(add, "")
  same(host.count(list), reads + 1, "reads once it's saved")
  same(applies(host), "off")
  old.props.onClick()
  same(#host.terminal, 0, "terminals")
  host.answer(list, appList(both))
  same(applies(host), "on")
  -- one that ends while the panel's closed is in the list read at the next opening
  host.click("Undo", 1)
  host.onClose()
  host.answer("ephemeral apps remove one", "")
  host.onOpen("apps")
  host.answer(list, appList(two))
  same(applies(host), "on")
end)

test("Refresh reads what was changed elsewhere, and Apply waits for it", function()
  local host = opened("apps")
  host.answer(list, appList(two))
  host.click("Refresh")
  same(host.count(list), 2, "reads")
  same(applies(host), "off")
  host.click("Reading…")
  same(host.count(list), 2, "reads after a second click")
  host.answer(list, appList(both))
  host.must("Add: ONE, TWO")
  same(applies(host), "on")
end)

local apply = "'ephemeral' 'apps' 'apply';"

test("Apply: what was changed elsewhere since is reviewed first, and an unchanged list opens one terminal", function()
  local one, other = app("one", { picked = true, state = "add" }), app("two", { state = "available" })
  local changed = {
    -- as many changes, but another app
    ["another app"] = appList({ app("one", { state = "available" }), app("two", { picked = true, state = "add" }) }),
    ["another change to the same app"] = appList({ app("one", { state = "remove" }), other }),
    ["one more, from a terminal"] = appList({ one, app("two", { picked = true, state = "add" }) }),
    ["the desktop"] = appList({ one, other }, { desktop = "umbriel" }),
  }
  for what, now in pairs(changed) do
    local host = opened("apps")
    host.answer(list, appList({ one, other }))
    host.click("Pending (1)")
    local reads = host.count(list)
    local old = host.find("Apply")
    host.click("Apply")
    same(host.count(list), reads + 1, "reads for " .. what)
    same(applies(host), "off", "while it's read again")
    host.click("Apply")
    old.props.onClick()
    same(host.count(list), reads + 1, "reads after more clicks")
    host.answer(list, now)
    same(#host.terminal, 0, "terminals with " .. what)
    host.must("This changed since you looked")
    same(host.find("Pending (" .. (what == "one more, from a terminal" and 2 or 1) .. ")").props.variant, "outline", "Pending")
    old.props.onClick()
    same(#host.terminal, 0, "terminals from the button of the old review")
    -- read, and pressed again
    host.click("Apply")
    host.mustNot("This changed since you looked")
    -- in another order it's the same
    local turned = table.clone(now)
    turned.apps = { now.apps[2], now.apps[1] }
    host.answer(list, turned)
    same(#host.terminal, 1, "terminals with " .. what)
    assert(string.find(host.terminal[1], apply, 1, true), host.terminal[1])
    same(host.closed, 1, "closed")
  end
end)

test("Apply: nothing opens after an error, an answer that's late, or once there's nothing left", function()
  local now = appList({ app("one", { picked = true, state = "add" }) })
  local host = opened("apps")
  host.answer(list, now)
  host.click("Apply")
  host.answer(list, nil, 1, "broken")
  host.must("broken")
  host.click("Try again")
  host.answer(list, now)
  same(#host.terminal, 0, "terminals after an error and a retry")
  host.click("Apply")
  host.answer(list, appList({ app("one", { picked = true, state = "installed" }) }))
  same(applies(host), "none")
  host.must("Nothing is waiting for a rebuild any more")
  same(#host.terminal, 0, "terminals with nothing to apply")
  host.starts = false
  host.click("Refresh")
  host.starts = true
  same(#host.terminal, 0, "terminals")

  -- closed, and opened again
  host = opened("apps")
  host.answer(list, now)
  host.click("Apply")
  local late = host.call(list)
  host.onClose()
  host.answer(late, now)
  same(#host.terminal, 0, "terminals once it's closed")
  host.onOpen("apps")
  host.answer(list, now)
  same(#host.terminal, 0, "terminals at the next opening")

  -- another tab
  host.click("Apply")
  host.click("System")
  host.answer(list, now)
  same(#host.terminal, 0, "terminals from another tab")
  host.click("Apps")
  same(applies(host), "on")
end)

test("Apply: a change that's started while the list is read again stops it", function()
  local one = app("one", { picked = true, state = "add" })
  local host = opened("apps")
  host.answer(list, appList({ one, app("two", { state = "available" }) }))
  host.click("All")
  host.click("Apply")
  local read = host.call(list)
  host.click("Add")
  host.answer(read, appList({ one, app("two", { state = "available" }) }))
  same(#host.terminal, 0, "terminals")
  host.answer("ephemeral apps add two", "")
  host.answer(list, appList({ one, app("two", { state = "available" }) }))
  same(#host.terminal, 0, "terminals once it's saved")
  same(applies(host), "on")
end)

test("a long list of changes is cut in the review, says so, and is whole under Pending", function()
  local host = opened("apps")
  local many = {}
  for i = 1, 400 do
    many[i] = app(string.format("app%03d", i), { picked = true, state = "add" })
  end
  host.answer(list, appList(many))
  host.must("Add: APP001, APP002, APP003, APP004, APP005, APP006 and 394 more. Pending lists them all.")
  host.click("Pending (400)")
  for _, one in ipairs(many) do
    host.must(one.label)
  end
  host.mustNot("more row")
end)

test("a change that fails says why, runs nothing again by itself, and offers a terminal", function()
  local host = opened("apps")
  host.answer(list, appList({ app("one", { state = "available", warn = "careful" }) }))
  host.click("All")
  host.click("Add")
  same(host.count("ephemeral apps add"), 0, "adds before the warning is read")
  host.must("careful")
  host.click("Add anyway")
  host.answer("ephemeral apps add --yes one", "", 1, "another command is changing it (sudo)")
  host.must("ONE wasn't changed: another command is changing it (sudo)")
  same(#host.terminal, 0, "terminals")
  same(host.count("ephemeral apps add"), 1, "adds")
  host.click("Try in a terminal")
  -- without --yes: the command shows the warning and asks
  assert(string.find(host.terminal[1], "'ephemeral' 'apps' 'add' 'one';", 1, true), host.terminal[1])
end)

test("picks that belong to root change in a terminal, and say so first", function()
  local host = opened("apps")
  host.answer(list, appList({ app("one", { state = "available" }) }, { needs_sudo = true }))
  host.must("belongs to root")
  host.click("All")
  host.click("Add")
  same(host.count("ephemeral apps add"), 0, "adds in the background")
  same(#host.terminal, 1, "terminals")
end)

test("a search covers every app, says so, and stays through a refresh; so does a changing desktop", function()
  local host = opened("apps")
  local data = appList({ app("one", { state = "available" }) }, { desktop = "plasma" })
  host.answer(list, data)
  host.mustNot("ONE")
  host.type("search", "one")
  host.must("Searching every app")
  host.must("ONE")
  host.must("Change the desktop from niri to plasma")
  host.click("Add")
  host.answer("ephemeral apps add", "")
  host.answer(list, data)
  host.must("ONE")
end)

---- what's kept, and long lists

test("kept: home once, the rest grouped, folded and searched by path or module", function()
  local host = opened("kept")
  host.must("Your home folder is kept as a whole")
  host.mustNot("/home")
  host.must("Settings, in /etc  ·  1")
  host.click("/var/lib/bluetooth")
  host.must("modules/hardware.nix, this machine's flake: modules/mine.nix")
  host.click("Settings, in /etc  ·  1")
  host.mustNot("/etc/machine-id")
  host.type("kept-search", "mine.nix")
  host.must("/var/lib/bluetooth")
  host.mustNot("Settings")
end)

test("wiped: a single folder folds, and a partial scan says so", function()
  local host = opened("lost")
  host.answer(walkRoot, lost({ "/etc/a", "/etc/passwd" }, { complete = false, rebuilt = { "/etc/passwd" } }))
  host.must("1 to look at, from a partial scan")
  host.must("1 more is a cache")
  host.must("/etc/a")
  host.click("/etc  ·  1")
  host.mustNot("/etc/a")
  host.click("Show")
  host.click("/etc  ·  2")
  host.must("/etc/passwd")
  host.click("System")
  host.must("1 found, partial scan")
end)

test("wiped: the previous boot's files, only when they're there, without a promise", function()
  local host = opened("lost")
  host.answer(walkRoot, lost({}))
  host.mustNot("View previous boot")
  host.answer(doctor, { version = 1, complete = false, previous_root_until = "2020-01-02T03:04:05+00:00", checks = {} })
  host.must("or about 2020-01-02 03:04, whichever comes first")
  host.click("View previous boot")
  assert(string.find(host.terminal[1], "'sudo' 'ephemeral' 'doctor' 'previous';", 1, true))
end)

test("a list of exactly 250 rows is whole; one more says what's missing", function()
  local lib = start("panel").lib
  local function rows(groups, open)
    local list, hidden = lib.window(groups, function()
      return open
    end, 250)
    -- no heading that's open with nothing under it
    for i, row in ipairs(list) do
      if not row.item and row.open and #row.group.items > 0 then
        assert(list[i + 1] and list[i + 1].item, "an empty group")
      end
    end
    return #list, hidden
  end
  local function group(n)
    local items = {}
    for i = 1, n do
      items[i] = i
    end
    return { name = "g", items = items }
  end
  local shown, hidden = rows({ group(249) }, true)
  same(shown, 250)
  same(hidden, 0)
  shown, hidden = rows({ group(250) }, true)
  same(shown, 250)
  same(hidden, 1)
  shown, hidden = rows({ group(248), group(3) }, true)
  same(shown, 249)
  same(hidden, 4)
  -- wide: many folders, all closed
  local wide = {}
  for i = 1, 400 do
    wide[i] = group(1)
  end
  shown, hidden = rows(wide, false)
  same(shown, 250)
  same(hidden, 150)

  local host = opened("lost")
  local paths = {}
  for i = 1, 250 do
    paths[i] = string.format("/etc/%03d", i)
  end
  host.answer(walkRoot, lost(paths))
  host.mustNot("/etc/001")
  host.click("/etc  ·  250")
  host.must("1 more row isn't shown")
  host.mustNot("/etc/250")
  host.type("lost-search", "250")
  host.must("/etc/250")
  host.mustNot("more row")
end)

test("wiped: a name is shown on one line and asked about whole, and what isn't listed is said", function()
  local host = opened("lost")
  host.answer(walkRoot, lost({ "/etc/foo", "/etc/foo\nbar" }, { total = 4, unlisted = 2, complete = false, incomplete = "error" }))
  host.must("4 to look at, from a partial scan")
  host.must("2 files have a name that isn't text")
  host.must("Something couldn't be read")
  host.mustNot("weren't searched")
  host.mustNot("files found are listed")
  host.must("/etc/foo␊bar")
  host.type("lost-search", "bar")
  host.click("Keep…")
  same(host.calls[#host.calls].argv[4], "/etc/foo\nbar")
  local before = #host.calls
  host.click("Check")
  host.must("line break")
  same(#host.calls, before, "reads")
end)

test("wiped: more files than the panel reads are counted, and it says they aren't all listed", function()
  local host = opened("lost")
  assert(string.find(host.call(walkRoot).line, "--limit 2000", 1, true))
  host.answer(walkRoot, lost({ "/etc/a", "/etc/b" }, { total = 9000, rebuilt_total = 1000 }))
  host.must("8000 to look at")
  host.must("Only 2 of the 9000 files found are listed")
  host.must("1000 more are caches")
  host.mustNot("Show")
end)

---- keep.nix entries

test("keep: the entry is the command's, for the path or its folder, and is copied as shown", function()
  local host = opened("lost")
  host.answer(walkRoot, lost({ "/var/lib/db/data" }))
  host.click("Keep…")
  host.answer(export .. "/var/lib/db/data", facts("/var/lib/db/data", { keep = { list = "files", entry = '{\n  file = "x";\n}', folder = "/var/lib/db" } }))
  host.must("Add this to files in")
  host.click("Copy")
  same(host.copied[1], '{\n  file = "x";\n}')
  host.click("Its whole folder")
  host.answer(export .. "/var/lib/db", facts("/var/lib/db", { type = "directory", keep = { list = "directories", entry = '"d"' } }))
  host.must("Add this to directories in")
  host.must("keeps everything in /var/lib/db")
  host.click("Copy")
  same(host.copied[2], '"d"')
end)

test("keep: owner and mode are read again each time, and an answer for another path changes nothing", function()
  local host = opened("lost")
  host.answer(walkRoot, lost({ "/etc/a", "/etc/b" }))
  host.click("Keep…", 1)
  local first = host.call(export .. "/etc/a")
  host.click("Close", 1)
  host.click("Keep…", 1)
  local second = host.call(export .. "/etc/a")
  assert(first ~= second, "read once")
  host.answer(second, facts("/etc/a", { keep = { list = "files", entry = "new" } }))
  host.answer(first, facts("/etc/a", { keep = { list = "files", entry = "old" } }))
  host.must("new")
  host.mustNot("old")
  host.click("Keep…", 1)
  host.answer(export .. "/etc/b", nil, 1, "busy")
  host.must("busy")
  host.click("Try again")
  host.answer(export .. "/etc/b", facts("/etc/b"))
  host.must('"/etc/b"')
end)

test("keep: the command's reasons are said, and anything short of an entry for a wiped path is none", function()
  local lib = start("panel").lib
  local function refusal(props)
    return lib.keepRefusal(facts("/etc/a", props).paths[1])
  end
  same(refusal({}), nil)
  for _, why in ipairs({ "gone", "unreadable", "link", "special", "already", "unknown", "name", "private", "broad", "mixed", "owner" }) do
    same(refusal({ keep = { refusal = why } }), "keep." .. why)
    assert(english["keep." .. why], why)
  end
  local entry = { list = "files", entry = "x" }
  local older = facts("/etc/a").paths[1]
  older.keep = nil
  same(lib.keepRefusal(older), "keep.unclear")
  same(refusal({ keep = {} }), "keep.unclear")
  same(refusal({ keep = { refusal = "sideways" } }), "keep.unclear")
  same(refusal({ keep = { refusal = "name", list = "files", entry = "x" } }), "keep.name")
  same(refusal({ keep = { list = "files" } }), "keep.unclear")
  same(refusal({ keep = { list = "sideways", entry = "x" } }), "keep.unclear")
  for _, class in ipairs({ "persistent", "mixed", "unverified", "unknown", "sideways" }) do
    same(refusal({ classification = class, keep = entry }), "keep.unclear", class)
  end
  same(refusal({ exists = "unknown", keep = entry }), "keep.unclear")
end)

test("keep: a folder is offered once the command says it can be", function()
  local host = opened("lost")
  host.answer(walkRoot, lost({ "/etc/a", "/var/lib/b" }))
  host.click("Keep…", 1)
  host.mustNot("Its whole folder")
  host.answer(export .. "/etc/a", facts("/etc/a"))
  host.mustNot("Its whole folder")
end)

---- check a path

test("check: a path is read once, on Check and not on typing, and ~ is home", function()
  local host = opened("kept")
  host.type("path", "~/Doc")
  host.type("path", "  ~/Documents/a b's ")
  local before = #host.calls
  same(host.count(export .. "/home"), 0, "reads while typing")
  host.click("Check")
  same(#host.calls, before + 1, "reads")
  -- the space at the end is part of the name
  same(host.calls[#host.calls].argv[4], "/home/alice/Documents/a b's ")
end)

test("check: an answer never stands next to another path, and typing asks nothing", function()
  for class, says in pairs({ ephemeral = "The next boot removes it.", persistent = "part of the disk that's kept" }) do
    local host = opened("kept")
    host.type("path", "/etc/a")
    host.click("Check")
    host.answer(export .. "/etc/a", facts("/etc/a", { classification = class }))
    host.must(says)
    -- as Noctalia may tell of the text it was given
    host.type("path", "/etc/a")
    host.must(says)
    local before = #host.calls
    host.type("path", "/home/new")
    host.mustNot(says)
    host.mustNot("Survives a reboot")
    host.must("Type its path above")
    host.type("path", "/etc/a")
    host.mustNot(says)
    same(#host.calls, before, "reads while typing")

    -- and one that comes after the typing
    host.click("Check")
    local late = host.call(export .. "/etc/a")
    host.type("path", "/etc/ab")
    host.answer(late, facts("/etc/a", { classification = class }))
    host.mustNot(says)
    host.type("path", "/etc/a")
    host.mustNot(says)
    host.click("Check")
    host.must("Checking the path")
    host.answer(export .. "/etc/a", facts("/etc/b", { classification = class }))
    host.must("/etc/a leads here")
  end
  local host = opened("kept")
  host.click("Check")
  host.must("Type a path")
  host.type("path", "/")
  host.mustNot("Type a path")
end)

test("check: the box has the path the answer is for, whichever Check was pressed", function()
  local host = opened("kept")
  host.type("path", "/home/foo")
  host.click("Check")
  host.click("/etc/machine-id")
  host.click("Check", 2)
  same(host.call(export).line, export .. "/etc/machine-id")
  same(host.box("path"), "/etc/machine-id", "the box")
  host.type("path", "/etc/machine-idx")
  same(host.box("path"), "/etc/machine-idx", "the box after typing")
  host.click("Check")
  same(host.call(export).line, export .. "/etc/machine-idx")
  same(host.box("path"), "/etc/machine-idx", "the box after Check")

  host.click("Wiped")
  host.answer(walkRoot, lost({ "/etc/foo\nbar", "/etc/a\u{202E}b\u{85}c\u{61C}d\u{2028}e" }))
  host.must("/etc/a\u{FFFD}b\u{FFFD}c\u{FFFD}d\u{FFFD}e")
  host.type("lost-search", "foo")
  host.click("Keep…")
  host.click("Check")
  same(host.box("path"), "", "the box, for a name it can't hold")
end)

test("check: a path that can't be one is refused, and says why", function()
  local host = opened("kept")
  local before = #host.calls
  for text, why in pairs({ [""] = "Type a path", ["  "] = "Type a path", ["Documents"] = "Start the path", ["-x"] = "Start the path", ["~bob/x"] = "Start the path", ["/a\nb"] = "line break" }) do
    host.type("path", text)
    host.click("Check")
    host.must(why)
  end
  same(#host.calls, before, "reads")
end)

test("check: both answers, for every class the command has and one it doesn't", function()
  local host = opened("kept")
  local function ask(path, props, backup)
    host.type("path", path)
    host.click("Check")
    local data = facts(path, props)
    for key, value in pairs(backup or {}) do
      data.backup[key] = value
    end
    host.answer(export .. path, data)
  end
  ask("/home/alice/doc", { classification = "persistent", backup_coverage = "included", backup_reason = "it's in /home", inside_declared = "/home", declared_in = { "modules/persist.nix" } }, { last_check = "2020-02-03T04:05:06+0000" })
  host.must("Part of /home, kept by modules/persist.nix")
  host.must("last verified 2020-02-03 04:05")
  host.must("not proof that a backup has the file")
  same(select(2, string.gsub(table.concat(host.texts(), "|") .. "|", "|Yes|", "")), 2, "answers of Yes")
  ask("/home/alice/.cache", { classification = "persistent", backup_reason = "`! home/*/.cache` leaves it out" })
  host.must("leaves it out")
  ask("/var/lib/x", { classification = "unverified", declared_in = { "modules/x.nix" } })
  host.must("No, though it should")
  -- what's lost against expectation doesn't look milder than what's lost anyway
  same(host.colors("alert-triangle"), "error", "the colour of a path that should be kept and isn't")
  host.must("sudo ephemeral persistence audit")
  ask("/etc", { classification = "mixed", type = "directory", kept_inside = { "/etc/machine-id" }, backup_coverage = "partial" })
  host.must("Kept inside it: /etc/machine-id")
  host.must("Partly")
  ask("/etc/l", { type = "link", link = "/run/x" })
  host.must("This is a link to /run/x")
  ask("/var/lib/locked/x", { exists = "unknown", backup_coverage = "unknown" })
  host.must("only root can read")
  ask("/nope", { exists = "no", backup_coverage = "not-configured" }, { configured = false })
  host.must("Nothing is there now")
  host.must("No scheduled backup is set up")
  host.mustNot("not proof")
  ask("/mnt/x", { classification = "sideways", backup_coverage = "sideways" })
  host.must("Can't tell")
end)

test("a field of the wrong kind is an error with a retry, and one that's missing isn't", function()
  local host = opened("kept")
  host.type("path", "/etc/a")
  host.click("Check")
  local bad = {
    { declared_in = 123 }, { declared_in = { "a", 5 } }, { declared_in = { [1] = "a", [3] = "c" } }, { kept_inside = "x" },
    { kept_inside = { {} } }, { unknown_inside = "no" }, { link = {} }, { mechanism = 5 }, { inside_declared = true },
    { owner = 0 }, { group = {} }, { mode = 644 }, { type = 1 }, { backup_coverage = {} }, { backup_reason = 5 },
    { path = "etc/a" }, { path = "" }, { exists = true }, { classification = 5 },
    { keep = "x" }, { keep = { entry = 5 } }, { keep = { refusal = true } }, { keep = { folder = {} } },
  }
  for i, props in ipairs(bad) do
    host.answer(export .. "/etc/a", facts("/etc/a", props))
    local good, why = pcall(host.must, "expected form")
    assert(good, i .. ": " .. tostring(why))
    host.click("Try again")
  end
  for _, props in ipairs({ { configured = "yes" }, { last_result = {} }, { last_success = 5 }, { last_check = false } }) do
    local data = facts("/etc/a")
    for key, value in pairs(props) do
      data.backup[key] = value
    end
    host.answer(export .. "/etc/a", data)
    host.must("expected form")
    host.click("Try again")
  end
  -- nulls, and what an older version didn't have
  host.answer(export .. "/etc/a", { version = 1, backup = { configured = false }, paths = { { path = "/etc/a", exists = "yes", classification = "ephemeral" } } })
  host.must("The next boot removes it.")
  host.must("Can't tell")
  same(#host.terminal, 0, "terminals")
end)

test("the other commands' fields are checked the same way", function()
  local valid = start("panel").lib.valid
  assert(valid.apps(appList({ app("one"), app("two", { state = "later", warn = "x", flatpak = true }) })))
  assert(valid.apps({ apps = {} }))
  for _, props in ipairs({ { state = 5 }, { warn = true }, { flatpak = "yes" }, { flatpak_installed = 1 }, { picked = "yes" } }) do
    assert(not valid.apps(appList({ app("one", props) })), next(props))
  end
  assert(not valid.apps(appList({}, { needs_sudo = "no" })))
  assert(not valid.apps(appList({}, { desktop = {} })))
  assert(not valid.lost(lost({}, { since = {} })))
  assert(not valid.lost(lost({}, { complete = "yes" })))
  assert(not valid.health({ checks = { { status = "ok", message = "a", hint = {} } } }))
  assert(not valid.health({ checks = {}, previous_root_until = 5 }))
  assert(valid.health({ checks = { { status = "ok", message = "a" } } }))
end)

test("check: a path that leads somewhere else shows where, and a slash at the end isn't that", function()
  local host = opened("kept")
  host.type("path", "~/scratch/a")
  host.click("Check")
  host.answer(export .. "/home/alice/scratch/a", facts("/tmp/a"))
  host.must("/home/alice/scratch/a leads here")
  host.type("path", "~/Documents/")
  host.click("Check")
  host.answer(export .. "/home/alice/Documents/", facts("/home/alice/Documents"))
  host.mustNot("leads here")
end)

test("check: from a wiped file, and forgotten when the panel closes", function()
  local host = opened("lost")
  host.answer(walkRoot, lost({ "/etc/a" }))
  host.click("Keep…")
  host.click("Check")
  host.must("Checking the path")
  host.answer(export .. "/etc/a", facts("/etc/a"))
  host.must("The next boot removes it.")
  host.onClose()
  host.onOpen("kept")
  host.mustNot("/etc/a")
end)

---- what the commands really print

test("real answers: a .. after a link is judged where it leads, both ways", function()
  local host = opened("kept")
  local function ask(typed, path)
    host.type("path", typed)
    host.click("Check")
    host.answer(export .. path, real[path])
  end
  local function yes()
    return select(2, string.gsub("|" .. table.concat(host.texts(), "||") .. "|", "|Yes|", ""))
  end
  -- from the kept home folder into /tmp
  ask("~/jump/../note", "/home/alice/jump/../note")
  host.must("/tmp/note")
  host.must("/home/alice/jump/../note leads here")
  host.must("The next boot removes it.")
  same(yes(), 0, "answers of Yes")
  -- and from /tmp into it
  ask("/tmp/back/../note", "/tmp/back/../note")
  host.must("/home/alice/note")
  host.must("Part of /home, kept by modules/persist.nix")
  same(yes(), 2, "answers of Yes")
  -- a link is judged itself
  ask("~/jump", "/home/alice/jump")
  host.must("This is a link to /tmp/lab")
  for path, why in pairs({ ["/home/alice/loop/note"] = "leads back to itself", ["/home/alice/none/../note"] = "leads nowhere" }) do
    ask(path, path)
    host.must(why)
    host.must("Can't tell")
    same(yes(), 0, "answers of Yes for " .. path)
    host.mustNot("The next boot removes it.")
  end
end)

test("real answers: a line break in a name", function()
  local host = opened("lost")
  host.answer(walkRoot, real.lost)
  host.must("/etc/foo␊bar")
  host.must("1 file has a name that isn't text")
  host.mustNot("/home/alice/note")
  same(real["/etc/foo\nbar"].paths[1].path, "/etc/foo\nbar")
  same(host.lib.keepRefusal(real["/etc/foo\nbar"].paths[1]), "keep.name")
end)

test("real answers: keep.nix entries only for what's there and wiped", function()
  local host = opened("lost")
  host.answer(walkRoot, real.lost)
  host.type("lost-search", "/var/lib/app/data")
  host.click("Keep…")
  host.answer(export .. "/var/lib/app/data", real["/var/lib/app/data"])
  host.must("Add this to files in")
  host.must('file = "/var/lib/app/data";')
  host.click("Its whole folder")
  host.answer(export .. "/var/lib/app", real["/var/lib/app"])
  host.must("Add this to directories in")
  local refusals = {
    ["/tmp/back/../note"] = "keep.already",
    ["/home/alice/jump"] = "keep.link",
    ["/home/alice/loop/note"] = "keep.unreadable",
    ["/home/alice/none/../note"] = "keep.unreadable",
  }
  for path, why in pairs(refusals) do
    same(host.lib.keepRefusal(real[path].paths[1]), why, path)
  end
end)

test("real answers: the app list", function()
  local host = opened("apps")
  host.answer(list, real.apps)
  host.must("Add: TWO")
  host.must("Remove: ONE")
  host.must("Pending (2)")
  host.click("All")
  host.must("unfree · has a warning")
end)

---- the terminal

test("restore: the path is one literal word, and a bad one opens nothing", function()
  local host = opened()
  host.type("restore", "notes.txt")
  host.click("Bring back…")
  host.must("Start the path with")
  same(#host.terminal, 0, "terminals")
  host.type("restore", "~/it's; $(touch x)")
  host.click("Bring back…")
  assert(string.find(host.terminal[1], [['ephemeral' 'snapshot' 'restore' '/home/alice/it'\''s; $(touch x)';]], 1, true), host.terminal[1])
  same(host.closed, 1, "closed")
end)

test("a terminal that doesn't open is said", function()
  local host = opened()
  host.terminals = false
  host.click("Update")
  host.must("No terminal could be opened")
  same(host.closed, 0, "closed")
end)

---- the launcher

test("launcher: a list that can't be read isn't an empty one, and can be read again", function()
  local host = start("launcher")
  host.starts = false
  host.onQuery("abc")
  same(host.results[1].title, "The app list couldn't be read")
  host.starts = true
  host.onActivate("")
  host.answer(list, { version = 1 })
  same(host.results[1].title, "The app list couldn't be read")
  host.onQuery("")
  host.answer(list, appList({ app("abc", { state = "available" }) }))
  host.onQuery("abc")
  same(host.results[1].title, "ABC")
end)

test("launcher: says a Flatpak that didn't download isn't installed", function()
  local host = start("launcher")
  host.onQuery("abc")
  host.answer(list, appList({ app("abc", { picked = true, installed = true, flatpak_installed = false, state = "download" }) }))
  assert(string.find(host.results[1].subtitle, "Didn't download", 1, true), host.results[1].subtitle)
end)

test("launcher: a warning is the command's to ask about; nothing here says --yes", function()
  local host = start("launcher")
  host.onQuery("abc")
  host.answer(list, appList({ app("abc", { state = "available", warn = "careful" }) }))
  host.onActivate("abc")
  same(host.count("ephemeral apps add"), 0, "adds in the background")
  assert(string.find(host.terminal[1], "'ephemeral' 'apps' 'add' 'abc';", 1, true), host.terminal[1])
  assert(not string.find(host.terminal[1], "yes", 1, true), host.terminal[1])
end)

test("launcher: a change that fails is said once, without the command's words, and isn't run again", function()
  local host = start("launcher")
  host.onQuery("abc")
  host.answer(list, appList({ app("abc", { state = "available" }) }))
  host.onActivate("abc")
  host.answer("ephemeral apps add abc", "", 1, "can't write /home/alice/secret: sudo")
  same(#host.terminal, 0, "terminals")
  same(#host.notes, 1, "notes")
  assert(not string.find(host.notes[1], "secret", 1, true), host.notes[1])
  host.starts = false
  host.onQuery("")
  host.starts = true
  host.onQuery("")
  host.answer(list, appList({ app("abc", { state = "available" }) }))
  host.starts = false
  host.onActivate("abc")
  same(#host.notes, 2, "notes when it doesn't start")
end)

test("launcher: a list read before a change isn't used after it", function()
  local host = start("launcher")
  host.onQuery("abc")
  host.answer(list, appList({ app("abc", { state = "available" }) }))
  host.onQuery("")
  local old = host.call(list)
  host.onActivate("abc")
  host.answer(old, appList({ app("abc", { state = "available" }) }))
  host.onQuery("abc")
  same(host.results[1].title, "Reading the app list…")
end)

-- Lines for noctalia-plugin.nix to run in a real sh: each prints its word back. The words at the end
-- are a translator's, so they can have anything in them too.
english["terminal.close"] = "That's all; $(echo no)"
local lib = start("panel").lib
for _, word in ipairs({ "plain", "two words", "it's", "$(echo no) `echo no` $HOME", "a;b|c&d>e", "\"quoted\" \\ back", "-n", "*", "ünï" }) do
  print("sh: " .. word .. "\t" .. lib.terminalLine({ "printf", "%s\\n", word }))
end

if failures > 0 then
  error(failures .. " failed")
end
