--!nonstrict
-- "/app firefox" in the launcher: finds an app in the catalog and adds or removes it from
-- apps.json, as the panel's buttons do. The rebuild is still Apply, in the panel or a terminal.

local tr = noctalia.tr

local apps = nil -- the list from `ephemeral apps list --json`, read once per launcher session
local reading = false
local lastQuery = ""

local function trim(s)
  return (string.gsub(s or "", "^%s*(.-)%s*$", "%1"))
end

local function plainId(id)
  return string.match(id, "^[%w][%w%._%+%-]*$") ~= nil
end

local function inTerminal(command)
  noctalia.runInTerminal(command .. "; printf '\\n%s' " .. "'" .. tr("terminal.close") .. "'; read -r _")
end

local function state(app)
  if app.warn and not app.picked then
    return "warned"
  elseif app.picked and app.installed then
    return "installed"
  elseif app.installed then
    return "leaving"
  elseif app.picked then
    return "pending"
  end
  return "available"
end

local function results(text)
  if not apps then
    return { { id = "", title = tr("launcher.loading"), glyph = "loader" } }
  end
  local words = string.lower(trim(text))
  if words == "" then
    return { { id = "", title = tr("launcher.hint"), glyph = "apps" } }
  end
  local out = {}
  for _, app in ipairs(apps) do
    local score = noctalia.fuzzyScore(words, string.lower(app.label .. " " .. app.id))
    if score then
      table.insert(out, {
        id = app.id,
        title = app.label,
        subtitle = app.category .. "  ·  " .. tr("launcher." .. state(app)),
        glyph = app.installed and "circle-check" or "package",
        score = score,
      })
    end
  end
  if #out == 0 then
    return { { id = "", title = tr("launcher.none"), glyph = "search" } }
  end
  return out
end

local function read()
  if reading then
    return
  end
  reading = true
  noctalia.runAsync({ "ephemeral", "apps", "list", "--json" }, function(result)
    reading = false
    local data = result.exitCode == 0 and noctalia.json.decode(result.stdout)
    apps = data and data.apps or {}
    launcher.setResults(lastQuery, results(lastQuery))
  end)
end

function onQuery(text)
  lastQuery = text
  -- an empty query is a fresh "/app", so read again: a rebuild may have changed the list
  if not apps or trim(text) == "" then
    read()
  end
  launcher.setResults(text, results(text))
end

function onActivate(id)
  if id == "" or not apps then
    return
  end
  local app
  for _, a in ipairs(apps) do
    if a.id == id then
      app = a
    end
  end
  if not app or not plainId(app.id) then
    return
  end
  local add = not app.picked
  if add and app.warn then
    -- the command prints the warning and stops; adding it anyway is a choice made after reading it
    inTerminal("ephemeral apps add " .. app.id .. " || { printf '\\nAdd it anyway? [y/N] '; read -r a; "
      .. "case $a in [yY]*) ephemeral apps add --yes " .. app.id .. " && echo 'Apply it with: ephemeral apps apply' ;; esac; }")
    return
  end
  local argv = { "ephemeral", "apps", add and "add" or "remove", app.id }
  noctalia.runAsync(argv, function(result)
    apps = nil
    if result.exitCode == 0 then
      noctalia.notify(tr(add and "launcher.added" or "launcher.removed", { app = app.label }), tr("launcher.apply_hint"))
    elseif string.find(result.stderr or "", "sudo", 1, true) then
      inTerminal(table.concat(argv, " "))
    else
      noctalia.notifyError(tr("launcher.failed"), trim(result.stderr))
    end
  end)
end
