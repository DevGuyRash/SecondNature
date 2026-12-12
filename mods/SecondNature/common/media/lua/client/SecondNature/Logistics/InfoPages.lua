-- Settings apply as soon as they are clicked: the rows are the module's own options (Options.groups, the same ones Options >
-- Mods shows), read and written through Data/Settings. Help is short, and about the thing you are trying to do.
local Kit = require "SecondNature/Core/UI/Kit"
local Theme = require "SecondNature/Core/UI/Theme"
local App = require "SecondNature/Logistics/App"
local Help = require "SecondNature/Logistics/Help"
local Options = require "SecondNature/Logistics/Options"

local Settings = { id = "settings", title = "Settings" }
local HelpPage = { id = "help", title = "Help" }

local function playerOf(page) return page.win.playerIndex end

function Settings.build(win, body)
    local page = { win = win, body = body }
    page.list = Kit.rows(body, { id = "logistics.settings", module = "logistics", player = playerOf(page), background = true })
    page.message = Kit.text(body, "", "dim")
    page.snapshot = Kit.button(body, "Write a snapshot to the log", function()
        local path = require("SecondNature/Logistics/UI").snapshot(playerOf(page))
        page.message:set(path and ("Saved in " .. path) or "The log file could not be written.", path and "good" or "bad")
    end, { tone = "ghost", id = "logistics.settings",
        tooltip = "Records your character, nearby containers, labels and settings. Useful when reporting a problem." })
    return page
end

function Settings.refresh(page)
    local rows = {}
    for _, group in ipairs(Options.groups) do
        rows[#rows + 1] = { kind = "head", text = group[1] }
        for _, entry in ipairs(group[2]) do
            local name = entry[1]
            rows[#rows + 1] = { key = name, title = entry[2], wrap = true, lines = entry[4] and { entry[4] }, check = Options.get(name) == true,
                flip = function()
                    local ok = Options.set(name, not Options.get(name))
                    page.message:set(ok and "" or "That setting could not be changed.", ok and "dim" or "bad")
                    Settings.refresh(page)
                end }
        end
    end
    page.list:setRows(rows, true)
end

function Settings.opened(page) Settings.refresh(page) end

function Settings.layout(page)
    local body, m = page.body, Theme.metrics()
    local footer = body.height - m.button
    Kit.place(page.list, 0, 0, body.width, math.max(1, footer - m.gap))
    Kit.place(page.snapshot, body.width - page.snapshot.width, footer)
    Kit.place(page.message, 0, footer + 4, math.max(1, body.width - page.snapshot.width - m.gap), m.smallH)
end

-- Help ---------------------------------------------------------------------

local function render(topic)
    local c = Theme.colors
    local lines = { { { Kit.escape(topic.title), c.text } }, "", { { Kit.escape(topic.summary), c.dim } }, "" }
    for index, step in ipairs(topic.steps or {}) do
        lines[#lines + 1] = { { tostring(index) .. ".", c.accent }, { Kit.escape(step), c.text } }
        lines[#lines + 1] = ""
    end
    if topic.notes then
        lines[#lines + 1] = { { "If something stays put", c.accent } }
        for _, note in ipairs(topic.notes) do lines[#lines + 1] = { { "- " .. Kit.escape(note), c.dim } } end
    end
    -- Titles and steps are written with the line breaks of the text; escapeRich leaves only < and > to the markup.
    return Theme.rich(lines)
end

function HelpPage.build(win, body)
    local page = { win = win, body = body }
    page.list = Kit.rows(body, { id = "logistics.help", module = "logistics", player = playerOf(page), background = true,
        onRun = function(row) HelpPage.choose(page, row.key) end })
    page.text = Kit.rich(body)
    page.try = Kit.button(body, "Set this up", function()
        local app = getSpecificPlayer(playerOf(page)) and App.get(playerOf(page))
        if not app or not page.topic.request then return end
        page.win:go("plan", { request = page.topic.request(app) })
    end, { tone = "primary", id = "logistics.help" })
    return page
end

function HelpPage.choose(page, id)
    page.topic = Help.get(id)
    local rows = {}
    for _, topic in ipairs(Help.topics) do rows[#rows + 1] = { title = topic.title, key = topic.id, current = topic.id == page.topic.id } end
    page.list:setRows(rows, true)
    page.text:set(render(page.topic))
    page.try:setVisible(page.topic.request ~= nil and getSpecificPlayer(playerOf(page)) ~= nil)
    HelpPage.layout(page)
end

function HelpPage.opened(page, context) HelpPage.choose(page, context and context.topic or (page.topic and page.topic.id)) end

function HelpPage.layout(page)
    local body, m = page.body, Theme.metrics()
    local left = math.floor(body.width * 0.28)
    Kit.place(page.list, 0, 0, left, body.height)
    local foot = page.try:isVisible() and (m.button + m.gap) or 0
    Kit.place(page.text, left + m.pad, 0, body.width - left - m.pad, body.height - foot)
    Kit.place(page.try, body.width - page.try.width, body.height - m.button)
    page.text:paginate()
end

return { Settings = Settings, Help = HelpPage }
