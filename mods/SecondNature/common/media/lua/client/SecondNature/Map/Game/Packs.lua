-- Snapshot packs among the active mods (`media/secondnature/pack.txt` of each), with the copies kept of them and the
-- player's choices about them. A part of the game adapter (Map/Game.lua): `install(Game)` puts its functions on it.
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
local Work = require "SecondNature/Core/Runtime/Work"
local Files = require "SecondNature/Map/Files"
local Packs = require "SecondNature/Map/Packs"

return function(Game)

-- Snapshot packs among the active mods, with the copies kept of them and the player's
-- choices about them, as a job. A newer good pack is kept as the new copy.
function Game.packsJob(again)
    -- Read again, the choices made this session stay, saved or not.
    if not again then
        Packs.reset()
        Packs.applySettings(Files.load("sources", Packs.acceptSetting))
    end
    local maps = {}
    for name in string.gmatch(tostring(getWorld():getMap()), "[^;]+") do maps[#maps + 1] = name end
    local mods = {}
    for _, id in ipairs(Game.activeMods()) do if id ~= "SecondNature" then mods[#mods + 1] = id end end
    local inner = Packs.loadJob({
        mods = mods, maps = maps, build = string.match(tostring(getCore():getVersion()), "^[%d%.]+") or "?",
        open = function(mod)
            local ok, reader = pcall(getModFileReader, mod, Packs.FILE, false)
            return ok and reader or nil
        end,
        -- The clock the ledger and the retention of kept copies go by, and the Workshop item a mod is.
        now = getTimestamp(),
        workshop = function(mod)
            local info = getModInfoByID(mod)
            return info and info:getWorkshopID() or nil
        end,
        load = function(id) return Files.loadJob("pack-" .. id) end,
    })
    return function()
        if not inner() then return false end
        for _, id in ipairs(Packs.list) do
            local p = Packs.providers[id]
            -- A kept copy the provider does not allow, or allows no longer: emptied. The source stays.
            if p.purge and string.find(id, "^[%w_%-%.]+$") then
                p.purge = nil
                local step, out = Files.saveJob("pack-" .. id, {})
                Work.add("map.packPurge", step, function()
                    log:event("packs", { what = "kept copy emptied", provider = id, why = p.why, ok = out.ok })
                end)
            end
            if p.save then
                p.save = nil
                local rows, encode = Packs.cacheRows(p)
                local step, out = Files.saveJob("pack-" .. id, rows, encode)
                Work.add("map.packSave", step, function()
                    log:event("packs", { what = "kept", provider = id, version = p.manifest.version, places = p.cols.n, ok = out.ok })
                    -- Shown with the source: the next damaged pack has nothing newer to fall back on.
                    if not out.ok then p.keptFailed = true Packs.version = Packs.version + 1 end
                end, function() p.keptFailed = true end)
            end
        end
        Game.saveSources()
        return true
    end
end

-- Forgets what is kept of a source: its copy emptied, its choices dropped.
function Game.forgetSource(id)
    if Work.busy("packs") then
        log:event("packs", { what = "not forgotten", provider = id, why = "packs are being read" })
        return false
    end
    -- The kept copy is emptied first; if that fails nothing else changes. A pack that was
    -- refused ("?mod") has no kept copy, and its name is no file name.
    local hasFile = string.find(id, "^[%w_%-%.]+$") ~= nil and Files.load("pack-" .. id) ~= nil
    if hasFile and not Files.save("pack-" .. id, {}) then
        log:error("packs", { what = "not forgotten", provider = id, why = "its kept copy could not be written" })
        return false
    end
    Packs.forget(id)
    Work.now("packsIndex", Packs.reindexJob())
    local saved = Game.saveSources()
    log:event("packs", { what = "forgotten", provider = id, file = hasFile, sources = saved })
    return saved
end

function Game.saveSources()
    return Files.save("sources", Packs.settingsRows())
end

-- Reads every pack again, as if the world had just been loaded.
function Game.reloadPacks()
    if not Game.loaded then return false end
    Work.add("packs", Game.packsJob(true), function()
        Game.told(#Packs.list == 1 and "sourcesReloadedOne" or "sourcesReloaded", tostring(#Packs.list))
    end)
    return true
end

end
