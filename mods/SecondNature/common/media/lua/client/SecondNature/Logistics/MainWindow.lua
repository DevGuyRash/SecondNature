-- One window, one rail, one thing per page: Kit.window with its tabs as a vertical rail. A page is
-- { id, title, build(host, body) -> page, opened(page, context), layout(page), tick(page)? }; `host` (what a page calls
-- `page.win`) is the one thing a page may ask of the window: `playerIndex`, `window`, `closed`, `go`, `pick`, `close`,
-- `setVisible`, `bringToTop`. Where the window was left is kept per player number (Data/Schema, `logistics/window-<n>`).
local Kit = require "SecondNature/Core/UI/Kit"
local Theme = require "SecondNature/Core/UI/Theme"
local Schema = require "SecondNature/Core/Data/Schema"
local Log = require "SecondNature/Core/Runtime/Log"
local Picker = require "SecondNature/Logistics/Picker"
local Lists = require "SecondNature/Logistics/ListPages"
local Info = require "SecondNature/Logistics/InfoPages"
require "ISUI/ISPanel"

local Main = { open = {} }
local pages = { require "SecondNature/Logistics/PlanPage", Lists.Loot, Lists.Categories, Lists.Storage, Info.Settings, Info.Help }

local Host = {}
Host.__index = Host

local SPEC = { version = 1, steps = {} }
local function pathOf(playerIndex) return "logistics/window-" .. tostring(playerIndex) end

local function geometryOf(playerIndex)
    return {
        load = function()
            local value = Schema.load(pathOf(playerIndex), SPEC)
            return type(value) == "table" and value or nil
        end,
        save = function(_, g) Schema.save(pathOf(playerIndex), g, SPEC) end,
    }
end

-- The local player the window belongs to, or nil while there is no game (the window is also opened from the main menu).
local function owner(playerIndex)
    return getSpecificPlayer(playerIndex) and playerIndex or nil
end

local function definitionOf(id)
    for _, definition in ipairs(pages) do if definition.id == id then return definition end end
end

function Main.show(playerIndex, pageId, context)
    if playerIndex == nil then return nil end
    local host = Main.open[playerIndex]
    if host then
        host.window:setVisible(true)
        host.window:bringToTop()
        host:go(pageId or host.current, context)
        return host
    end
    host = setmetatable({ playerIndex = playerIndex, pages = {} }, Host)
    local tabs = {}
    for _, definition in ipairs(pages) do tabs[#tabs + 1] = { id = definition.id, title = definition.title } end
    host.window = Kit.window({ id = "logistics.main", title = "Logistics", width = 780, height = 540, minWidth = 640, minHeight = 400,
        tabs = tabs, current = pageId or "plan", tabsPosition = "left", player = owner(playerIndex), closeOnDeath = owner(playerIndex) ~= nil, geometry = geometryOf(playerIndex),
        build = function(window)
            host.window = window
            host:go(pageId or "plan", context)
        end,
        layout = function() host:layout() end,
        update = function() host:tick() end,
        onTab = function(id) host:go(id) end,
        onClose = function() host:onClosed() end })
    Main.open[playerIndex] = host
    host.window:show()
    return host
end

-- Shows a page (building it the first time) and tells it what the caller has for it.
function Host:go(id, context)
    local definition = definitionOf(id)
    if not definition then return end
    Kit.unfocus(self.window)
    for key, page in pairs(self.pages) do page.body:setVisible(key == id) end
    self.current = id
    local page = self.pages[id]
    if not page then
        local body = ISPanel:new(0, 0, 10, 10)
        body:initialise()
        body.background, body.border = false, false
        self.window.body:addChild(body)
        page = definition.build(self, body)
        page.screen = definition
        self.pages[id] = page
    end
    if self.window.tabs then self.window.tabs.current = id end
    -- The controller works in the page's main list: A runs a row, the bumpers change page, B closes.
    self.window:setList(page.list or (page.picker and page.picker.list) or page.rows)
    self:layout()
    definition.opened(page, context)
    self:layout()
end

function Host:layout()
    local page = self.pages[self.current]
    local body = self.window.body
    if not page or not body then return end
    local m = Theme.metrics()
    Kit.place(page.body, m.pad, 4, math.max(1, body.width - 2 * m.pad), math.max(1, body.height - 4 - m.gap))
    page.screen.layout(page)
end

function Host:tick()
    local page = self.pages[self.current]
    if page and page.screen.tick then page.screen.tick(page) end
end

function Host:isVisible() return self.window:isVisible() end
function Host:attended() return self.window:attended() end
function Host:setVisible(on) self.window:setVisible(on) end
function Host:bringToTop() self.window:bringToTop() end

function Host:onClosed()
    self.closed = true
    if self.picking then self.picking:close() end
    for _, page in pairs(self.pages) do
        if page.screen and page.screen.closed then Log.guard("logistics.window.closed", page.screen.closed, page) end
    end
    if Main.open[self.playerIndex] == self then Main.open[self.playerIndex] = nil end
end

function Host:close() self.window:close() end

-- A small "choose several" window over the current page: `done(selection)` gets the chosen ids and types.
function Host:pick(title, filter, done)
    local selection = { ids = {}, types = {} }
    for _, id in ipairs(filter.ids or {}) do selection.ids[#selection.ids + 1] = id end
    for _, fullType in ipairs(filter.types or {}) do selection.types[#selection.types + 1] = fullType end
    if self.picking then self.picking:close() end
    local view = {}
    local window
    window = Kit.window({ id = "logistics.pick", title = title, width = 560, height = 420, minWidth = 460, minHeight = 320,
        player = owner(self.playerIndex), closeOnDeath = owner(self.playerIndex) ~= nil,
        build = function(w, body)
            local m = Theme.metrics()
            local function use() done(view.picker.selection); w:close() end
            -- A controller player has no button to press: the first row of the list says it.
            view.picker = Picker.new(body, { selection = selection, chosenTitle = "Chosen", player = self.playerIndex, exclude = filter.exclude,
                confirm = { title = "Use these", run = use } })
            w:setList(view.picker.list)
            view.ok = Kit.button(body, "Use these", use, { tone = "primary", id = "logistics.pick" })
            view.no = Kit.button(body, "Cancel", function() w:close() end, { tone = "ghost", id = "logistics.pick" })
        end,
        layout = function(_, _, width, height)
            if not view.ok then return end
            local m = Theme.metrics()
            local footer = height - m.button - m.pad
            view.picker:layout(m.pad, m.pad, width - 2 * m.pad, footer - m.pad - m.gap)
            Kit.place(view.ok, width - m.pad - view.ok.width, footer)
            Kit.place(view.no, m.pad, footer)
        end,
        onClose = function() if self.picking == window then self.picking = nil end end })
    self.picking = window
    window:show()
    return window
end

function Main.closeAll()
    local active = {}
    for _, host in pairs(Main.open) do active[#active + 1] = host end
    for _, host in ipairs(active) do host:close() end
end

return Main
