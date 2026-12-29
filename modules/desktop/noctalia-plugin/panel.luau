--!nonstrict
-- The Ephemeral panel. What's kept comes from /etc/ephemeral/kept.json, the rest from the
-- ephemeral commands, which own every rule about the machine. Picking an app only edits apps.json
-- through `ephemeral apps`; anything that rebuilds, restores or needs root opens in a terminal,
-- where the password prompt and the build can be seen.

local lib = require("./lib.luau")
local tr = noctalia.tr
local trp = noctalia.trp

local tab = "system"
local isOpen = false
local requests = lib.requests()

-- What each command said, by name: { data } or { error }, with loading while it's asked (again)
local got = {}

local release, desktop -- read once per opening
local kept = nil -- { entries, count, home } or { error }
local checkedAt = nil -- when the health checks were last read

local openIssues = {} -- the health checks opened to show their hints
local restorePath = "" -- what to bring back from a snapshot
local restoreError = nil

local pathText = "" -- the path to check, as typed
local pathBoxes = 0 -- Noctalia gives a box its text once, when it's made, so another path takes another box
local pathError = nil
local checked = nil -- the path the answer is for
local keptQuery = ""
local keptFolded = {} -- the Kept groups that were closed
local keptOpen = {} -- the kept paths opened to show where they come from

local lostQuery = ""
local lostOpen = {} -- the Wiped folders opened or closed by hand
local rebuilt = {} -- the Wiped files the system makes again by itself
local lostGroups, lostAll = {}, {} -- the folders of the ones that aren't among those, and of all of them
local showRebuilt = false
local keeping = nil -- the Wiped path whose keep.nix entry is showing
local keepFolder = false -- the entry for its folder rather than the path itself

local appQuery = ""
local appFilter = "installed"
local busy = {} -- app ids being added or removed; these run to the end, even with the panel closed
local confirming = nil -- the app whose warning is showing, before it's added
local appsError = nil -- the last change that failed: { id, add, why }
local changes = 0 -- how many changes to the picks were started here
local listed = 0 -- how many of them the app list has: ones it was asked for after they ended
local applying = nil -- the plan Apply was pressed for, while the app list is read once more
local planChanged = false -- that list had another plan, which has to be looked at first
local terminalError = false

-- more rows than this slow the shell for nothing; a search or the terminal shows the rest
local maxRows = 250
-- and a script gets 25 ms at a time, which reading more paths than this could go past
local maxPaths = 2000

local render

local function draw()
  if isOpen then
    render()
  end
end

-- Asks a command again. What it said before stays until the new answer's there.
local function load(name, argv, valid, after, allowExit)
  local current = requests.start(name)
  got[name] = got[name] or {}
  got[name].loading = true
  lib.read(argv, valid, function(data, why)
    if not current() then
      return
    end
    got[name] = { data = data, error = why }
    if after then
      after(data)
    end
    draw()
  end, allowExit)
end

local function loadHealth()
  load("health", { "ephemeral-doctor", "--json", "--offline" }, lib.valid.health, function()
    checkedAt = os.date("%H:%M")
  end, 1)
end

local function loadLost()
  keeping = nil
  load("lost", { "ephemeral-doctor", "lost", "--json", "--limit", tostring(maxPaths) }, lib.valid.lost, function(data)
    if not data then
      return
    end
    rebuilt = {}
    for _, path in ipairs(data.rebuilt) do
      rebuilt[path] = true
    end
    -- once here, rather than each time the panel's drawn
    local worth = {}
    for _, path in ipairs(data.paths) do
      if not rebuilt[path] then
        table.insert(worth, path)
      end
    end
    lostGroups = lib.groupBy(worth, lib.groupOf)
    lostAll = #worth == #data.paths and lostGroups or lib.groupBy(data.paths, lib.groupOf)
  end)
end

local function loadApps(after)
  planChanged = false
  -- a list that's read while a change is being saved can be from before it
  local has = next(busy) == nil and changes or nil
  load("apps", { "ephemeral", "apps", "list", "--json" }, lib.valid.apps, function(data)
    if data and has then
      listed = has
    end
    if after then
      after(data)
    end
  end)
end

-- whether data, the app list a button was drawn from, is still what's saved, as far as this panel
-- knows. What's changed elsewhere it can't see; Refresh reads that, and Apply before it opens.
local function isCurrent(data)
  local answer = got.apps
  return answer ~= nil and answer.data == data and not answer.loading and next(busy) == nil and listed == changes
end

local function loadBackup()
  load("backup", { "ephemeral", "persistence", "export", "/etc/ephemeral" }, lib.valid.paths)
end

-- what holds a path and whether the backups read it; it reads no file's contents
local function loadPath(path)
  got["path:" .. path] = nil
  load("path:" .. path, { "ephemeral", "persistence", "export", path }, lib.valid.paths)
end

