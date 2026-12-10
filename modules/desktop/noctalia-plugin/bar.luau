--!nonstrict
-- The snowflake in the bar. It only opens the panel: everything it shows is read when the
-- panel opens, so nothing runs in the background.

local function firstLine(path)
  local text = noctalia.readFile(path)
  if not text then
    return nil
  end
  return string.match(text, "^%s*(.-)%s*$")
end

local release = firstLine("/etc/ephemeral/release")

-- made at build time from the wallpaper, in the bar's text colour
barWidget.setImage("snowflake-bar.png")
if release and release ~= "" then
  barWidget.setTooltip(noctalia.tr("bar.tooltip", { release = release }))
else
  barWidget.setTooltip(noctalia.tr("title"))
end

function onClick()
  noctalia.togglePanel("ephemeral/ephemeral:panel")
end
