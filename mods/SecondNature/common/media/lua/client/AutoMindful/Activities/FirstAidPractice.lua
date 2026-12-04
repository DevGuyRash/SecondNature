-- First Aid practice beside the real wounds that FirstAid.lua and Treat.lua see to: bandage practice (see BandagePractice.lua) and the
-- user's glass loop (see GlassLoop.lua), both in the folder above and each off until the player turns it on in Settings. They are
-- required when first used: the Registry loads every activity, and those bring the game's doctor actions and the settings with them.
local function glass() return require "AutoMindful/GlassLoop" end
local function bandage() return require "AutoMindful/BandagePractice" end

return {
    id = "firstaid", kind = "training", skills = {"Doctor"}, title = "First Aid",
    color = {r = 0.86, g = 0.38, b = 0.42, a = 1}, icon = "FirstAidPractice", iconStock = "Item_Tweezers",
    -- Bandage practice may run while you are away; the glass loop refuses then by itself. A glass round keeps the turn until it is over.
    exposure = "still", unattended = true, walks = true, minTurnMs = 900000,
    summary = "Bandages each healthy body part the game still pays for and takes the dressing off again, and, only while you are at the controls, runs your glass loop. Each is off until you turn it on in Settings.",
    admit = function()
        local Options = require "AutoMindful/Options"
        if Options.bandagePractice() or Options.glassLoop() then return true end
        return false, "Turn on bandage practice or the glass loop in Settings, under Training."
    end,
    busy = function(player) return glass().busy(player) end,
    methods = {
        {id = "glass", label = "Glass loop", noXp = "taking glass out",
            choose = function(ctx) return glass().choose(ctx, require("AutoMindful/Receipt").get(ctx.player, "firstaid")) end,
            step = function(ctx, setup) return glass().step(ctx, setup) end,
            -- 15 XP a pull: 150 - 4 x level (ISRemoveGlass:getDuration), about 5 seconds.
            rate = function() return {xp = 15, ms = 5000} end,
            odds = function() return 1 end},
        {id = "bandage", label = "Bandage practice", noXp = "bandaging a healthy part",
            choose = function(ctx) return bandage().choose(ctx) end,
            step = function(ctx, setup) return bandage().step(ctx, setup) end,
            -- 5 XP for a dressing on and off: 120 - 4 x level each (ISApplyBandage:getDuration), about 8 seconds together.
            rate = function() return {xp = 5, ms = 8000} end,
            odds = function() return 1 end},
    },
    capture = function(ctx, setup, previous)
        if setup.kind == "start" then return glass().capture(ctx, previous, setup) end
        return bandage().capture(previous, setup)
    end,
    restore = function(ctx, record, opts)
        local step = glass().restore(ctx, record, opts)
        if step or (opts and opts.quick) then return step end
        return bandage().restore(ctx, record)
    end,
    phases = {["firstaid-bandage"] = "Bandaging for practice", ["firstaid-glass"] = "The glass loop",
        ["firstaid-restore"] = "Putting socks, shoes and dressings back after First Aid practice"},
}