local function readKept()
  local raw = noctalia.readFile("/etc/ephemeral/kept.json")
  local data = raw and noctalia.json.decode(raw)
  local good = type(data) == "table"
    and lib.isList(data.entries, function(entry)
      return type(entry) == "table"
        and type(entry.path) == "string"
        and (entry.declaredIn == nil or lib.isList(entry.declaredIn))
    end)
  if not good then
    return { error = true }
  end
  local entries, home = {}, false
  for _, entry in ipairs(data.entries) do
    if entry.path == "/home" then
      home = true
    else
      table.insert(entries, entry)
    end
  end
  return { entries = entries, count = #entries, home = home }
end

local function inTerminal(argv)
  terminalError = not noctalia.runInTerminal(lib.terminalLine(argv))
  if terminalError then
    render()
  else
    panel.close()
  end
end

-- Reads the list once more, and opens the rebuild only when it's still what was reviewed. What another
-- program saves after that reading is in the rebuild too: it takes apps.json as it is by then.
local function apply(data)
  local plan = lib.plan(data)
  -- a click can come from before the last change was drawn
  if applying or plan == "" or not isCurrent(data) then
    render()
    return
  end
  applying = plan
  loadApps(function(now)
    local reviewed = applying
    applying = nil
    if not reviewed or not now then
      return
    elseif isCurrent(now) and lib.plan(now) == reviewed then
      inTerminal({ "ephemeral", "apps", "apply" })
    else
      planChanged = true
    end
  end)
  render()
end

-- Edits apps.json and nothing else; Apply does the rebuild. Where apps.json belongs to root the
-- change needs a password, and with no terminal here to type it in, it opens in one.
local function change(app, add, yes)
  local data = got.apps and got.apps.data
  if not data or busy[app.id] or not lib.plainId(app.id) then
    return
  end
  confirming = nil
  appsError = nil
  applying = nil
  local argv = { "ephemeral", "apps", add and "add" or "remove" }
  if yes then
    table.insert(argv, "--yes")
  end
  table.insert(argv, app.id)
  if data.needs_sudo then
    inTerminal(argv)
    return
  end
  busy[app.id] = true
  changes += 1
  lib.run(argv, function(why)
    busy[app.id] = nil
    if why then
      appsError = { id = app.id, add = add, label = app.label, why = why }
    end
    -- read what's saved now, once the last change is in
    if isOpen and next(busy) == nil then
      loadApps()
    end
    draw()
  end)
  render()
end

local function label(text, props)
  props = props or {}
  props.text = text
  props.color = props.color or "on_surface"
  props.maxLines = props.maxLines or 4
  return ui.label(props)
end

local function muted(text, props)
  props = props or {}
  props.color = "on_surface_variant"
  return label(text, props)
end

local function heading(text)
  return ui.label({ text = text, fontWeight = "bold", color = "on_surface", flexGrow = 1 })
end

-- Noctalia's theme has no role for a warning or for something that's right, so their colours are
-- tokens.json's; the noctalia-plugin check compares them
local function glyph(name, color, size)
  if color == "warning" then
    color = noctalia.isDarkMode() and "#f0c27a" or "#8a5d0f"
  elseif color == "success" then
    color = noctalia.isDarkMode() and "#a6e3a1" or "#2e7d32"
  end
  return ui.glyph({ name = name, size = size or 14, color = color or "on_surface_variant" })
end

-- a glyph and a line or more of text beside it
local function note(name, color, text, props)
  props = props or {}
  props.flexGrow = 1
  return ui.row({ gap = 8, align = "start" }, { glyph(name, color), (props.color and label or muted)(text, props) })
end

local function button(text, name, onClick, props)
  props = props or {}
  props.text = text
  props.glyph = name
  props.variant = props.variant or "outline"
  props.controlSize = "sm"
  props.onClick = onClick
  return ui.button(props)
end

-- opens a command in a terminal
local function action(text, name, argv, variant)
  return button(text, name, function()
    inTerminal(argv)
  end, { variant = variant })
end

local function waiting(text)
  return note("loader", nil, text)
end

local function failed(why, again)
  local parts = { note("alert-triangle", "error", tr("error.prefix", { error = why }), { color = "error" }) }
  if again then
    table.insert(parts, ui.row({}, { button(tr("error.again"), "refresh", function()
      again()
      render()
    end) }))
  end
  return ui.column({ gap = 8 }, parts)
end

local function more(hidden)
  return muted(trp("list.more", hidden))
end

-- the name of what folds, as one button
local function fold(key, text, open, onClick, name)
  return ui.button({
    key = key,
    text = text,
    glyph = name or (open and "chevron-down" or "chevron-right"),
    variant = "ghost",
    contentAlign = "start",
    controlSize = "sm",
    onClick = onClick,
  })
end

local function search(key, value, placeholder, onChange)
  return ui.input({
    key = key,
    value = value,
    placeholder = placeholder,
    controlSize = "sm",
    onChange = function(text)
      onChange(text)
      render()
    end,
  })
end

local function contains(text, words)
  return words == "" or string.find(string.lower(text), words, 1, true) ~= nil
end

local select

local function checkPath(text)
  local path, why = lib.path(text)
  -- a line break wouldn't stay in the box, and what's left would be another file's name
  text = why == "path.control" and "" or text
  if text ~= pathText then
    pathText = text
    pathBoxes += 1
  end
  pathError = why
  checked = path
  if path then
    loadPath(path)
  end
  if tab == "kept" then
    render()
  else
    select("kept")
  end
end

---- System

-- From the snapshot-dates service, which can read the snapshots' dates. They're hourly, so three
-- hours without one means they've stopped; not in the first hour after a boot, before snapper has
-- caught up with the time the machine was off.
local function snapshotStatus()
  local raw = noctalia.readFile("/run/ephemeral-snapshots/snapshots.json")
  local data = raw and noctalia.json.decode(raw)
  if type(data) ~= "table" or type(data.last) ~= "number" then
    return note("help-circle", nil, tr("snapshots.unknown"))
  end
  local now = os.time()
  local when = lib.when(os.date("%Y-%m-%dT%H:%M", data.last))
  if now - data.last > 3 * 3600 and now - (tonumber(data.booted) or 0) > 3600 then
    return note("alert-triangle", "error", data.last == 0 and tr("snapshots.none") or tr("snapshots.stale", { when = when }), { color = "error" })
  elseif data.last == 0 then
    return note("clock", nil, tr("snapshots.first"))
  end
  return note("camera", nil, tr("snapshots.last", { when = when, count = tonumber(data.count) or "?" }))
end

local function backupStatus()
  local answer = got.backup or {}
  if not answer.data then
    if answer.loading or not answer.error then
      return waiting(tr("backup.loading"))
    end
    return note("help-circle", nil, tr("backup.unknown"))
  end
  local backup = answer.data.backup
  if not backup.configured then
    return note("database", nil, tr("backup.none"))
  elseif backup.last_result and backup.last_result ~= "success" then
    local text = tr("backup.failed", { result = lib.clean(backup.last_result) })
    if backup.last_success then
      text = text .. " " .. tr("backup.last", { when = lib.when(backup.last_success) })
    end
    return note("alert-triangle", "error", text, { color = "error" })
  elseif backup.last_success then
    return note("database", nil, tr("backup.last", { when = lib.when(backup.last_success) }))
  end
  return note("database", nil, tr("backup.never"))
end

local function snapshotsSection()
  local function restore()
    local path, why = lib.path(restorePath)
    restoreError = why
    if path then
      inTerminal({ "ephemeral", "snapshot", "restore", path })
    else
      render()
    end
  end
  local parts = {
    heading(tr("snapshots.title")),
    snapshotStatus(),
    backupStatus(),
    muted(tr("snapshots.explain"), { fontSize = 12 }),
    ui.row({ gap = 8, align = "center" }, {
      ui.input({
        key = "restore",
        value = restorePath,
        placeholder = tr("snapshots.placeholder"),
        controlSize = "sm",
        submitOnEnter = true,
        flexGrow = 1,
        onChange = function(text)
          restorePath = text
        end,
        onSubmit = restore,
      }),
      button(tr("snapshots.restore"), "arrow-back-up", restore),
    }),
  }
  if restoreError then
    table.insert(parts, note("alert-triangle", "error", tr(restoreError), { color = "error" }))
  end
  return ui.column({ gap = 8 }, parts)
end

local looks = {
  failure = { "circle-x", "error" },
  warning = { "alert-triangle", "warning" },
  unknown = { "help-circle", "tertiary" },
}

-- one check that isn't right, with what to do about it; the rest of it is a click away
local function issueRow(check, kind, key)
  local text = kind == "unknown" and tr("health.unknown_status", { message = check.message, status = lib.clean(check.status) }) or check.message
  local extra = {}
  for _, line in ipairs(check.details or {}) do
    table.insert(extra, muted(line, { fontSize = 12, maxLines = 2 }))
  end
  if type(check.hint) == "string" then
    table.insert(extra, muted(check.hint, { fontSize = 12, maxLines = 8 }))
  end
  local open = openIssues[check.message]
  local said = { label(text, { maxLines = open and 8 or 2 }) }
  if not open and type(check.hint) == "string" then
    table.insert(said, muted(check.hint, { fontSize = 12, maxLines = 3 }))
  end
  local cells = { glyph(looks[kind][1], looks[kind][2]), ui.column({ gap = 2, flexGrow = 1 }, said) }
  if #extra == 0 then
    return ui.row({ key = key, gap = 8, align = "start", paddingV = 2 }, cells)
  end
  table.insert(cells, glyph(open and "chevron-down" or "chevron-right"))
  local row = ui.row({ gap = 8, align = "start", paddingV = 2, onClick = function()
    openIssues[check.message] = not open
    render()
  end }, cells)
  if not open then
    return ui.column({ key = key }, { row })
  end
  return ui.column({ key = key, gap = 4 }, { row, ui.column({ gap = 4, paddingH = 22 }, extra) })
end

-- ephemeral doctor's checks, as the user: a line that sums them up, then what isn't right. Nothing
-- here fixes anything; the hints say how.
local function healthSection()
  local answer = got.health or {}
  local again = button(tr("health.refresh"), "refresh", function()
    if not answer.loading then
      loadHealth()
      render()
    end
  end, { variant = "ghost", enabled = not answer.loading })
  if not answer.data then
    if answer.error and not answer.loading then
      return failed(answer.error, loadHealth)
    end
    return waiting(tr("health.loading"))
  end

  local data = answer.data
  local sorted = lib.sortChecks(data.checks)
  local words = {}
  for _, kind in ipairs({ "failure", "warning", "unknown" }) do
    if #sorted[kind] > 0 then
      table.insert(words, trp("health.count_" .. kind, #sorted[kind]))
    end
  end
  local good = #words == 0 and sorted.passed > 0
  if good then
    table.insert(words, trp("health.count_ok", sorted.passed))
  elseif #words == 0 then
    table.insert(words, tr("health.count_none"))
  end
  if data.complete ~= true then
    table.insert(words, tr("health.limited"))
  end
  local look = #sorted.failure > 0 and looks.failure or good and { "circle-check", "success" } or looks.warning
  local parts = {
    ui.row({ gap = 8, align = "center" }, {
      glyph(look[1], look[2], 18),
      ui.column({ gap = 2, flexGrow = 1 }, {
        label(table.concat(words, " · "), { fontWeight = "bold", maxLines = 2 }),
        muted(answer.loading and tr("health.loading") or tr("health.checked", { when = checkedAt or "?" }), { fontSize = 12 }),
      }),
      again,
    }),
  }
  local rows = {}
  for _, kind in ipairs({ "failure", "warning", "unknown" }) do
    for i, check in ipairs(sorted[kind]) do
      table.insert(rows, issueRow(check, kind, "h:" .. kind .. i))
    end
  end
  if #rows > 0 then
    table.insert(parts, ui.column({ gap = 6 }, rows))
  end
  for _, check in ipairs(sorted.waiting) do
    table.insert(parts, note("clock", nil, tr("health.waiting", { message = check.message })))
  end
  if data.complete ~= true then
    table.insert(parts, note("lock", nil, tr("health.incomplete"), { fontSize = 12 }))
  end
  return ui.column({ gap = 8 }, parts)
end

-- how many apps there are, and how many are waiting for a rebuild; unknown ones apart
local function countApps(apps)
  local count = { installed = 0, pending = 0, unknown = 0 }
  for _, app in ipairs(apps) do
    if lib.appState(app) == "unknown" then
      count.unknown += app.picked and 1 or 0
    elseif lib.isInstalled(app) then
      count.installed += 1
    end
    count.pending += lib.isPending(app) and 1 or 0
  end
  return count
end

-- a tab in a line: what it has now, and a click to it
local function tabLine(id, name, text)
  return ui.row({ key = "go:" .. id, gap = 8, align = "center", paddingV = 2, onClick = function()
    select(id)
  end }, {
    glyph(name),
    label(tr("system." .. id), { maxLines = 1, flexGrow = 1 }),
    muted(text, { maxLines = 1 }),
    glyph("chevron-right"),
  })
end

local function systemTab()
  local lines = {
    tabLine("kept", "lock", kept.error and tr("system.unreadable") or trp(kept.home and "system.kept_value" or "system.kept_value_only", kept.count)),
  }

  local lost = got.lost or {}
  local text = tr("system.lost_unread")
  if lost.loading then
    text = tr("system.reading")
  elseif lost.error then
    text = tr("system.unreadable")
  elseif lost.data then
    text = tr(lost.data.complete == true and "system.lost_value" or "system.lost_partial", { count = lost.data.total - lost.data.rebuilt_total })
  end
  table.insert(lines, tabLine("lost", "file-x", text))

  local apps = got.apps or {}
  if apps.data then
    local count = countApps(apps.data.apps)
    text = count.unknown > 0 and tr("system.apps_unknown", { count = count.unknown }) or tostring(count.installed)
    if count.pending > 0 then
      text = tr("system.apps_pending", { count = text, pending = count.pending })
    end
  else
    text = tr(apps.error and "system.unreadable" or "system.reading")
  end
  table.insert(lines, tabLine("apps", "apps", text))

  return ui.column({ gap = 14 }, {
    healthSection(),
    ui.separator({}),
    ui.column({ gap = 6 }, lines),
    ui.separator({}),
    snapshotsSection(),
  })
end

local function systemActions()
  return {
    action(tr("system.update"), "refresh", { "ephemeral", "update" }, "primary"),
    action(tr("system.list"), "history", { "ephemeral", "update", "--list" }),
    action(tr("system.all_checks"), "lock", { "sudo", "ephemeral", "doctor" }),
  }
end

---- Check a path

local answers = {
  persistent = { "circle-check", "success" },
  ephemeral = { "circle-x", "error" },
  mixed = { "circle-dashed", "tertiary" },
  unverified = { "alert-triangle", "error" },
  unknown = { "help-circle", "tertiary" },
  included = { "circle-check", "success" },
  partial = { "circle-dashed", "tertiary" },
  excluded = { "circle-x", "warning" },
  ["not-configured"] = { "circle-x", "warning" },
}

-- a question, the answer in a few words, and why
local function answerRow(question, prefix, word, lines)
  local look = answers[word]
  if not look then
    look, word = answers.unknown, "unknown"
  end
  local text = {
    muted(question, { fontSize = 12 }),
    label(tr(prefix .. word), { fontWeight = "bold" }),
  }
  for _, line in ipairs(lines) do
    table.insert(text, muted(line, { fontSize = 12 }))
  end
  return ui.row({ gap = 8, align = "start" }, {
    glyph(look[1], look[2], 18),
    ui.column({ gap = 2, flexGrow = 1 }, text),
  })
end

local function modules(names)
  local words = {}
  for _, name in ipairs(names or {}) do
    if type(name) == "string" then
      table.insert(words, name)
    end
  end
  return #words > 0 and table.concat(words, ", ") or nil
end

local function pathAnswer()
  local path = checked
  local answer = got["path:" .. path]
  if not answer or answer.loading then
    return waiting(tr("check.loading"))
  elseif answer.error then
    return failed(answer.error, function()
      loadPath(path)
    end)
  end
  local facts, backup = answer.data.paths[1], answer.data.backup

  local survives = {}
  if lib.leadsElsewhere(checked, facts.path) then
    table.insert(survives, tr("check.leads", { path = lib.shown(checked) }))
  end
  if facts.exists == "no" then
    table.insert(survives, tr("check.missing"))
  elseif facts.exists ~= "yes" then
    table.insert(survives, tr("check.unreadable"))
  end
  if type(facts.link) == "string" then
    table.insert(survives, tr("check.link", { target = lib.shown(facts.link) }))
  end
  table.insert(survives, tr("check.why_" .. (answers[facts.classification] and facts.classification or "unknown")))
  if type(facts.mechanism) == "string" then
    table.insert(survives, tr("check.how", { how = facts.mechanism }))
  end
  if facts.classification == "mixed" and lib.isList(facts.kept_inside) and #facts.kept_inside > 0 then
    table.insert(survives, tr("check.inside", { paths = lib.shown(table.concat(facts.kept_inside, ", ", 1, math.min(6, #facts.kept_inside))) .. (#facts.kept_inside > 6 and ", …" or "") }))
  end
  if facts.unknown_inside == true then
    table.insert(survives, tr("check.unknown_inside"))
  end
  local from = modules(facts.declared_in)
  if from then
    table.insert(survives, facts.inside_declared and tr("check.part_of", { path = lib.shown(facts.inside_declared), modules = from }) or tr("check.from", { modules = from }))
  end

  local covered = {}
  if facts.backup_coverage ~= "not-configured" then
    if type(facts.backup_reason) == "string" then
      table.insert(covered, facts.backup_reason)
    end
    if backup.last_result and backup.last_result ~= "success" then
      table.insert(covered, tr("backup.failed", { result = lib.clean(backup.last_result) }))
    end
    table.insert(covered, backup.last_success and tr("backup.last", { when = lib.when(backup.last_success) }) or tr("backup.never"))
    table.insert(covered, backup.last_check and tr("check.last_check", { when = lib.when(backup.last_check) }) or tr("check.last_check_unknown"))
    table.insert(covered, tr("check.no_proof"))
  end

  return ui.column({ key = "answer", gap = 10 }, {
    label(lib.shown(facts.path), { fontFamily = "JetBrains Mono", fontSize = 12 }),
    answerRow(tr("check.survives"), "check.survives_", facts.classification, survives),
    answerRow(tr("check.backed_up"), "check.backup_", facts.backup_coverage, covered),
  })
end

local function pathBox()
  local function check()
    checkPath(pathText)
  end
  return ui.row({ key = "check" .. pathBoxes, gap = 8, align = "center" }, {
    ui.input({
      key = "path",
      value = pathText,
      placeholder = tr("check.placeholder"),
      controlSize = "sm",
      submitOnEnter = true,
      flexGrow = 1,
      onChange = function(text)
        if text == pathText then
          return
        end
        pathText = text
        -- an answer to what was typed before would look like one to this
        if checked or pathError then
          checked, pathError = nil, nil
          render()
        end
      end,
      onSubmit = check,
    }),
    button(tr("check.button"), "search", check, { variant = "primary" }),
  })
end

---- Kept

-- where a kept path is, in words; the module that keeps it is in its details
local places = { "home", "etc", "varlib", "root", "other" }

local function placeOf(path)
  if string.sub(path, 1, 6) == "/home/" then
    return "home"
  elseif string.sub(path, 1, 5) == "/etc/" then
    return "etc"
  elseif string.sub(path, 1, 9) == "/var/lib/" then
    return "varlib"
  elseif path == "/root" or string.sub(path, 1, 6) == "/root/" then
    return "root"
  end
  return "other"
end

local function keptRow(entry)
  local open = keptOpen[entry.path]
  local row = ui.row({ gap = 8, align = "center", paddingV = 2, onClick = function()
    keptOpen[entry.path] = not open
    render()
  end }, {
    glyph(entry.kind == "file" and "file" or "folder"),
    label(entry.path, { maxLines = 2, flexGrow = 1 }),
    glyph(open and "chevron-down" or "chevron-right"),
  })
  if not open then
    return ui.column({ key = "k:" .. entry.path, paddingH = 16 }, { row })
  end
  return ui.column({ key = "k:" .. entry.path, paddingH = 16, gap = 6 }, {
    row,
    ui.column({ paddingH = 22, gap = 6 }, {
      muted(tr("check.from", { modules = modules(entry.declaredIn) or "?" }), { fontSize = 12 }),
      ui.row({}, { button(tr("kept.check"), "search", function()
        checkPath(entry.path)
      end) }),
    }),
  })
end

local function keptTab()
  local children = {}
  if pathError then
    table.insert(children, note("alert-triangle", "error", tr(pathError), { color = "error" }))
  elseif checked then
    table.insert(children, pathAnswer())
  else
    table.insert(children, muted(tr("check.explain")))
  end
  table.insert(children, ui.separator({}))

  if kept.error then
    table.insert(children, failed(tr("kept.missing"), function()
      kept = readKept()
    end))
    return ui.column({ gap = 12 }, children)
  end
  table.insert(children, note("home", nil, tr(kept.home and "kept.home" or "kept.no_home")))
  table.insert(children, muted(tr("kept.explain")))
  table.insert(children, search("kept-search", keptQuery, tr("kept.search"), function(text)
    keptQuery = text
  end))

  local words = string.lower(lib.trim(keptQuery))
  local byPlace = {}
  for _, entry in ipairs(kept.entries) do
    if contains(entry.path .. " " .. (modules(entry.declaredIn) or ""), words) then
      local place = placeOf(entry.path)
      byPlace[place] = byPlace[place] or {}
      table.insert(byPlace[place], entry)
    end
  end
  local groups = {}
  for _, place in ipairs(places) do
    if byPlace[place] then
      table.sort(byPlace[place], function(a, b)
        return a.path < b.path
      end)
      table.insert(groups, { name = place, items = byPlace[place] })
    end
  end
  local list, hidden = lib.window(groups, function(group)
    return words ~= "" or not keptFolded[group.name]
  end, maxRows)
  local rows = {}
  for _, row in ipairs(list) do
    if row.item then
      table.insert(rows, keptRow(row.item))
    else
      local place = row.group.name
      table.insert(rows, fold("g:" .. place, tr("list.group", { name = tr("kept.place_" .. place), count = #row.group.items }), row.open, function()
        keptFolded[place] = not keptFolded[place]
        render()
      end))
    end
  end
  if #rows == 0 then
    table.insert(rows, muted(tr(words == "" and "kept.none" or "kept.no_match")))
  end
  if hidden > 0 then
    table.insert(rows, more(hidden))
  end
  table.insert(children, ui.column({ gap = 4 }, rows))
  return ui.column({ gap = 12 }, children)
end

---- Wiped

local function keepBody(target)
  local answer = got["path:" .. target]
  if not answer or answer.loading then
    return waiting(tr("keep.reading"))
  elseif answer.error then
    return failed(answer.error, function()
      loadPath(target)
    end)
  end
  local facts = answer.data.paths[1]
  local refusal = lib.keepRefusal(facts)
  if refusal then
    return note("circle-x", "tertiary", tr(refusal))
  end
  local entry = facts.keep.entry
  local parts = { muted(tr("keep.where", { list = facts.keep.list })) }
  if facts.keep.list == "directories" then
    table.insert(parts, note("alert-triangle", "warning", tr("keep.whole_folder", { folder = lib.shown(target) })))
  end
  table.insert(parts, ui.column({ fill = "surface_variant", radius = 6, padding = 8 }, {
    label(entry, { maxLines = 12, fontFamily = "JetBrains Mono", fontSize = 12 }),
  }))
  table.insert(parts, muted(tr("keep.carry_over"), { fontSize = 12, maxLines = 6 }))
  table.insert(parts, ui.row({ gap = 8 }, {
    button(tr("keep.copy"), "copy", function()
      noctalia.copyToClipboard(entry, "text/plain")
    end),
  }))
  return ui.column({ gap = 8 }, parts)
end

local function lostRow(path)
  local open = keeping == path
  local right
  if rebuilt[path] then
    right = button(tr("kept.check"), nil, function()
      checkPath(path)
    end, { variant = "ghost" })
  else
    right = button(tr(open and "keep.close" or "keep.open"), nil, function()
      if open then
        keeping = nil
      else
        keeping, keepFolder = path, false
        loadPath(path)
      end
      render()
    end, { variant = "ghost" })
  end
  local row = ui.row({ gap = 8, align = "center" }, { glyph("file"), label(lib.shown(path), { maxLines = 3, flexGrow = 1 }), right })
  if not open then
    return ui.column({ key = "l:" .. path, paddingH = 16 }, { row })
  end

  -- not known until the path is read, and not there when it belongs to many programs
  local answer = got["path:" .. path]
  local facts = answer and answer.data and answer.data.paths[1]
  local parent = facts and facts.keep and facts.keep.folder
  local choices = {
    button(tr("kept.check"), "search", function()
      checkPath(path)
    end),
  }
  if parent then
    table.insert(choices, button(tr(keepFolder and "keep.this" or "keep.folder"), keepFolder and "file" or "folder", function()
      keepFolder = not keepFolder
      if keepFolder then
        loadPath(parent)
      end
      render()
    end, { variant = "ghost" }))
  end
  return ui.column({ key = "l:" .. path, gap = 8, paddingH = 16 }, {
    row,
    ui.row({ gap = 6 }, choices),
    keepBody(keepFolder and parent or path),
  })
end

local function lostTab()
  local answer = got.lost or {}
  if not answer.data then
    if answer.error and not answer.loading then
      return failed(answer.error, loadLost)
    end
    return waiting(tr("lost.loading"))
  end
  local lost = answer.data
  local worth = lost.total - lost.rebuilt_total
  local children = {
    ui.row({ gap = 8, align = "center" }, {
      label(tr(lost.complete == true and "lost.count" or "lost.count_partial", { count = worth }), { fontWeight = "bold", flexGrow = 1 }),
      button(tr(answer.loading and "lost.refreshing" or "lost.refresh"), "refresh", function()
        if not (got.lost and got.lost.loading) then
          loadLost()
          render()
        end
      end, { variant = "ghost", enabled = not answer.loading }),
    }),
    muted(tr("lost.explain", { since = lib.when(lost.since) })),
  }
  if lost.complete ~= true then
    local permission = lost.incomplete == nil or lost.incomplete == "permission"
    table.insert(children, note(permission and "lock" or "alert-triangle", "tertiary", tr(permission and "lost.incomplete" or "lost.incomplete_error")))
  end

  -- another boot's files, apart from the list of this one's
  local health = got.health and got.health.data
  if health and type(health.previous_root_until) == "string" then
    table.insert(children, note("history", nil, tr("lost.previous", { ["until"] = lib.when(health.previous_root_until) }), { fontSize = 12, maxLines = 6 }))
    table.insert(children, ui.separator({}))
  end

  local words = string.lower(lib.trim(lostQuery))
  local unlisted = lost.unlisted or 0
  if unlisted > 0 then
    table.insert(children, note("list-details", "tertiary", trp("lost.unlisted", unlisted)))
  end
  if #lost.paths + unlisted < lost.total then
    table.insert(children, note("list-details", "tertiary", tr("lost.too_many", { count = #lost.paths, total = lost.total })))
  end
  local groups = showRebuilt and lostAll or lostGroups
  if words ~= "" then
    local matching = {}
    for _, group in ipairs(groups) do
      local items = {}
      for _, path in ipairs(group.items) do
        if contains(path, words) then
          table.insert(items, path)
        end
      end
      if #items > 0 then
        table.insert(matching, { name = group.name, items = items })
      end
    end
    groups = matching
  end
  local few = (showRebuilt and lost.total or worth) <= 10
  local list, hidden = lib.window(groups, function(group)
    local open = lostOpen[group.name]
    if open == nil then
      open = words ~= "" or few
    end
    if open and not group.sorted then
      table.sort(group.items)
      group.sorted = true
    end
    return open
  end, maxRows)
  local rows = {}
  for _, row in ipairs(list) do
    if row.item then
      table.insert(rows, lostRow(row.item))
    else
      local folder, open = row.group.name, row.open
      table.insert(rows, fold("g:" .. folder, tr("list.group", { name = lib.shown(folder), count = #row.group.items }), open, function()
        lostOpen[folder] = not open
        render()
      end))
    end
  end
  if #rows == 0 then
    table.insert(rows, muted(tr(words == "" and "lost.none" or "lost.no_match")))
  end
  if hidden > 0 then
    table.insert(rows, more(hidden))
  end
  table.insert(children, ui.column({ gap = 4 }, rows))
  if lost.rebuilt_total > 0 then
    -- past the limit they're only counted
    local listed = #lost.rebuilt > 0
    table.insert(children, ui.row({ gap = 8, align = "center" }, {
      glyph("recycle"),
      muted(trp(listed and showRebuilt and "lost.generated_shown" or "lost.generated_hidden", lost.rebuilt_total), { flexGrow = 1, fontSize = 12 }),
      listed and button(tr(showRebuilt and "lost.generated_hide" or "lost.generated_show"), nil, function()
        showRebuilt = not showRebuilt
        render()
      end, { variant = "ghost" }) or nil,
    }))
  end
  return ui.column({ gap = 10 }, children)
end

local function lostActions()
  local actions = { action(tr("lost.everywhere"), "lock", { "sudo", "ephemeral", "doctor", "lost" }) }
  local health = got.health and got.health.data
  if health and type(health.previous_root_until) == "string" then
    table.insert(actions, action(tr("lost.previous_list"), "lock", { "sudo", "ephemeral", "doctor", "previous" }))
  end
  return actions
end

---- Apps

-- what the button on a row does, by the app's state: the pick it changes to, the word and the glyph
local function choice(app)
  local state = lib.appState(app)
  if state == "add" then
    return "apps.undo", "arrow-back-up"
  elseif state == "remove" then
    return "apps.keep", "arrow-back-up"
  elseif app.picked then
    return "apps.remove", "minus"
  end
  return "apps.add", "plus"
end

-- by the app's state: what's there, what a rebuild will change, and what isn't known look different
local appLooks = {
  installed = { "circle-check", "success" },
  add = { "clock-plus", "tertiary" },
  remove = { "clock-minus", "tertiary" },
  download = { "alert-triangle", "warning" },
  unknown = { "help-circle", "tertiary" },
  available = { "package" },
}

local function appRow(app)
  local state = lib.appState(app)
  local tags = {}
  -- every row under Installed has the same word otherwise
  if state ~= "installed" or appFilter ~= "installed" or appQuery ~= "" then
    table.insert(tags, tr(state == "available" and app.flatpak_installed and "apps.state_by_hand" or "apps.state_" .. state))
  end
  if app.flatpak then
    table.insert(tags, tr("apps.tag_flathub"))
  end
  if app.unfree then
    table.insert(tags, tr("apps.tag_unfree"))
  end
  if app.warn and not app.picked then
    table.insert(tags, tr("apps.tag_warning"))
  end
  local about = { label(app.label, { maxLines = 1 }), muted(app.description, { fontSize = 12, maxLines = 2 }) }
  if #tags > 0 then
    table.insert(about, muted(table.concat(tags, " · "), { fontSize = 12, maxLines = 2 }))
  end
  local right
  if busy[app.id] then
    right = muted(tr("apps.saving"), { fontSize = 12 })
  elseif confirming ~= app.id then
    local text, name = choice(app)
    right = button(tr(text), name, function()
      if not app.picked and app.warn then
        confirming = app.id
        render()
      else
        change(app, not app.picked, false)
      end
    end, { variant = "ghost" })
  end
  local cells = {
    glyph(appLooks[state][1], appLooks[state][2], 16),
    ui.column({ gap = 2, flexGrow = 1 }, about),
  }
  if right then
    table.insert(cells, right)
  end
  local row = ui.row({ gap = 10, align = "center" }, cells)
  if confirming ~= app.id then
    return ui.column({ key = "a:" .. app.id, paddingH = 4 }, { row })
  end
  -- the same warning the picker shows, read before it's added
  return ui.column({ key = "a:" .. app.id, gap = 8, paddingH = 4 }, {
    row,
    note("alert-triangle", "warning", app.warn, { color = "on_surface", maxLines = 12 }),
    ui.row({ gap = 8 }, {
      button(tr("apps.add_anyway"), "plus", function()
        change(app, true, true)
      end),
      button(tr("apps.cancel"), nil, function()
        confirming = nil
        render()
      end, { variant = "ghost" }),
    }),
  })
end

-- the first few names, and how many more there are, which Pending lists
local function someOf(names)
  local shown = 6
  if #names <= shown + 1 then
    return table.concat(names, ", ")
  end
  return tr("apps.review_more", { apps = table.concat(names, ", ", 1, shown), count = #names - shown })
end

-- what the next rebuild does with the picks, by name, above the list with Apply
local function review(data)
  local names = { add = {}, remove = {}, download = {} }
  for _, app in ipairs(data.apps) do
    if lib.isPending(app) then
      table.insert(names[lib.appState(app)], app.label)
    end
  end
  local lines = {}
  for _, state in ipairs({ "add", "remove", "download" }) do
    if #names[state] > 0 then
      table.insert(lines, label(tr("apps.review_" .. state, { apps = someOf(names[state]) }), { maxLines = 5 }))
    end
  end
  if lib.isMoving(data) then
    table.insert(lines, label(tr("apps.review_desktop", { to = data.desktop, from = data.running_desktop }), { maxLines = 3 }))
  end
  if #lines == 0 then
    return planChanged and muted(tr("apps.review_empty")) or nil
  end
  if planChanged then
    table.insert(lines, 1, note("alert-triangle", "warning", tr("apps.review_changed"), { color = "on_surface" }))
  end
  local current = isCurrent(data)
  table.insert(lines, muted(tr(current and "apps.review_saved" or "apps.review_wait"), { fontSize = 12 }))
  return ui.row({ key = "review", gap = 10, align = "center" }, {
    ui.column({ gap = 2, flexGrow = 1 }, lines),
    button(tr("apps.apply"), "player-play", function()
      apply(data)
    end, { variant = "primary", enabled = current }),
  })
end

-- what stays above the list while it scrolls
local function appsTop()
  local parts = { search("search", appQuery, tr("apps.search"), function(text)
    appQuery = text
  end) }
  local data = got.apps and got.apps.data
  if not data then
    return parts
  end
  local pending = countApps(data.apps).pending
  local filters = {}
  for _, id in ipairs({ "installed", "all", "pending" }) do
    table.insert(filters, ui.button({
      key = "filter:" .. id,
      text = tr("apps.filter_" .. id, { count = pending }),
      -- outlined: Apply is the only filled one here, and `selected` would fill this too
      variant = appFilter == id and "outline" or "ghost",
      controlSize = "sm",
      flexGrow = 1,
      onClick = function()
        appFilter = id
        render()
      end,
    }))
  end
  -- for what was changed in a terminal or the launcher meanwhile
  local reading = got.apps.loading == true
  table.insert(filters, button(tr(reading and "apps.refreshing" or "apps.refresh"), "refresh", function()
    if not got.apps.loading then
      loadApps()
      render()
    end
  end, { key = "refresh", variant = "ghost", enabled = not reading }))
  table.insert(parts, ui.row({ gap = 6 }, filters))
  local summary = review(data)
  if summary then
    table.insert(parts, summary)
  end
  return parts
end

local function appsTab()
  local answer = got.apps or {}
  local children = {}
  if appsError then
    local err = appsError
    table.insert(children, note("alert-triangle", "error", tr("apps.failed", { app = err.label, error = err.why }), { color = "error" }))
    table.insert(children, ui.row({ gap = 8 }, {
      action(tr("apps.in_terminal"), "terminal-2", { "ephemeral", "apps", err.add and "add" or "remove", err.id }),
    }))
  end
  if answer.error and not answer.loading then
    table.insert(children, failed(answer.error, loadApps))
  end
  if not answer.data then
    if answer.loading then
      table.insert(children, waiting(tr("apps.loading")))
    end
    return ui.column({ gap = 14 }, children)
  end
  if answer.data.needs_sudo then
    table.insert(children, note("lock", "tertiary", tr("apps.needs_sudo")))
  end

  local words = string.lower(lib.trim(appQuery))
  local matching = {}
  for _, app in ipairs(answer.data.apps) do
    local match
    if words ~= "" then
      match = noctalia.fuzzyScore(words, string.lower(app.label .. " " .. app.id .. " " .. app.description)) ~= nil
    elseif appFilter == "installed" then
      match = lib.isInstalled(app)
    elseif appFilter == "pending" then
      match = lib.isPending(app)
    else
      match = true
    end
    if match then
      table.insert(matching, app)
    end
  end
  if words ~= "" and appFilter ~= "all" then
    table.insert(children, muted(tr("apps.searching_all"), { fontSize = 12 }))
  end
  table.sort(matching, function(a, b)
    return string.lower(a.label) < string.lower(b.label)
  end)
  local groups = lib.groupBy(matching, function(app)
    return app.category
  end)
  -- what Apply would do is listed whole
  local all = words == "" and appFilter == "pending"
  local list, hidden = lib.window(groups, function()
    return true
  end, all and #matching + #groups or maxRows)
  for _, row in ipairs(list) do
    table.insert(children, row.item and appRow(row.item) or ui.row({ key = "c:" .. row.group.name }, { heading(row.group.name) }))
  end
  if #matching == 0 then
    table.insert(children, muted(tr(words ~= "" and "apps.no_match" or "apps.none_" .. appFilter)))
  end
  if hidden > 0 then
    table.insert(children, more(hidden))
  end
  return ui.column({ gap = 10 }, children)
end

---- the panel

local tabs = {
  { id = "system", glyph = "info-circle", body = systemTab, actions = systemActions },
  {
    id = "kept",
    glyph = "lock",
    body = keptTab,
    top = function()
      return { pathBox() }
    end,
    actions = function()
      return { action(tr("kept.explore"), "terminal-2", { "ephemeral", "persistence" }) }
    end,
  },
  {
    id = "lost",
    glyph = "file-x",
    body = lostTab,
    top = function()
      return got.lost and got.lost.data and { search("lost-search", lostQuery, tr("lost.search"), function(text)
        lostQuery = text
      end) } or {}
    end,
    actions = lostActions,
  },
  {
    id = "apps",
    glyph = "apps",
    body = appsTab,
    top = appsTop,
    actions = function()
      return { action(tr("apps.pick"), "terminal-2", { "ephemeral", "apps" }) }
    end,
  },
}

local function known(id)
  for _, t in ipairs(tabs) do
    if t.id == id then
      return t
    end
  end
  return nil
end

select = function(id)
  tab = id
  if id ~= "apps" then
    applying = nil
  end
  -- it walks the whole of /, so only when someone looks
  if id == "lost" and not got.lost then
    loadLost()
  end
  render()
end

render = function()
  local tabButtons = {}
  for _, t in ipairs(tabs) do
    table.insert(tabButtons, ui.button({
      key = "tab:" .. t.id,
      text = tr("tab." .. t.id),
      glyph = t.glyph,
      variant = tab == t.id and "primary" or "ghost",
      selected = tab == t.id,
      controlSize = "sm",
      flexGrow = 1,
      onClick = function()
        select(t.id)
      end,
    }))
  end

  local current = known(tab)
  local parts = {
    ui.row({ key = "title", gap = 10, align = "center" }, {
      ui.image({ path = "snowflake-panel.png", width = 20, height = 20 }),
      ui.label({ text = tr("title"), fontSize = 18, fontWeight = "bold", color = "on_surface" }),
      muted(release .. " · " .. desktop, { fontSize = 12, maxLines = 1, flexGrow = 1 }),
      ui.button({ glyph = "x", variant = "ghost", controlSize = "sm", tooltip = tr("close"), onClick = function()
        panel.close()
      end }),
    }),
    ui.row({ key = "tabs", gap = 6 }, tabButtons),
  }
  for _, part in ipairs(current.top and current.top() or {}) do
    table.insert(parts, part)
  end
  table.insert(parts, ui.scroll({ key = "body:" .. tab, flexGrow = 1, gap = 12 }, { current.body() }))
  if terminalError then
    table.insert(parts, note("alert-triangle", "error", tr("error.terminal"), { color = "error" }))
  end
  table.insert(parts, ui.column({ key = "actions:" .. tab, gap = 6 }, {
    ui.separator({}),
    ui.row({ gap = 8, align = "center" }, current.actions()),
    muted(tr("terminal.actions"), { fontSize = 12, maxLines = 2 }),
  }))
  panel.render(ui.column({ flexGrow = 1, gap = 10 }, parts))
end

local desktopNames = { gnome = "GNOME", plasma = "Plasma", niri = "niri", umbriel = "Umbriel" }

local function firstLine(path)
  local text = noctalia.readFile(path)
  return text and lib.clean(string.match(text, "^[^\n]*")) or "?"
end

function onOpen(context)
  -- read again at every open: a rebuild or a reboot may have changed all of it
  isOpen = true
  requests.forget()
  got = {}
  rebuilt = {}
  keeping, confirming, appsError, terminalError = nil, nil, nil, false
  applying = nil
  pathText, pathError, checked = "", nil, nil
  restorePath, restoreError = "", nil
  release = firstLine("/etc/ephemeral/release")
  desktop = firstLine("/etc/ephemeral/desktop")
  desktop = desktopNames[desktop] or desktop
  kept = readKept()
  if known(context) then
    tab = context
  end
  loadHealth()
  loadBackup()
  loadApps()
  select(tab)
end

function onClose()
  isOpen = false
  applying = nil
end
