-- The game's own Mod Options page. Deliberately short: anything that belongs to
-- one task lives in that task's menu instead.
local Options = { values = {
    search = true, world = true, inventory = true, unexplored = false, remember = true, layerBuildings = true, layerSaved = true,
    minimap = true, hud = true, voice = true, arrive = 15, log = 2, key = 0,
} }

local handle = nil

function Options.get(id)
    local option = handle and handle:getOption(id)
    if option then
        if option.type == "combobox" then return option.selected end
        return option:getValue()
    end
    return Options.values[id]
end

function Options.set(id, value)
    Options.values[id] = value
    local option = handle and handle:getOption(id)
    if option then
        option:setValue(value)
        PZAPI.ModOptions:save()
    end
end

function Options.toggle(id) Options.set(id, not Options.get(id)) end

function Options.register()
    if handle or not (PZAPI and PZAPI.ModOptions) then return end
    handle = PZAPI.ModOptions:create("KnoxAtlas", "KnoxAtlas")
    local function tick(id)
        handle:addTickBox(id, "UI_KnoxAtlas_opt_" .. id, Options.values[id], "UI_KnoxAtlas_opt_" .. id .. "_tip")
    end
    handle:addTitle("UI_KnoxAtlas_opt_menus")
    tick("search") tick("world") tick("inventory")
    handle:addKeyBind("key", "UI_KnoxAtlas_opt_key", Options.values.key, "UI_KnoxAtlas_opt_key_tip")
    handle:addTitle("UI_KnoxAtlas_opt_mapTitle")
    tick("unexplored") tick("layerSaved") tick("layerBuildings") tick("minimap")
    handle:addTitle("UI_KnoxAtlas_opt_tripTitle")
    tick("hud") tick("voice")
    handle:addSlider("arrive", "UI_KnoxAtlas_opt_arrive", 5, 60, 5, Options.values.arrive, "UI_KnoxAtlas_opt_arrive_tip")
    handle:addTitle("UI_KnoxAtlas_opt_memoryTitle")
    tick("remember")
    handle:addButton("startOver", "UI_KnoxAtlas_opt_startOver", "UI_KnoxAtlas_opt_startOver_tip", function()
        local Game = require "KnoxAtlas/Game"
        if not Game.loaded then return end
        require("KnoxAtlas/ui/Ask").confirm("history.startOver", getText("UI_KnoxAtlas_startOverAsk"), function() return Game.startOver() end)
    end)
    -- What the player made, in a file they can keep or take to another world.
    handle:addButton("export", "UI_KnoxAtlas_opt_export", "UI_KnoxAtlas_opt_export_tip", function()
        local Game = require "KnoxAtlas/Game"
        if Game.loaded then Game.exportPlaces() end
    end)
    handle:addButton("import", "UI_KnoxAtlas_opt_import", "UI_KnoxAtlas_opt_import_tip", function()
        local Game = require "KnoxAtlas/Game"
        if Game.loaded then Game.importPlaces() end
    end)
    local log = handle:addComboBox("log", "UI_KnoxAtlas_opt_log", "UI_KnoxAtlas_opt_log_tip")
    log:addItem("UI_KnoxAtlas_opt_log_off", false)
    log:addItem("UI_KnoxAtlas_opt_log_normal", false)
    log:addItem("UI_KnoxAtlas_opt_log_detailed", true)
    handle.apply = function() Options.applyLog() end
end

function Options.applyLog()
    local Log = require "KnoxAtlas/Log"
    local level = Options.get("log")
    Log.enabled = level ~= 1
    Log.detailed = level == 3
end

return Options
