--!nonstrict
-- The Ephemeral panel. What's kept comes from /etc/ephemeral/kept.json, the rest from the
-- ephemeral commands, which own every rule about the machine. Picking an app only edits apps.json
-- through `ephemeral apps`; anything that rebuilds opens in a terminal, where the password prompt
-- and the build can be seen.

local tr = noctalia.tr

local tab = "system"
local kept = nil -- { groups = { { name, paths } }, count }
local lost = nil -- nil until read; then { loading } or the JSON, or { error }
local apps = nil
local query = ""
local busy = {} -- app ids being added or removed
local confirming = nil -- the app whose warning is showing, before it's added
local appsError = nil -- the last add or remove that failed
local restorePath = "" -- what to bring back from a snapshot
local openFolders = {} -- the Wiped folders opened to show their files
local showRebuilt = false -- the Wiped files the system makes again anyway, shown too
local keeping = nil -- the Wiped path whose keep.nix entry is showing
local keepFolder = false -- the entry for its folder rather than the path itself
local owners = {} -- stat of each path an entry was asked for
local backup = nil -- the scheduled backup's state, from ephemeral persistence export
local health = nil -- ephemeral-doctor --json: nil until read; then { loading } or the JSON, or { error }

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

-- allowExit: the highest exit code that still comes with JSON, as ephemeral-doctor's 1 for a
-- failed check
local function readJson(argv, done, allowExit)
  local ok = noctalia.runAsync(argv, function(result)
    if result.exitCode < 0 or result.exitCode > (allowExit or 0) then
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

local function loadHealth()
  health = { loading = true }
  readJson({ "ephemeral-doctor", "--json", "--offline" }, function(data)
    health = data
    render()
  end, 1)
end

local function loadApps(keep)
  if not (keep and apps and apps.apps) then
    apps = { loading = true }
  end
  readJson({ "ephemeral", "apps", "list", "--json" }, function(data)
    apps = data
    render()
  end)
end

-- ids go into a shell command in the terminal, so only the catalog's plain ones
local function plainId(id)
  return string.match(id, "^[%w][%w%._%+%-]*$") ~= nil
end

-- Edits apps.json and nothing else; Apply does the rebuild. Where the installer left the flake to
-- root it needs sudo, which can't ask for a password here, so that goes to a terminal.
local function change(app, add, yes)
  local argv = { "ephemeral", "apps", add and "add" or "remove" }
  if yes then
    table.insert(argv, "--yes")
  end
  table.insert(argv, app.id)
  busy[app.id] = true
  appsError = nil
  local started = noctalia.runAsync(argv, function(result)
    busy[app.id] = nil
    if result.exitCode ~= 0 then
      local err = trim(result.stderr)
      if string.find(err, "sudo", 1, true) and plainId(app.id) then
        inTerminal(table.concat(argv, " "))
        return
      end
      appsError = err ~= "" and err or tr("error.failed")
    end
    loadApps(true)
  end)
  if not started then
    busy[app.id] = nil
    appsError = tr("error.failed")
  end
  render()
end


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

local function failed(err, key)
  return ui.row({ gap = 8, align = "center" }, {
    ui.glyph({ name = "alert-triangle", size = 14, color = "error" }),
    muted(tr(key or "error.prefix", { error = err }), { color = "error" }),
  })
end


-- What the system makes again by itself or that's only of use this boot: caches, crash dumps,
-- systemd's message catalogue, login records, the boot splash's timings, and the files NixOS
-- writes into /etc at every boot and rebuild. Folded away, so what might be worth keeping isn't
-- lost among them, and with no Keep…: keeping one of NixOS's own breaks the next rebuild.
local rebuiltPrefixes = {
  "/var/cache/",
  "/var/lib/systemd/coredump/",
  "/var/lib/systemd/catalog/",
  "/var/lib/lastlog/",
  "/var/lib/plymouth/",
}
local rebuiltFiles = {}
for _, path in ipairs({
  "/var/lib/logrotate.status",
  "/etc/passwd",
  "/etc/group",
  "/etc/shadow",
  "/etc/subuid",
  "/etc/subgid",
  "/etc/sudoers",
  "/etc/NIXOS",
  "/etc/.clean",
  "/etc/.updated",
  "/var/.updated",
  "/etc/wpa_supplicant/imperative.conf",
}) do
  rebuiltFiles[path] = true
end

local function isRebuilt(path)
  if rebuiltFiles[path] then
    return true
  end
  for _, prefix in ipairs(rebuiltPrefixes) do
    if string.sub(path, 1, #prefix) == prefix then
      return true
    end
  end
  return false
end

local function worthLooking(paths)
  local n = 0
  for _, path in ipairs(paths) do
    if not isRebuilt(path) then
      n += 1
    end
  end
  return n
end

-- the folder a path is listed under: three levels down at most, so /var/lib/fwupd/a/b and
-- /var/lib/fwupd/c go together, and /etc/foo.conf goes under /etc
local function groupOf(path)
  local parts = {}
  for part in string.gmatch(path, "[^/]+") do
    table.insert(parts, part)
  end
  local depth = math.min(3, #parts - 1)
  if depth < 1 then
    return "/"
  end
  return "/" .. table.concat(parts, "/", 1, depth)
end

-- for the shell: one quoted word, with a leading ~ left outside the quotes so it still means home
local function shellPath(path)
  local home, rest = "", path
  if rest == "~" or string.sub(rest, 1, 2) == "~/" then
    home, rest = "\"$HOME\"", string.sub(rest, 2)
  end
  if rest == "" then
    return home
  end
  return home .. "'" .. string.gsub(rest, "'", "'\\''") .. "'"
end

-- The snapshots are root's alone, since old ones hold old password hashes and keys, so the panel
-- can't list them; the restore asks for sudo and offers them in a terminal.
local function when(epoch)
  if os.date("%Y-%m-%d", epoch) == os.date("%Y-%m-%d") then
    return os.date("%H:%M", epoch)
  end
  return os.date("%d %b %H:%M", epoch)
end

-- From the snapshot-dates service, which can read the snapshots' dates. They're hourly, so three
-- hours without one means they've stopped; not in the first hour after a boot, before snapper has
-- caught up with the time the machine was off.
local function snapshotStatus()
  local raw = noctalia.readFile("/run/ephemeral-snapshots/snapshots.json")
  local data = raw and noctalia.json.decode(raw)
  if not data or type(data.last) ~= "number" then
    return nil
  end
  local now = os.time()
  local stale = now - data.last > 3 * 3600 and now - (data.booted or 0) > 3600
  if not stale then
    if data.last == 0 then
      return muted(tr("snapshots.first"))
    end
    return muted(tr("snapshots.last", { when = when(data.last), count = data.count }))
  end
  return ui.column({ gap = 8 }, {
    ui.row({ gap = 8, align = "start" }, {
      ui.glyph({ name = "alert-triangle", size = 14, color = "error" }),
      ui.label({
        text = data.last == 0 and tr("snapshots.none") or tr("snapshots.stale", { when = when(data.last) }),
        color = "error",
        maxLines = 4,
        flexGrow = 1,
      }),
    }),
    ui.row({ gap = 8 }, { action(tr("system.doctor"), "stethoscope", "ephemeral doctor") }),
  })
end

local function snapshotsSection()
  local function restore()
    local path = trim(restorePath)
    if path ~= "" then
      inTerminal("ephemeral snapshot restore " .. shellPath(path))
    end
  end
  local parts = { ui.label({ text = tr("snapshots.title"), fontSize = 12, color = "primary" }) }
  local status = snapshotStatus()
  if status then
    table.insert(parts, status)
  end
  table.insert(parts, muted(tr("snapshots.explain"), { maxLines = 4 }))
  table.insert(parts, ui.row({ gap = 8, align = "center" }, {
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
    ui.button({ text = tr("snapshots.restore"), glyph = "arrow-back-up", variant = "secondary", controlSize = "sm", onClick = restore }),
  }))
  return ui.column({ gap = 10 }, parts)
end

-- ephemeral doctor's checks, as the user: what isn't right, each with its hint, and a word when
-- the ones that need root were left out. Running it fixes nothing; the hints say how.
local healthGlyphs = { warning = { "alert-triangle", "tertiary" }, failure = { "alert-triangle", "error" } }

local function healthSection()
  local parts = { ui.label({ text = tr("health.title"), fontSize = 12, color = "primary" }) }
  if not health or health.loading then
    table.insert(parts, waiting(tr("health.loading")))
    return ui.column({ gap = 10 }, parts)
  end
  if health.error or not health.checks then
    table.insert(parts, failed(health.error or tr("error.failed")))
    return ui.column({ gap = 10 }, parts)
  end
  local rows, passed = {}, 0
  for i, check in ipairs(health.checks) do
    local look = healthGlyphs[check.status]
    if not look then
      passed += 1
    else
      local text = { ui.label({ text = check.message, color = "on_surface", maxLines = 4 }) }
      for _, line in ipairs(check.details or {}) do
        table.insert(text, muted(line, { fontSize = 12, maxLines = 2 }))
      end
      if check.hint then
        table.insert(text, muted(check.hint, { fontSize = 12, maxLines = 6 }))
      end
      table.insert(rows, ui.row({ key = "h:" .. i, gap = 8, align = "start" }, {
        ui.glyph({ name = look[1], size = 14, color = look[2] }),
        ui.column({ gap = 2, flexGrow = 1 }, text),
      }))
    end
  end
  if #rows == 0 then
    table.insert(parts, ui.row({ gap = 8, align = "center" }, {
      ui.glyph({ name = "circle-check", size = 14, color = "primary" }),
      muted(tr("health.all_ok", { count = passed }), { flexGrow = 1 }),
    }))
  else
    table.insert(parts, ui.column({ gap = 8 }, rows))
    table.insert(parts, muted(tr("health.passed", { count = passed })))
  end
  if health.complete == false then
    table.insert(parts, ui.row({ gap = 8, align = "center" }, {
      ui.glyph({ name = "lock", size = 14, color = "tertiary" }),
      muted(tr("health.incomplete"), { flexGrow = 1 }),
    }))
  end
  table.insert(parts, ui.row({ gap = 8 }, {
    ui.button({ text = tr("health.refresh"), glyph = "refresh", variant = "secondary", controlSize = "sm", onClick = function()
      loadHealth()
      render()
    end }),
    action(tr("health.all"), "stethoscope", "sudo ephemeral doctor"),
  }))
  return ui.column({ gap = 10 }, parts)
end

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
    table.insert(rows, fact("file-x", tr("system.lost"), tostring(worthLooking(lost.paths)), "lost"))
  end
  if backup then
    local value
    if not backup.configured then
      value = tr("system.backup_none")
    elseif backup.last_result and backup.last_result ~= "success" then
      value = tr("system.backup_failed", { result = backup.last_result })
    elseif backup.last_success then
      value = string.gsub(backup.last_success, "T(%d+:%d+).*$", " %1")
    else
      value = tr("system.backup_never")
    end
    table.insert(rows, fact("database", tr("system.backup"), value, "backup"))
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
    healthSection(),
    ui.separator({}),
    muted(tr("system.explain")),
    ui.column({ gap = 8, align = "start" }, {
      action(tr("system.update"), "refresh", "ephemeral update", "primary"),
      action(tr("system.list"), "history", "ephemeral update --list"),
    }),
    ui.separator({}),
    snapshotsSection(),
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

-- keep.nix is Nix, so the path goes in as a Nix string
local function nixString(s)
  s = string.gsub(s, "\\", "\\\\")
  s = string.gsub(s, "\"", "\\\"")
  s = string.gsub(s, "%${", "\\${")
  return "\"" .. s .. "\""
end

local function parentOf(path)
  return string.match(path, "^(.+)/[^/]+$") or "/"
end

-- The entry for keep.nix, with the owner and mode the path has now: preservation sets them at
-- every boot, and root and 0755 would break a folder a service owns.
local function keepEntry(target, info)
  local folder = info.kind == "directory"
  local plain = info.user == "root" and info.group == "root" and info.mode == (folder and "755" or "644")
  if plain then
    return nixString(target)
  end
  return table.concat({
    "{",
    "  " .. (folder and "directory" or "file") .. " = " .. nixString(target) .. ";",
    "  user = " .. nixString(info.user) .. ";",
    "  group = " .. nixString(info.group) .. ";",
    "  mode = \"" .. string.format("%04d", tonumber(info.mode) or 0) .. "\";",
    "}",
  }, "\n")
end

local function readOwner(target)
  owners[target] = { loading = true }
  local started = noctalia.runAsync({ "stat", "-c", "%U\t%G\t%a\t%F", "--", target }, function(result)
    local user, group, mode, kind = string.match(result.stdout or "", "^([^\t]+)\t([^\t]+)\t(%d+)\t([^\n]+)")
    if result.exitCode ~= 0 or not user then
      owners[target] = { error = trim(result.stderr) ~= "" and trim(result.stderr) or tr("error.failed") }
    else
      owners[target] = { user = user, group = group, mode = mode, kind = kind == "directory" and "directory" or "file" }
    end
    render()
  end)
  if not started then
    owners[target] = { error = tr("error.failed") }
  end
end

-- folders that hold the whole system, which no keep.nix entry should take in one go
local tooBroad = { ["/"] = true, ["/etc"] = true, ["/var"] = true, ["/var/lib"] = true, ["/usr"] = true, ["/opt"] = true, ["/srv"] = true, ["/root"] = true }

local function lostRow(path)
  local open = keeping == path and not isRebuilt(path)
  local cells = {
    ui.glyph({ name = "file", size = 14, color = "on_surface_variant" }),
    ui.label({ text = path, color = "on_surface", maxLines = 2, flexGrow = 1 }),
  }
  if isRebuilt(path) then
    return ui.column({ key = "l:" .. path, paddingH = 4 }, { ui.row({ gap = 8, align = "center" }, cells) })
  end
  table.insert(cells, ui.button({ text = open and tr("lost.keep_close") or tr("lost.keep"), variant = "ghost", controlSize = "sm", onClick = function()
    if open then
      keeping = nil
    else
      keeping, keepFolder = path, false
      if not owners[path] then
        readOwner(path)
      end
    end
    render()
  end }))
  local row = ui.row({ gap = 8, align = "center" }, cells)
  if not open then
    return ui.column({ key = "l:" .. path, paddingH = 4 }, { row })
  end

  local target = keepFolder and parentOf(path) or path
  local info = owners[target]
  local body
  if not info or info.loading then
    body = waiting(tr("lost.keep_reading"))
  elseif info.error then
    body = failed(info.error)
  else
    local entry = keepEntry(target, info)
    body = ui.column({ gap = 8 }, {
      muted(tr(info.kind == "directory" and "lost.keep_explain_dir" or "lost.keep_explain_file"), { maxLines = 5 }),
      ui.column({ fill = "surface_container", radius = 6, padding = 8 }, {
        ui.label({ text = entry, color = "on_surface", maxLines = 8 }),
      }),
      ui.row({ gap = 8 }, {
        ui.button({ text = tr("lost.keep_copy"), glyph = "copy", variant = "secondary", controlSize = "sm", onClick = function()
          noctalia.copyToClipboard(entry, "text/plain")
        end }),
      }),
    })
  end
  local parts = { row }
  if not tooBroad[parentOf(path)] then
    table.insert(parts, ui.row({ gap = 6 }, {
      ui.button({ text = tr("lost.keep_this"), variant = keepFolder and "ghost" or "secondary", selected = not keepFolder, controlSize = "sm", onClick = function()
        keepFolder = false
        render()
      end }),
      ui.button({ text = tr("lost.keep_folder", { folder = parentOf(path) }), variant = keepFolder and "secondary" or "ghost", selected = keepFolder, controlSize = "sm", onClick = function()
        keepFolder = true
        if not owners[parentOf(path)] then
          readOwner(parentOf(path))
        end
        render()
      end }),
    }))
  end
  table.insert(parts, body)
  return ui.column({ key = "l:" .. path, gap = 8, paddingH = 4 }, parts)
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
  -- reading it takes root, so it opens in a terminal
  if health and health.previous_root_until then
    table.insert(children, ui.column({ gap = 6 }, {
      ui.row({ gap = 8, align = "start" }, {
        ui.glyph({ name = "history", size = 14, color = "primary" }),
        muted(tr("lost.previous", { ["until"] = string.gsub(health.previous_root_until, "T(%d+:%d+).*$", " %1") }), { maxLines = 4, flexGrow = 1 }),
      }),
      ui.row({ gap = 8 }, { action(tr("lost.previous_list"), "history", "sudo ephemeral doctor previous") }),
    }))
  end
  if #lost.paths == 0 then
    table.insert(children, muted(tr("lost.none")))
  end

  local groups, order, rebuilt = {}, {}, 0
  for _, path in ipairs(lost.paths) do
    if isRebuilt(path) then
      rebuilt += 1
    end
    if showRebuilt or not isRebuilt(path) then
      local folder = groupOf(path)
      if not groups[folder] then
        groups[folder] = {}
        table.insert(order, folder)
      end
      table.insert(groups[folder], path)
    end
  end
  table.sort(order)

  local rows, shown = {}, 0
  for _, folder in ipairs(order) do
    local paths = groups[folder]
    local open = openFolders[folder] or #order == 1
    table.insert(rows, ui.button({
      key = "g:" .. folder,
      text = tr("lost.folder", { folder = folder, count = #paths }),
      glyph = open and "chevron-down" or "chevron-right",
      variant = "ghost",
      contentAlign = "start",
      controlSize = "sm",
      onClick = function()
        openFolders[folder] = not open
        render()
      end,
    }))
    if open then
      table.sort(paths)
      for _, path in ipairs(paths) do
        if shown >= maxRows then
          break
        end
        shown += 1
        table.insert(rows, ui.column({ key = "p:" .. path, paddingH = 16 }, { lostRow(path) }))
      end
    end
  end
  if shown >= maxRows then
    table.insert(rows, muted(tr("lost.more_shown", { count = maxRows })))
  end
  table.insert(children, ui.column({ gap = 4 }, rows))
  if rebuilt > 0 then
    table.insert(children, ui.row({ gap = 8, align = "center" }, {
      ui.glyph({ name = "recycle", size = 14, color = "on_surface_variant" }),
      muted(tr(showRebuilt and "lost.rebuilt_shown" or "lost.rebuilt_hidden", { count = rebuilt }), { flexGrow = 1 }),
      ui.button({ text = showRebuilt and tr("lost.rebuilt_hide") or tr("lost.rebuilt_show"), variant = "ghost", controlSize = "sm", onClick = function()
        showRebuilt = not showRebuilt
        render()
      end }),
    }))
  end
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
  if busy[app.id] then
    table.insert(right, ui.glyph({ name = "loader", size = 14, color = "on_surface_variant" }))
  elseif confirming ~= app.id then
    table.insert(right, ui.button({
      text = app.picked and tr("apps.remove") or tr("apps.add"),
      glyph = app.picked and "minus" or "plus",
      variant = "ghost",
      controlSize = "sm",
      onClick = function()
        if not app.picked and app.warn then
          confirming = app.id
          render()
        else
          change(app, not app.picked, false)
        end
      end,
    }))
  end
  local row = ui.row({ gap = 10, align = "center" }, {
    ui.glyph({ name = app.installed and "circle-check" or "package", size = 16, color = app.installed and "primary" or "on_surface_variant" }),
    ui.column({ gap = 2, flexGrow = 1 }, {
      ui.label({ text = app.label, color = "on_surface" }),
      muted(app.description .. (#tags > 0 and ("  ·  " .. table.concat(tags, " · ")) or ""), { fontSize = 12, maxLines = 2 }),
    }),
    ui.row({ gap = 4, align = "center" }, right),
  })
  if confirming ~= app.id then
    return ui.column({ key = "a:" .. app.id, paddingH = 4 }, { row })
  end
  -- the same warning the picker shows, read before it's added
  return ui.column({ key = "a:" .. app.id, gap = 8, paddingH = 4 }, {
    row,
    ui.row({ gap = 8, align = "start" }, {
      ui.glyph({ name = "alert-triangle", size = 14, color = "tertiary" }),
      ui.label({ text = app.warn, color = "on_surface", maxLines = 6, flexGrow = 1 }),
    }),
    ui.row({ gap = 8 }, {
      ui.button({ text = tr("apps.add_anyway"), glyph = "plus", variant = "secondary", controlSize = "sm", onClick = function()
        confirming = nil
        change(app, true, true)
      end }),
      ui.button({ text = tr("apps.cancel"), variant = "ghost", controlSize = "sm", onClick = function()
        confirming = nil
        render()
      end }),
    }),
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
  local byCategory, order, shown, pending = {}, {}, 0, 0
  for _, app in ipairs(apps.apps) do
    if app.picked ~= (app.installed == true) then
      pending += 1
    end
    local match
    if words == "" then
      -- without a search, what's on the machine or about to be, and what's about to go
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
  if appsError then
    table.insert(children, failed(appsError, "apps.failed"))
  end
  if pending > 0 then
    table.insert(children, ui.row({ gap = 10, align = "center" }, {
      muted(tr("apps.pending", { count = pending }), { flexGrow = 1 }),
      action(tr("apps.apply"), "player-play", "ephemeral apps apply", "primary"),
    }))
  end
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
    action(tr("apps.pick"), "apps", "ephemeral apps"),
  }))
  return ui.column({ gap = 14 }, children)
end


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
      ui.image({ path = "snowflake-panel.png", width = 20, height = 20 }),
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
  loadHealth()
  loadApps()
  readJson({ "ephemeral", "persistence", "export", "/etc/ephemeral" }, function(data)
    backup = data.backup
    render()
  end)
  if context and context ~= "" then
    tab = context
  end
  render()
end
