-- View-only shortcuts for the inventory/loot list under the mouse. The four keys are options on the settings page
-- (`logistics.scrollTop` ... `scrollPageDown`); they act on the key's press (OnKeyStartPressed, as the game's own
-- scrolling keys do), by the player at the keyboard (Body.fromInput) and not while typing. Nothing registers at load.
local Body = require "SecondNature/Core/Body/Body"
local Num = require "SecondNature/Core/Lang/Num"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Options = require "SecondNature/Logistics/Options"
local Presence = require "SecondNature/Core/Body/Presence"

local Navigation = {}
local bindings = {
    {name = "scrollTop", action = "top"},
    {name = "scrollBottom", action = "bottom"},
    {name = "scrollPageUp", action = "up"},
    {name = "scrollPageDown", action = "down"},
}
local finite = Num.finite

function Navigation.scroll(pane, action)
    local height, total, row = pane:getScrollAreaHeight(), pane:getScrollHeight(), pane.itemHgt
    local current = pane.smoothScrollTargetY or pane:getYScroll()
    if not finite(height) or height <= 0 or not finite(total) or total < 0
        or not finite(row) or row <= 0 or not finite(current) then return false end
    local maximum = math.max(0, total - height)
    current = math.max(-maximum, math.min(0, current))
    -- Retain one row of overlap, including when the viewport has a partial row.
    -- A very short viewport still moves no further than its visible height.
    local distance = math.min(height > row and height - row or height,
        math.max(1, math.floor(height / row) - 1) * row)
    local target
    if action == "top" then target = 0
    elseif action == "bottom" then target = -maximum
    elseif action == "up" then target = current + distance
    elseif action == "down" then target = current - distance
    else return false end
    pane.smoothScrollY, pane.smoothScrollTargetY = nil, nil
    pane:setYScroll(math.max(-maximum, math.min(0, target)))
    return true
end

local function hoveredPane(endpoint, neat, num)
    local inventoryPage, lootPage = getPlayerInventory(num), getPlayerLoot(num)
    local result
    for _, page in pairs({inventoryPage, lootPage}) do
        local pane = page and page.inventoryPane
        if pane and page:isVisible() and not page.isCollapsed and pane:isVisible()
            and pane:isMouseOver() then
            if result and result ~= pane then return nil end
            result = pane
        end
    end
    if not result and endpoint and neat and neat.Keys and neat.Keys.hoveredPage then
        -- Some inventory views receive keyboard input over the page chrome,
        -- outside the rows' hit box. Use that same scope for view-only jumps.
        local page = neat.Keys.hoveredPage()
        if page and (page == inventoryPage or page == lootPage) and page:isVisible() and not page.isCollapsed
            and page.inventoryPane and page.inventoryPane:isVisible() then
            return page.inventoryPane
        end
    end
    return result
end

local function leaveKeyboardCursor(pane)
    local keys = NeatInventory and NeatInventory.Keys
    if pane.ninvKeyMode and keys and keys.leaveKeyMode then keys.leaveKeyMode(pane) end
end

local function clearHover(pane)
    pane.mouseOverOption, pane.buttonOption = 0, 0
    pane:hideButtons()
    if pane.toolRender and pane.toolRender:isVisible() then
        pane.toolRender:removeFromUIManager()
        pane.toolRender:setVisible(false)
    end
    if pane.parent.onCharacter then Key.setHighlightDoors(pane.player, nil) end
end

-- A changed scroll offset is not mouse input. Use screen coordinates, not
-- pane-relative Y (which changes when the contents scroll under the pointer).
local function holdHover(pane)
    if not pane.logisticsHoverHooks then
        pane.logisticsHoverHooks = true
        for _, name in ipairs({"onMouseMove", "updateTooltip"}) do
            Hooks.wrap("logistics", pane, name, function(nextFn, self, ...)
                local at = self.logisticsHoverAt
                if at and self.inventory == at.inventory and getMouseX() == at.x and getMouseY() == at.y then
                    local player = getSpecificPlayer(self.player)
                    if player and not Body.onPad(player, self.player) then
                        -- A late inventory key listener can create a mouse-only
                        -- keyboard cursor after the endpoint has been handled.
                        leaveKeyboardCursor(self)
                        if not self.doController then
                            clearHover(self)
                            return
                        end
                    end
                end
                self.logisticsHoverAt = nil
                return nextFn(self, ...)
            end, { id = "navigation.hover." .. name, instance = true })
        end
        -- Native mouse-down and context menus consume the last hit-tested row.
        -- Re-hit-test through the active list/grid view before a stationary click.
        for _, name in ipairs({"onMouseDown", "onRightMouseUp", "onMouseWheel"}) do
            Hooks.wrap("logistics", pane, name, function(nextFn, self, ...)
                if self.logisticsHoverAt then
                    self.logisticsHoverAt = nil
                    self:onMouseMove(0, 0)
                end
                return nextFn(self, ...)
            end, { id = "navigation.click." .. name, instance = true })
        end
    end
    pane.logisticsHoverAt = {x = getMouseX(), y = getMouseY(), inventory = pane.inventory}
    clearHover(pane)
end

