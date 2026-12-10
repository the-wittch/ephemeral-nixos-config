--!nonstrict
-- The Ephemeral panel. It only reads: what's kept comes from /etc/ephemeral/kept.json, the rest
-- from the ephemeral commands, which own every rule about the machine. Anything that changes it
-- opens that command in a terminal, where the password prompt and the rebuild can be seen.

local tr = noctalia.tr

local tab = "system"
local kept = nil -- { groups = { { name, paths } }, count }
local lost = nil -- nil until read; then { loading } or the JSON, or { error }
local apps = nil
local query = ""

-- a whole list in one panel slows the shell for nothing; the terminal shows the rest
local maxRows = 250

local function trim(s)
  return (string.gsub(s or "", "^%s*(.-)%s*$", "%1"))
end

local function firstLine(path)
  local text = noctalia.readFile(path)
  return text and trim(text) or nil
end

-- keeps the terminal open after the command, so its last words can be read
local function inTerminal(command)
  noctalia.runInTerminal(command .. "; printf '\\n%s' " .. "'" .. tr("terminal.close") .. "'; read -r _")
  panel.close()
end

local function readKept()
  local raw = noctalia.readFile("/etc/ephemeral/kept.json")
  local data = raw and noctalia.json.decode(raw)
  if not data or not data.entries then
    return { groups = {}, count = 0, missing = true }
  end
  local byModule, order = {}, {}
  for _, entry in ipairs(data.entries) do
    local name = (entry.declaredIn and entry.declaredIn[1]) or "?"
    name = string.gsub(name, "^this machine's flake: ", "")
    if not byModule[name] then
      byModule[name] = {}
      table.insert(order, name)
    end
    table.insert(byModule[name], entry)
  end
  table.sort(order)
  local groups = {}
  for _, name in ipairs(order) do
    table.sort(byModule[name], function(a, b)
      return a.path < b.path
    end)
    table.insert(groups, { name = name, entries = byModule[name] })
  end
  return { groups = groups, count = #data.entries }
end

local render

local function readJson(argv, done)
  local ok = noctalia.runAsync(argv, function(result)
    if result.exitCode ~= 0 then
      done({ error = trim(result.stderr) ~= "" and trim(result.stderr) or tr("error.failed") })
      return
    end
    local data, err = noctalia.json.decode(result.stdout)
    done(data or { error = err })
  end)
  if not ok then
    done({ error = tr("error.failed") })
  end
end

local function loadLost()
  lost = { loading = true }
  readJson({ "ephemeral-doctor", "lost", "--json" }, function(data)
    lost = data
    render()
  end)
end

local function loadApps()
  apps = { loading = true }
  readJson({ "ephemeral", "apps", "list", "--json" }, function(data)
    apps = data
    render()
  end)
end

-- pieces ------------------------------------------------------------------------------------

local function muted(text, props)
  props = props or {}
  props.text = text
  props.color = props.color or "on_surface_variant"
  props.maxLines = props.maxLines or 3
  return ui.label(props)
end

local function fact(glyph, name, value, key)
  return ui.row({ key = key, gap = 10, align = "center" }, {
    ui.glyph({ name = glyph, size = 16, color = "primary" }),
    ui.label({ text = name, color = "on_surface", flexGrow = 1 }),
    ui.label({ text = value, color = "on_surface_variant" }),
  })
end

local function pathRow(path, glyph, key)
  return ui.row({ key = key, gap = 8, align = "center", paddingH = 4 }, {
    ui.glyph({ name = glyph, size = 14, color = "on_surface_variant" }),
    ui.label({ text = path, color = "on_surface", maxLines = 2 }),
  })
end

local function action(text, glyph, command, variant)
  return ui.button({
    text = text,
    glyph = glyph,
    variant = variant or "secondary",
    controlSize = "sm",
    onClick = function()
      inTerminal(command)
    end,
  })
end

local function waiting(text)
  return ui.row({ gap = 8, align = "center" }, {
    ui.glyph({ name = "loader", size = 14, color = "on_surface_variant" }),
    muted(text),
  })
end

local function failed(err)
  return ui.row({ gap = 8, align = "center" }, {
    ui.glyph({ name = "alert-triangle", size = 14, color = "error" }),
    muted(tr("error.prefix", { error = err }), { color = "error" }),
  })
end

-- tabs --------------------------------------------------------------------------------------

local desktopNames = { gnome = "GNOME", plasma = "Plasma", niri = "niri", umbriel = "Umbriel", none = "none" }

local function systemTab()
  local desktop = firstLine("/etc/ephemeral/desktop") or "?"
  local rows = {
    fact("tag", tr("system.release"), firstLine("/etc/ephemeral/release") or "?", "release"),
    fact("layout-dashboard", tr("system.desktop"), desktopNames[desktop] or desktop, "desktop"),
  }
  if kept then
    table.insert(rows, fact("lock", tr("system.kept"), tr("system.kept_value", { count = kept.count }), "kept"))
  end
  if lost and lost.paths then
    table.insert(rows, fact("file-x", tr("system.lost"), tostring(#lost.paths), "lost"))
  end
  if apps and apps.apps then
    local installed, pending = 0, 0
    for _, app in ipairs(apps.apps) do
      if app.installed then
        installed += 1
      end
      if app.picked ~= app.installed then
        pending += 1
      end
    end
    local value = tostring(installed)
    if pending > 0 then
      value = tr("system.apps_pending", { count = installed, pending = pending })
    end
    table.insert(rows, fact("apps", tr("system.apps"), value, "apps"))
  end

  return ui.column({ gap = 16 }, {
    ui.column({ gap = 10 }, rows),
    ui.separator({}),
    muted(tr("system.explain")),
    ui.column({ gap = 8, align = "start" }, {
      action(tr("system.update"), "refresh", "ephemeral update", "primary"),
      action(tr("system.doctor"), "stethoscope", "ephemeral doctor"),
      action(tr("system.list"), "history", "ephemeral update --list"),
    }),
  })
end

local function keptTab()
  local children = { muted(tr("kept.explain")) }
  if kept.missing then
    table.insert(children, failed(tr("kept.missing")))
  end
  for _, group in ipairs(kept.groups) do
    local rows = { ui.label({ text = group.name, fontSize = 12, color = "primary" }) }
    for _, entry in ipairs(group.entries) do
      table.insert(rows, pathRow(entry.path, entry.kind == "file" and "file" or "folder", "k:" .. entry.path))
    end
    table.insert(children, ui.column({ key = "g:" .. group.name, gap = 4 }, rows))
  end
  table.insert(children, ui.row({ gap = 8 }, {
    action(tr("kept.explore"), "list-details", "ephemeral persistence"),
  }))
  return ui.column({ gap = 14 }, children)
end

local function lostTab()
  if not lost or lost.loading then
    return waiting(tr("lost.loading"))
  end
  if lost.error then
    return failed(lost.error)
  end
  local children = {
    muted(tr("lost.explain", { since = string.gsub(lost.since or "?", "T(%d+:%d+).*$", " %1") })),
  }
  if lost.complete == false then
    table.insert(children, ui.row({ gap = 8, align = "center" }, {
      ui.glyph({ name = "lock", size = 14, color = "tertiary" }),
      muted(tr("lost.incomplete"), { flexGrow = 1 }),
    }))
  end
  if #lost.paths == 0 then
    table.insert(children, muted(tr("lost.none")))
  end
  local rows = {}
  for i, path in ipairs(lost.paths) do
    if i > maxRows then
      table.insert(rows, muted(tr("lost.more", { count = #lost.paths - maxRows })))
      break
    end
    table.insert(rows, pathRow(path, "file", "l:" .. path))
  end
  table.insert(children, ui.column({ gap = 4 }, rows))
  table.insert(children, ui.row({ gap = 8 }, {
    ui.button({ text = tr("lost.refresh"), glyph = "refresh", variant = "secondary", controlSize = "sm", onClick = function()
      loadLost()
      render()
    end }),
    action(tr("lost.everywhere"), "search", "sudo ephemeral-doctor lost"),
  }))
  return ui.column({ gap = 12 }, children)
end

local function appRow(app)
  local tags = {}
  if app.picked and not app.installed then
    table.insert(tags, tr("apps.tag_pending"))
  elseif app.installed and not app.picked then
    table.insert(tags, tr("apps.tag_leaving"))
  elseif not app.installed then
    table.insert(tags, tr("apps.tag_available"))
  end
  if app.flatpak then
    table.insert(tags, tr("apps.tag_flathub"))
  end
  if app.unfree then
    table.insert(tags, tr("apps.tag_unfree"))
  end
  local right = {}
  if app.warn then
    table.insert(right, ui.box({ tooltip = app.warn }, { ui.glyph({ name = "alert-triangle", size = 14, color = "tertiary" }) }))
  end
  return ui.row({ key = "a:" .. app.id, gap = 10, align = "center", paddingH = 4 }, {
    ui.glyph({ name = app.installed and "circle-check" or "package", size = 16, color = app.installed and "primary" or "on_surface_variant" }),
    ui.column({ gap = 2, flexGrow = 1 }, {
      ui.label({ text = app.label, color = "on_surface" }),
      muted(app.description .. (#tags > 0 and ("  ·  " .. table.concat(tags, " · ")) or ""), { fontSize = 12, maxLines = 2 }),
    }),
    ui.row({ gap = 4, align = "center" }, right),
  })
end

local function appsTab()
  if not apps or apps.loading then
    return waiting(tr("apps.loading"))
  end
  if apps.error then
    return failed(apps.error)
  end
  local words = string.lower(trim(query))
  local byCategory, order, shown = {}, {}, 0
  for _, app in ipairs(apps.apps) do
    local match
    if words == "" then
      -- without a search, what's on the machine or about to be
      match = app.installed or app.picked
    else
      match = noctalia.fuzzyScore(words, string.lower(app.label .. " " .. app.id .. " " .. app.description)) ~= nil
    end
    if match then
      if not byCategory[app.category] then
        byCategory[app.category] = {}
        table.insert(order, app.category)
      end
      table.insert(byCategory[app.category], app)
      shown += 1
    end
  end
  table.sort(order)

  local children = {}
  for _, category in ipairs(order) do
    local rows = { ui.label({ text = category, fontSize = 12, color = "primary" }) }
    table.sort(byCategory[category], function(a, b)
      return string.lower(a.label) < string.lower(b.label)
    end)
    for _, app in ipairs(byCategory[category]) do
      table.insert(rows, appRow(app))
    end
    table.insert(children, ui.column({ key = "c:" .. category, gap = 6 }, rows))
  end
  if shown == 0 then
    table.insert(children, muted(tr("apps.none")))
  end
  table.insert(children, ui.row({ gap = 8 }, {
    action(tr("apps.pick"), "apps", "ephemeral apps", "primary"),
  }))
  return ui.column({ gap = 14 }, children)
end

-- the panel ---------------------------------------------------------------------------------

local tabs = {
  { id = "system", glyph = "info-circle" },
  { id = "kept", glyph = "lock" },
  { id = "lost", glyph = "file-x" },
  { id = "apps", glyph = "apps" },
}

local function select(id)
  tab = id
  if id == "lost" and (not lost or lost.error) then
    loadLost()
  elseif id == "apps" and (not apps or apps.error) then
    loadApps()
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

  local top = {
    ui.row({ gap = 10, align = "center" }, {
      ui.glyph({ name = "ghost-2", size = 20, color = "primary" }),
      ui.label({ text = tr("title"), fontSize = 16, fontWeight = "bold", color = "on_surface", flexGrow = 1 }),
      ui.button({ glyph = "x", variant = "ghost", controlSize = "sm", onClick = function()
        panel.close()
      end }),
    }),
    ui.row({ gap = 6 }, tabButtons),
  }
  if tab == "apps" then
    table.insert(top, ui.input({
      key = "search",
      value = query,
      placeholder = tr("apps.search"),
      controlSize = "sm",
      onChange = function(text)
        query = text
        render()
      end,
    }))
  end

  local body
  if tab == "kept" then
    body = keptTab()
  elseif tab == "lost" then
    body = lostTab()
  elseif tab == "apps" then
    body = appsTab()
  else
    body = systemTab()
  end

  table.insert(top, ui.scroll({ key = "body:" .. tab, flexGrow = 1, gap = 12 }, { body }))
  panel.render(ui.column({ flexGrow = 1, gap = 12 }, top))
end

function onOpen(context)
  -- read again at every open: a rebuild or a reboot may have changed all of it
  kept = readKept()
  loadLost()
  loadApps()
  if context and context ~= "" then
    tab = context
  end
  render()
end
