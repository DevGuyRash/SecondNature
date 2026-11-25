-- One small field at the top of the map. It is the only thing the atlas keeps on
-- screen, and results appear under it only while something is typed.
require "ISUI/ISPanelJoypad"
require "ISUI/ISTextEntryBox"
local Theme = require "KnoxAtlas/ui/Theme"
local Rows = require "KnoxAtlas/ui/Rows"
local Menus = require "KnoxAtlas/ui/Menus"
local Actions = require "KnoxAtlas/ui/Actions"
local Select = require "KnoxAtlas/ui/Select"
local Targets = require "KnoxAtlas/ui/Targets"
local Search = require "KnoxAtlas/Search"
local Items = require "KnoxAtlas/Items"
local Names = require "KnoxAtlas/Names"
local Route = require "KnoxAtlas/Route"
local Work = require "KnoxAtlas/Work"
local Game = require "KnoxAtlas/Game"
local Util = require "KnoxAtlas/Util"
local Log = require "KnoxAtlas/Log"

local SearchBox = ISPanelJoypad:derive("KnoxAtlasSearch")
local t = Theme.t
local DELAY = 120

function SearchBox:new(map)
    local o = ISPanelJoypad.new(self, 0, 0, 260, Theme.button + 8)
    o.map = map
    o.backgroundColor, o.borderColor = { r = Theme.bg.r, g = Theme.bg.g, b = Theme.bg.b, a = Theme.bg.a }, Theme.line
    o.lastText, o.results = "", {}
    return o
end

function SearchBox:createChildren()
    self.entry = ISTextEntryBox:new("", 28, 4, self.width - 32, Theme.button)
    self.entry:initialise()
    self.entry:instantiate()
    self.entry.backgroundColor = { r = 0, g = 0, b = 0, a = 0 }
    self.entry.borderColor = { r = 0, g = 0, b = 0, a = 0 }
    self.entry:setClearButton(true)
    self.entry:setPlaceholderText(t("searchHint"))
    self.entry.onCommandEntered = Log.guarded("search:enter", function() self:choose(self.list.index > 0 and self.list.index or self:firstRow()) end)
    self.entry.onPressDown = function() self.list:step(1) end
    self.entry.onPressUp = function() self.list:step(-1) end
    self.entry.onOtherKey = function(_, key) if key == Keyboard.KEY_ESCAPE then self:close() end end
    self.entry.onMouseWheel = function(_, del) return self.list:onMouseWheel(del) end
    self:addChild(self.entry)

    self.panel = ISPanelJoypad:new(0, 0, 100, 100)
    self.panel:initialise()
    self.panel.backgroundColor, self.panel.borderColor = Theme.bg, Theme.line
    self.panel:setVisible(false)
    self.panel.onMouseDown = function() return true end
    self.panel.onMouseUp = function() return true end
    self.panel.onRightMouseUp = function() return true end
    self.map:addChild(self.panel)
    self.list = Rows:new(1, 4, 98, 92)
    self.list:initialise()
    self.list.onBack = function() self:close() end
    self.panel:addChild(self.list)
end

function SearchBox:onMouseDown() return true end
function SearchBox:onMouseUp() self:open() return true end
function SearchBox:onRightMouseDown() return true end
function SearchBox:onRightMouseUp() return true end
function SearchBox:onMouseWheel() return true end

function SearchBox:isTyping() return self.entry:isFocused() end
function SearchBox:isOpen() return self.panel:isVisible() end

