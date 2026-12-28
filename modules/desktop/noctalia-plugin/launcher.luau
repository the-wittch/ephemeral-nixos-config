--!nonstrict
-- "/app firefox" in the launcher: finds an app in the catalog and adds or removes it from
-- apps.json, as the panel's buttons do. The rebuild is still Apply, in the panel or a terminal.

local lib = require("./lib.luau")
local tr = noctalia.tr

local requests = lib.requests()
local list = nil -- the JSON of `ephemeral apps list`, read once per "/app"
local failed = false
local reading = false
local lastQuery = ""

local function subtitle(app)
  local state = lib.appState(app)
  if app.warn and not app.picked then
    return tr("launcher.warned")
  end
  if state == "unknown" then
    state = app.picked and "unknown_picked" or "unknown_unpicked"
  end
  local text = tr("launcher." .. state)
  return list.needs_sudo and text .. ", " .. tr("launcher.in_terminal") or text
end

local function results(text)
  if failed then
    return { { id = "", title = tr("launcher.error"), subtitle = tr("launcher.error_hint"), glyph = "alert-triangle" } }
  elseif not list then
    return { { id = "", title = tr("launcher.loading"), glyph = "loader" } }
  end
  local words = string.lower(lib.trim(text))
  if words == "" then
    return { { id = "", title = tr("launcher.hint"), glyph = "apps" } }
  end
  local out = {}
  for _, app in ipairs(list.apps) do
    local score = noctalia.fuzzyScore(words, string.lower(app.label .. " " .. app.id))
    if score then
      table.insert(out, {
        id = app.id,
        title = app.label,
        subtitle = app.category .. "  ·  " .. subtitle(app),
        glyph = lib.appState(app) == "installed" and "circle-check" or "package",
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
  local current = requests.start("apps")
  reading = true
  failed = false
  lib.read({ "ephemeral", "apps", "list", "--json" }, lib.valid.apps, function(data)
    if not current() then
      return
    end
    reading = false
    list = data
    failed = data == nil
    launcher.setResults(lastQuery, results(lastQuery))
  end)
end

function onQuery(text)
  -- an empty query is a fresh "/app", so read again: a rebuild may have changed the list
  lastQuery = text
  if not reading and (lib.trim(text) == "" or not (list or failed)) then
    read()
  end
  launcher.setResults(text, results(text))
end

function onActivate(id)
  if id == "" then
    if failed then
      read()
      launcher.setQuery(lastQuery)
    end
    return
  end
  local app
  for _, a in ipairs(list and list.apps or {}) do
    if a.id == id then
      app = a
    end
  end
  if not app or not lib.plainId(app.id) then
    return
  end
  local add = not app.picked
  local needsSudo = list.needs_sudo
  -- what was read before this change is out of date, and so is an answer still on its way
  local function outdated()
    requests.forget()
    list, reading = nil, false
  end
  outdated()
  local argv = { "ephemeral", "apps", add and "add" or "remove", app.id }
  -- a warning is shown and agreed to there, by the command itself
  if (add and app.warn) or needsSudo then
    if not noctalia.runInTerminal(lib.terminalLine(argv)) then
      noctalia.notifyError(tr("launcher.failed"), tr("error.terminal"))
    end
    return
  end
  lib.run(argv, function(why)
    outdated()
    if why then
      noctalia.notifyError(tr("launcher.failed"), tr("launcher.failed_hint", { app = app.label }))
    else
      noctalia.notify(tr(add and "launcher.added" or "launcher.removed", { app = app.label }), tr("launcher.apply_hint"))
    end
  end)
end
