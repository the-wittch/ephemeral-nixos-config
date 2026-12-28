--!nonstrict
-- What the panel and the launcher share: reading the commands' JSON, the words that go to a
-- terminal, paths, keep.nix entries and long lists. Nothing here draws anything. What's true of
-- the machine is the commands' to say; this only checks that they said it.

local tr = noctalia.tr

local M = {}

-- Noctalia ends a command after 5 seconds unless told otherwise. A change to the picks can wait 30
-- for another one's lock, and looking through / or at every service can take longer than 5 too.
local timeoutMs = 60000

function M.trim(s)
  return (string.gsub(s or "", "^%s*(.-)%s*$", "%1"))
end

-- a command's own words, fit to show: no escape sequences or control characters, only the last
-- lines, where the error is, and not endlessly long
function M.clean(s)
  s = string.gsub(s or "", "\27%[[%d;?]*%a", "")
  local lines = {}
  for line in string.gmatch(s, "[^\r\n]+") do
    line = M.trim((string.gsub(line, "%c", " ")))
    if line ~= "" then
      table.insert(lines, line)
    end
  end
  local text = table.concat(lines, " ", math.max(1, #lines - 1))
  text = string.gsub(text, "^error: ", "")
  if #text > 300 then
    local cut = 300
    -- not in the middle of a character
    while cut > 0 and string.byte(text, cut + 1) >= 0x80 and string.byte(text, cut + 1) < 0xC0 do
      cut -= 1
    end
    text = string.sub(text, 1, cut) .. "…"
  end
  return text
end

-- whether t is a list with nothing missing in the middle, each entry one that fits. A null in the
-- JSON leaves a hole, where ipairs would stop and hide the rest.
function M.isList(t, fits)
  if type(t) ~= "table" then
    return false
  end
  local n = 0
  for key, value in pairs(t) do
    if type(key) ~= "number" or (fits and not fits(value)) then
      return false
    end
    n += 1
  end
  return n == #t
end

local function isString(v)
  return type(v) == "string"
end

-- Version 1 of each command's JSON, as far as it's used here.
M.valid = {
  apps = function(data)
    return M.isList(data.apps, function(app)
      return type(app) == "table"
        and isString(app.id)
        and isString(app.label)
        and isString(app.category)
        and isString(app.description)
        and type(app.picked) == "boolean"
    end)
  end,
  lost = function(data)
    return M.isList(data.paths, isString)
      and M.isList(data.rebuilt, isString)
      and type(data.total) == "number"
      and type(data.rebuilt_total) == "number"
  end,
  health = function(data)
    return M.isList(data.checks, function(check)
      return type(check) == "table"
        and isString(check.status)
        and isString(check.message)
        and (check.details == nil or M.isList(check.details, isString))
    end)
  end,
  paths = function(data)
    return type(data.backup) == "table"
      and M.isList(data.paths, function(path)
        return type(path) == "table" and isString(path.path) and isString(path.exists) and isString(path.classification)
      end)
      and #data.paths > 0
  end,
}

-- Runs a command that prints JSON, and calls done(data) or done(nil, why). allowExit is the highest
-- exit code that still comes with JSON, as ephemeral doctor's 1 for a failed check.
function M.read(argv, valid, done, allowExit)
  local started = noctalia.runAsync(argv, function(result)
    if result.timedOut then
      done(nil, tr("error.timeout"))
    elseif result.exitCode < 0 or result.exitCode > (allowExit or 0) then
      local why = M.clean(result.stderr)
      done(nil, why ~= "" and why or tr("error.failed"))
    elseif result.stdoutTruncated then
      done(nil, tr("error.too_long"))
    else
      local data = noctalia.json.decode(result.stdout)
      if type(data) == "table" and data.version == 1 and valid(data) then
        done(data)
      else
        done(nil, tr("error.unexpected"))
      end
    end
  end, timeoutMs)
  if not started then
    done(nil, tr("error.start"))
  end
end

-- Runs a command for what it does, and calls done(nil) or done(why).
function M.run(argv, done)
  local started = noctalia.runAsync(argv, function(result)
    if result.timedOut then
      done(tr("error.timeout"))
    elseif result.exitCode ~= 0 then
      local why = M.clean(result.stderr)
      done(why ~= "" and why or tr("error.failed"))
    else
      done(nil)
    end
  end, timeoutMs)
  if not started then
    done(tr("error.start"))
  end
end

-- Which answer counts. A command can't be stopped once it's started, so one that was asked again,
-- or whose panel has closed since, is left to finish and its answer dropped.
function M.requests()
  local latest = {}
  local R = {}
  function R.start(name)
    local token = {}
    latest[name] = token
    return function()
      return latest[name] == token
    end
  end
  function R.forget()
    latest = {}
  end
  return R
end

-- one word for sh, whatever is in it
function M.quote(word)
  return "'" .. string.gsub(word, "'", "'\\''") .. "'"
end

-- Noctalia hands a terminal one line for sh, so every word is quoted, the translated one too. It
-- waits at the end, so the command's last words can be read.
function M.terminalLine(argv)
  local words = {}
  for _, word in ipairs(argv) do
    table.insert(words, M.quote(word))
  end
  return table.concat(words, " ") .. "; printf '\\n%s' " .. M.quote(tr("terminal.close")) .. "; read -r _"
end

-- A path as typed, or nil and why not. Only spaces in front go: at the end they can be part of the
-- name.
function M.path(text)
  local path = string.gsub(text or "", "^%s+", "")
  if path == "" then
    return nil, "path.empty"
  end
  if string.find(path, "%c") then
    return nil, "path.control"
  end
  if path == "~" or string.sub(path, 1, 2) == "~/" then
    path = noctalia.expandPath(path)
  end
  if string.sub(path, 1, 1) ~= "/" then
    return nil, "path.relative"
  end
  if #path > 4096 then
    return nil, "path.long"
  end
  return path
end

-- whether an answer is for another path than the one asked, by a link on the way or a ..
function M.leadsElsewhere(asked, path)
  return path ~= asked and path ~= string.match(asked, "^(.-)/*$")
end

function M.parentOf(path)
  return string.match(path, "^(.+)/[^/]+$") or "/"
end

-- the folder a path is listed under: three levels down at most, so /var/lib/fwupd/a/b and
-- /var/lib/fwupd/c go together, and /etc/foo.conf goes under /etc
function M.groupOf(path)
  return string.match(path, "^(/[^/]+/[^/]+/[^/]+)/") or M.parentOf(path)
end

-- folders of many programs, which no keep.nix entry should take in one go
local shared = {
  ["/var/lib"] = true,
  ["/var/lib/private"] = true,
  ["/var/lib/systemd"] = true,
  ["/var/cache"] = true,
  ["/etc/systemd"] = true,
}

function M.tooBroad(path)
  return shared[path] == true or string.match(path, "^/[^/]*$") ~= nil
end

local function nixString(s)
  s = string.gsub(s, "\\", "\\\\")
  s = string.gsub(s, "\"", "\\\"")
  s = string.gsub(s, "%${", "\\${")
  return "\"" .. s .. "\""
end

-- Why a path gets no keep.nix entry, or nil when it can have one. facts is the path's part of
-- `ephemeral persistence export`.
function M.keepRefusal(facts)
  if facts.exists == "no" then
    return "keep.gone"
  elseif facts.exists ~= "yes" then
    return "keep.unreadable"
  elseif facts.type == "link" then
    return "keep.link"
  elseif facts.type ~= "directory" and facts.type ~= "file" then
    return "keep.special"
  elseif facts.classification == "persistent" or facts.classification == "unverified" then
    return "keep.already"
  elseif facts.classification == "unknown" then
    return "keep.unknown"
  elseif string.find(facts.path, "[%c'\\%%]") then
    -- NixOS writes the path into a tmpfiles rule as it is, between single quotes
    return "keep.name"
  elseif string.sub(facts.path, 1, 17) == "/var/lib/private/" then
    return "keep.private"
  elseif M.tooBroad(facts.path) then
    return "keep.broad"
  elseif facts.classification == "mixed" then
    -- the reset copies what's there only to a place /persist has nothing in yet
    return "keep.mixed"
  end
  -- a user or group that's gone shows as its number, which the module doesn't take
  for _, name in ipairs({ facts.owner or "", facts.group or "" }) do
    if name == "" or string.match(name, "^%d+$") then
      return "keep.owner"
    end
  end
  if not string.match(facts.mode or "", "^[0-7]+$") then
    return "keep.unreadable"
  end
  return nil
end

-- The entry for keep.nix, with the owner and mode the path has now: preservation sets them at
-- every boot, and root and 0755 would break a folder a service owns.
function M.keepEntry(facts)
  local folder = facts.type == "directory"
  if facts.owner == "root" and facts.group == "root" and facts.mode == (folder and "755" or "644") then
    return nixString(facts.path)
  end
  return table.concat({
    "{",
    "  " .. (folder and "directory" or "file") .. " = " .. nixString(facts.path) .. ";",
    "  user = " .. nixString(facts.owner) .. ";",
    "  group = " .. nixString(facts.group) .. ";",
    "  mode = \"" .. string.rep("0", 4 - #facts.mode) .. facts.mode .. "\";",
    "}",
  }, "\n")
end

-- An app's state as `ephemeral apps list` has it: installed, available, add, remove, download (in
-- the system, but the Flatpak isn't there) or unknown. A word this doesn't know says nothing
-- about the app, so it's unknown too.
local appStates = { installed = true, available = true, add = true, remove = true, download = true, unknown = true }

function M.appState(app)
  return appStates[app.state] and app.state or "unknown"
end

-- waiting for a rebuild
function M.isPending(app)
  local state = M.appState(app)
  return state == "add" or state == "remove" or state == "download"
end

-- on this machine now, or as good as: a pick nobody can check is listed with them, marked unknown
function M.isInstalled(app)
  local state = M.appState(app)
  return state == "installed" or state == "remove" or (state == "unknown" and app.picked)
end

-- ids are the catalog's; anything else isn't one
function M.plainId(id)
  return string.match(id, "^[%w][%w%._%+%-]*$") ~= nil
end

-- The checks sorted by what they ask of whoever reads them. Only "ok" is a pass; a status this
-- doesn't know is shown as one.
function M.sortChecks(checks)
  local sorted = { passed = 0, failure = {}, warning = {}, unknown = {}, waiting = {} }
  for _, check in ipairs(checks) do
    if check.status == "ok" then
      sorted.passed += 1
    elseif check.waiting == true and check.status == "warning" then
      table.insert(sorted.waiting, check)
    elseif check.status == "failure" or check.status == "warning" then
      table.insert(sorted[check.status], check)
    else
      table.insert(sorted.unknown, check)
    end
  end
  return sorted
end

-- At most max rows of groups that fold, headings included, and how many rows are left out. groups
-- are { name, items }; a heading whose rows wouldn't fit is left out with them.
function M.window(groups, isOpen, max)
  local rows, hidden = {}, 0
  for _, group in ipairs(groups) do
    local open = isOpen(group)
    local wanted = 1 + (open and #group.items or 0)
    if #rows + math.min(wanted, 2) > max then
      hidden += wanted
    else
      table.insert(rows, { group = group, open = open })
      if open then
        local room = max - #rows
        for i = 1, math.min(#group.items, room) do
          table.insert(rows, { group = group, item = group.items[i] })
        end
        hidden += math.max(0, #group.items - room)
      end
    end
  end
  return rows, hidden
end

-- puts items into { name, items } by what name(item) says, sorted by name
function M.groupBy(items, name)
  local byName, groups = {}, {}
  for _, item in ipairs(items) do
    local key = name(item)
    if not byName[key] then
      byName[key] = { name = key, items = {} }
      table.insert(groups, byName[key])
    end
    table.insert(byName[key].items, item)
  end
  table.sort(groups, function(a, b)
    return a.name < b.name
  end)
  return groups
end

-- 2026-12-27T14:05:09-05:00 as 14:05 when that's today, and with its date when it isn't
function M.when(iso)
  local day, time = string.match(iso or "", "^(%d+%-%d+%-%d+)T(%d+:%d+)")
  if not day then
    return "?"
  end
  return day == os.date("%Y-%m-%d") and time or day .. " " .. time
end

return M
