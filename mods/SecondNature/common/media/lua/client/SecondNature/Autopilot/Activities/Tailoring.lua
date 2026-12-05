-- Tailoring: patches the parts of a spare garment and unpicks the patches again (see Tailoring.lua in the folder above).
-- Both halves pay XP, nothing is lost but thread and some strips, and what it sewed is on the receipt until it is unpicked.
local Tailoring = require "SecondNature/Autopilot/Tailoring"
local CraftKit = require "SecondNature/Autopilot/CraftKit"

return {
    id = "tailoring", kind = "training", skills = {"Tailoring"},
    color = {r = 0.74, g = 0.52, b = 0.78, a = 1}, icon = "Tailoring", iconStock = "Item_Needle",
    exposure = "still", unattended = true, restful = true,
    summary = "Patches a spare garment and unpicks the patches again, so the garment ends as it began.",
    ready = function() return Perks ~= nil and Perks.Tailoring ~= nil, "This skill is not in this version of the game." end,
    need = function(ctx)
        local _, why, want, _, limit = Tailoring.trainChoose(ctx)
        return want, why, limit
    end,
    methods = {{id = "patch", label = "Patch and unpick a garment", levels = {0, 10},
        choose = function(ctx) local setup, why = Tailoring.trainChoose(ctx); return setup, why end,
        -- 2 XP a patch, and 2 more for each unpick that gives the strip back (10 + 5 x level percent).
        rate = function(ctx) return {xp = 2 + 2 * (10 + 5 * (ctx.level or 0)) / 100, ms = 2 * (150 - 6 * (ctx.level or 0)) * 33} end,
        odds = function() return 1 end,
        step = Tailoring.trainStep},
        -- Sewing and ripping recipes that give back what they use: the game has two sack pairs, and a mod may add more.
        CraftKit.method("Tailoring", {loopsOnly = true})},
    capture = Tailoring.capture, restore = Tailoring.restore,
    liveState = function(ctx, record) return Tailoring.live(ctx.player, record) end,
    differences = Tailoring.differences,
    phases = {tailoring = "Patching and unpicking a garment", ["tailoring-restore"] = "Unpicking the patches it sewed",
        ["tailoring-craft"] = "Sewing in a loop of recipes"},
}
