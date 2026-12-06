-- Name: what the player calls an item or a kind of item; each falls back to what the caller says.
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local Name = require "SecondNature/Core/Items/Name"

S.eq(Name.of({getDisplayName = function() return "Bandage" end}, "x"), "Bandage", "an item's own display name")
S.eq(Name.of({}, "firearm"), "firearm", "an item with none gets the fallback")
S.eq(Name.of({getDisplayName = function() return "" end}, "firearm"), "firearm", "an empty name is none")
S.eq(Name.of({getDisplayName = function() error("gone") end}, "food"), "food", "a throwing item gets the fallback")
S.eq(Name.of(nil, "food"), "food", "no item gets the fallback")

local saved = {getItemDisplayName = getItemDisplayName, getScriptManager = getScriptManager}
getScriptManager, getItemDisplayName = nil, nil
S.eq(Name.ofType("Base.Needle"), "Base.Needle", "no game: the full type")
S.eq(Name.ofType("Base.Needle", "needle"), "needle", "no game: the fallback")
getItemDisplayName = function(kind) return kind == "Base.Needle" and "Needle" or nil end
S.eq(Name.ofType("Base.Needle", "x"), "Needle", "the game's own lookup")
S.eq(Name.ofType("Base.Other"), "Base.Other", "unknown to the game: the full type")
getScriptManager = function() return {getItem = function() return {getDisplayName = function() return "Sewing Needle" end} end} end
S.eq(Name.ofType("Base.Needle", "x"), "Sewing Needle", "the item's script first")
getItemDisplayName, getScriptManager = saved.getItemDisplayName, saved.getScriptManager
S.pass("core/items/name")