function SearchBox:open()
    if not Game.ready then Log.info("search", { what = "opened before the index was ready", jobs = #Work.queue }) end
    self.entry:focus()
end

function SearchBox:close()
    self.entry:setText("")
    self.entry:unfocus()
    self.lastText, self.shownFor, self.chooseWhenReady = "", nil, false
    Work.cancel("search")
    self.list:setRows({})
    self.panel:setVisible(false)
    if self.list.joyfocus then setJoypadFocus(0, self.map) end
end

local KIND_ICON = { rooms = "map_skyscraper", street = "map_arroweast", saved = "map_star", vehicle = "map_steeringwheel", route = "map_target" }

function SearchBox:pick(result, how)
    local trace = Log.begin("search.pick", { how = how, query = self.lastText, kind = result.kind, title = result.title, score = result.score })
    if result.kind == "item" then
        Select.item(result.group, function(sel)
            local w = sel.where
            local first = w.seen[1] and w.seen[1].record or (w.likely[1] and w.likely[1].building)
            if first then Actions.centerOn(first.cx or first.x, first.cy or first.y) end
        end)
    elseif result.kind == "rooms" then
        local category = Names.category(result.room)
        Select.rooms(result.title, { result.room }, category and category.icon, function(sel)
            local first = sel.list[1]
            if first then Actions.centerOn(first.building.cx, first.building.cy) end
        end)
    elseif result.kind == "saved" then
        Select.target(Targets.saved(result.place))
        Actions.centerOn(result.x, result.y)
    elseif result.kind == "vehicle" then
        Select.target(Targets.vehicle(result.vehicle))
        Actions.centerOn(result.x, result.y)
    elseif result.kind == "street" then
        Select.target({ kind = "point", name = result.title, x = result.x, y = result.y, z = 0, icon = "map_arroweast" })
        Actions.centerOn(result.x, result.y)
    elseif result.kind == "route" and Game.loaded then
        Route.load(result.route)
        Actions.showTrip()
    end
    self:close()
    trace:finish(true, "shown")
end

function SearchBox:firstRow()
    for i, row in ipairs(self.list.rows) do if row.run then return i end end
    return 0
end

-- Enter takes the first result, which must be one for what the field says now.
function SearchBox:choose(i)
    if self.shownFor ~= self.entry:getInternalText() then
        self.chooseWhenReady = true
        return
    end
    local row = self.list.rows[i]
    if row and row.result then self:pick(row.result, "keyboard") end
end

-- Searches over the next frames; what was found before stays until then.
function SearchBox:runSearch(text)
    local began = getTimestampMs()
    local x, y = Game.position()
    local job = Search.job(text, x, y, 60, { known = Game.known, knownBuilding = Game.discovered() })
    -- Set first: an answer that comes at once replaces it.
    if #self.list.rows == 0 then self.list:setRows({ { title = t("working") } }) end
    Work.now("search", job.step, function() if self.lastText == text then self:show(text, job, began) end end,
        function() if self.lastText == text then self.list:setRows({ { title = t("searchFailed") } }) end end)
end

function SearchBox:show(text, job, began)
    local results, problem, total = job.results, job.problem, job.total
    self.shownFor = text
    local rows = {}
    if problem == "pattern" then rows[1] = { title = t("searchBad"), sub = job.detail or "" }
    elseif problem == "slow" then rows[1] = { title = t("searchSlow") }
    elseif problem == "is" then rows[1] = { title = t("searchBadIs", job.detail) }
    elseif problem then rows[1] = { title = t("searchMoreLetters") }
    elseif #results == 0 then rows[1] = { title = t("searchNone"), sub = t("searchHelp") } end
    for _, result in ipairs(results) do
        local row = { title = result.title, result = result, run = function() self:pick(result, "mouse") end }
        if result.kind == "item" then
            row.script = result.group.script
            row.sub = Items.categoryName(result.group)
            if result.seen > 0 then row.right = t("seenCount", tostring(result.seen)) end
        else
            row.icon = result.kind == "saved" and result.place.icon or KIND_ICON[result.kind]
            row.sub = t("kind_" .. result.kind)
            if result.kind == "rooms" then
                row.right = result.count > 0 and t("placesCount", tostring(result.count)) or t("noneKnown")
                local category = Names.category(result.room)
                if category then row.icon = category.icon end
            elseif result.d then row.right = Game.distance(result.d) end
            if result.kind == "saved" or result.kind == "vehicle" or result.kind == "street" then
                row.menu = function(_, sx, sy, list)
                    local target = result.kind == "saved" and Targets.saved(result.place) or (result.kind == "vehicle" and Targets.vehicle(result.vehicle))
                        or { kind = "point", name = result.title, x = result.x, y = result.y, z = 0, icon = "map_target" }
                    Menus.open(Actions.place, { surface = "results", target = target, x = target.x, y = target.y, focus = list }, sx, sy)
                end
            end
        end
        rows[#rows + 1] = row
    end
    if total and total > #results then rows[#rows + 1] = { title = t("searchMore", tostring(total - #results)) } end
    self.list:setRows(rows)
    local top = {}
    for i = 1, math.min(5, #results) do top[i] = results[i].kind .. ":" .. results[i].title end
    if self.chooseWhenReady then
        self.chooseWhenReady = false
        if text == self.entry:getInternalText() then self:choose(self:firstRow()) end
    end
    Log.info("search", { query = text, problem = problem, total = total, ms = getTimestampMs() - began, top = top })
end

function SearchBox:prerender()
    -- Between the native legend and symbol panels, whatever their size.
    local left = self.map.keyUI and self.map.keyUI:isVisible() and self.map.keyUI:getRight() or 0
    local right = self.map.symbolsUI and self.map.symbolsUI:isVisible() and self.map.symbolsUI.x or self.map.width
    local active = self:isTyping() or self.lastText ~= ""
    local w = math.min(active and 460 or 260, right - left - 24)
    self:setWidth(w)
    self:setX(math.floor((left + right - w) / 2))
    self:setY(10)
    self.entry:setWidth(w - 32)
    self.backgroundColor.a = (active or self:isMouseOver()) and 0.92 or 0.75
    ISPanelJoypad.prerender(self)
    self:drawTextureScaledAspect(getTexture("media/ui/Search_Icon_On.png"), 7, (self.height - 16) / 2, 16, 16, 0.9, 1, 1, 1)

    local text = self.entry:getInternalText()
    local now = getTimestampMs()
    if text ~= self.pendingText then self.pendingText, self.pendingAt = text, now end
    if not Game.ready and (self:isTyping() or Util.trim(text) ~= "") then
        -- Someone is waiting for the index.
        Game.hurry = now
        if Util.trim(text) ~= "" and not self.waiting then
            self.waiting = true
            self.lastText = text
            self.list:setRows({ { title = t("gettingReady") } })
        end
    elseif text ~= self.lastText and now - self.pendingAt >= DELAY or self.waiting then
        self.waiting = false
        self.lastText = text
        if Util.trim(text) == "" then self.list:setRows({})
        else Log.guard("search:run", self.runSearch, self, text) end
    end
    local show = Util.trim(self.lastText) ~= "" and #self.list.rows > 0
    if show then
        local h = math.min(self.list.total + 8, self.map.height * 0.6)
        self.panel:setX(self.x)
        self.panel:setY(self:getBottom() + 2)
        self.panel:setWidth(w)
        self.panel:setHeight(h)
        self.list:setWidth(w - 2)
        self.list:setHeight(h - 8)
        self.list:clamp()
    end
    if show ~= self.panel:isVisible() then
        self.panel:setVisible(show)
        if show then self.panel:bringToTop() end
    end
end

SearchBox.prerender = Log.guarded("search:draw", SearchBox.prerender)

return SearchBox