-- The scroll action a key stands for (nil: none, false: two bindings claim it, which moves nothing).
local function actionOf(key)
    local action
    for _, binding in ipairs(bindings) do
        local bound = Options.key(binding.name)
        if bound ~= 0 and bound == key then
            -- Ambiguous duplicate bindings do not move an unexpected direction.
            if action then return false end
            action = binding.action
        end
    end
    return action
end

-- A press of one of the keys, by the player at the keyboard (`body`, else Body.fromInput()). Returns whether it was
-- taken, whether it was an endpoint (Home or End) and the pane it moved.
function Navigation.onKeyStartPressed(key, body)
    if UIManager and UIManager.isModalVisible and UIManager.isModalVisible() then return false end
    body = body or Body.fromInput()
    local player = body and body.character
    if not player or player:isDead() or Body.onPad(player, body.num) then return false end
    -- Typing in a box and dragging an item are the keys' and the pointer's own (Presence names them, for a player at the
    -- controls: this press is that player's deliberate key).
    Presence.observe(body, "key")
    local acting = Presence.acting(body)
    if acting == "typing" or acting == "dragging" then return false end
    if Presence.menuOpen(body) then return false end
    local action = actionOf(key)
    if not action then return false end
    local endpoint = action == "top" or action == "bottom"
    local neat = NeatInventory
    if endpoint and neat and ((neat.Settings and neat.Settings.panel) or (neat.Category and neat.Category.popup)) then
        return false
    end
    local pane = hoveredPane(endpoint, neat, body.num)
    if not pane or pane.dragging or pane.draggingMarquis or not Navigation.scroll(pane, action) then return false end
    if endpoint then
        leaveKeyboardCursor(pane)
        holdHover(pane)
    elseif pane.logisticsHoverAt then
        pane.logisticsHoverAt = nil
        pane:onMouseMove(0, 0)
    end
    if GameKeyboard and GameKeyboard.eatKeyPress then GameKeyboard.eatKeyPress(key) end
    return true, endpoint, pane
end

-- NeatUI's independent Home/End listener also selects a row and enables its controller tooltip, and EatKeyPress does
-- not stop other Lua listeners. With that mod present, its handler is taken out of the event and ours calls it for every
-- key but the endpoints we own: moving another mod's handler needs the event list itself, so this is the one place that
-- uses Events directly (our dispatcher is a Hooks handler, so it goes with the module). Our own keys are handled here too
-- while it is attached. When the module is switched off Neat's handler is put back at once (Hooks.lifecycle), and taken
-- over again when it is switched on.
local neatKeyStart, lastNeatKey, endpointPane, dispatching
local function dispatch(key)
    local own = actionOf(key)
    local endpoint = own == "top" or own == "bottom"
    if own then
        local _, _, pane = Navigation.onKeyStartPressed(key)
        if endpoint then
            endpointPane = pane or endpointPane
            endpoint = pane ~= nil
        end
    end
    if not endpoint and endpointPane and key ~= Keyboard.KEY_LSHIFT and key ~= Keyboard.KEY_RSHIFT
        and key ~= Keyboard.KEY_HOME and key ~= Keyboard.KEY_END then
        -- A fresh non-endpoint key may legitimately request a keyboard cursor.
        endpointPane.logisticsHoverAt = nil
        endpointPane = nil
    end
    if neatKeyStart then
        if not endpoint then
            if key ~= Keyboard.KEY_LSHIFT and key ~= Keyboard.KEY_RSHIFT then lastNeatKey = key end
            return neatKeyStart(key)
        end
        -- Neat normally stops the previous held key at the start of an event.
        -- Its repeat listener still runs, even when we own this endpoint.
        local repeatTimer = NeatInventory.Shared and NeatInventory.Shared.Repeat
        if lastNeatKey and repeatTimer then repeatTimer.stop(lastNeatKey) end
        lastNeatKey = nil
    end
end
local function attachNeatKeys()
    local keys = NeatInventory and NeatInventory.Keys
    if keys and keys.leaveKeyMode and keys.onKeyStartPressed and keys.onKeyStartPressed ~= neatKeyStart then
        Events.OnKeyStartPressed.Remove(keys.onKeyStartPressed)
        neatKeyStart = keys.onKeyStartPressed
    end
    if neatKeyStart and not dispatching then
        dispatching = true
        Hooks.on("logistics", "OnKeyStartPressed", dispatch, "navigation.dispatch", { rest = false })
    end
end
-- The module is off: Hooks has taken the dispatcher out; Neat gets its own handler back.
local function restoreNeat()
    dispatching = false
    local original = neatKeyStart
    neatKeyStart, lastNeatKey, endpointPane = nil, nil, nil
    if original then Events.OnKeyStartPressed.Add(original) end
end

function Navigation.install()
    -- With NeatInventory present the raw dispatcher above has the keys (it forwards the others to that mod), so this
    -- handler stands aside.
    Hooks.on("logistics", "OnKeyStartPressed", function(key)
        if not dispatching then Navigation.onKeyStartPressed(key) end
    end, "navigation.key", { rest = false })
    attachNeatKeys()
    Hooks.lifecycle("logistics", "navigation.neat", restoreNeat, attachNeatKeys)
end

-- Mods loaded after this one may have put their listener in since.
function Navigation.gameStart() attachNeatKeys() end

return Navigation
