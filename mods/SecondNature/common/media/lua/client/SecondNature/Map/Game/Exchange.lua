-- What the player passes on and takes in: places, routes and settings profiles written to a new text file and read back
-- from one (`Zomboid/Lua/SecondNature/map/`), each after asking what to put in or to add. A part of the game adapter
-- (Map/Game.lua): `install(Game)` puts its functions on it. The questions are the core's dialogs (Kit), asked on the
-- screen of the player the adapter speaks to (Game.speaker).
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
local Kit = require "SecondNature/Core/UI/Kit"
local Files = require "SecondNature/Map/Files"
local Work = require "SecondNature/Core/Runtime/Work"
local Places = require "SecondNature/Map/Places"
local Options = require "SecondNature/Map/Options"

local FOLDER = "Zomboid/Lua/SecondNature/map/"

return function(Game)

-- The questions, as the adapter asks them: an intent for the log, the text, what to do on each answer.
local Ask = {}
local function seat() local body = Game.speaker() return body and body.num or nil end
function Ask.text(intent, title, default, fn, empty, longest)
    return Kit.ask({ intent = intent, module = "map", text = title, default = default or "", empty = empty, longest = longest or 200, player = seat(), ok = fn })
end
function Ask.tell(intent, text)
    return Kit.tell({ intent = intent, module = "map", text = text, player = seat() })
end
function Ask.confirm(intent, text, fn)
    return Kit.confirm({ intent = intent, module = "map", text = text, player = seat(), yes = fn })
end
function Ask.choose(intent, text, firstLabel, first, secondLabel, second)
    return Kit.choose({ intent = intent, module = "map", text = text, player = seat(),
        first = { label = firstLabel, run = first }, second = { label = secondLabel, run = second } })
end

-- A count with its noun, as the words for that number (UI_SecondNature_map_<one> for 1, UI_SecondNature_map_<many> for any other), each with the number in it.
local function counted(n, one, many) return getText("UI_SecondNature_map_" .. (n == 1 and one or many), tostring(n)) end

local IMPORT = "import.txt"
local MOST_PLACE_ROWS = 20000
local PROFILES_IN = "import-profiles.txt"

-- Writes what the player made to a new file, after asking what to put in: names and
-- positions always; notes, tags, folders, hidden places and the searches behind
-- collections only if they say so, since a file can be passed on.
function Game.exportPlaces()
    local name = string.format("export-%d.txt", getTimestamp())
    local function count(rows)
        local places, routes, collections = 0, 0, 0
        for _, r in ipairs(rows) do
            if r.t == "place" then places = places + 1 elseif r.t == "route" then routes = routes + 1 elseif r.t == "collection" then collections = collections + 1 end
        end
        return places, routes, collections
    end
    -- Both kinds are made now, from what the question counts: a place saved, hidden or changed while it is open is not what the
    -- player said yes to, and the answer writes these. A plain export counts what it leaves out as it goes
    -- (Places.exportRowsCounted).
    local plain, heldBack = Places.exportRowsCounted(false)
    local full = Places.exportRowsCounted(true)
    local function write(isFull)
        local rows = isFull and full or plain
        local ok, why = Files.writeFile(name, rows, isFull and MOST_PLACE_ROWS or nil)
        log:event("export", { what = "places exported", ok = ok, why = why, rows = #rows, full = isFull, heldBack = not isFull and heldBack or nil })
        if ok then Game.told("exported", FOLDER .. name)
        elseif why == "too long" then Game.tell("exportTooLong")
        else Game.tell("exportFailed") end
        return ok
    end
    local places, routes, collections = count(plain)
    Ask.choose("places.export", getText("UI_SecondNature_map_exportAsk", counted(places, "placesCountOne", "placesCount"), counted(routes, "routesCountOne", "routesCount"), counted(collections, "collectionsCountOne", "collectionsCount"), counted(heldBack.hiddenPlaces, "hiddenPlacesCountOne", "hiddenPlacesCount"), counted(heldBack.rememberedMembers, "rememberedMembersCountOne", "rememberedMembersCount"), counted(heldBack.unsavedPlaces, "unsavedPlacesCountOne", "unsavedPlacesCount")),
        getText("UI_SecondNature_map_exportPlain"), function() return write(false) end, getText("UI_SecondNature_map_exportFull"), function() return write(true) end)
end

-- Reads Zomboid/Lua/SecondNature/map/import.txt, says what it would add, and adds it on yes. The reading, the plan and the
-- adding are jobs (a file of 10,000 rows is read and looked at a hundred rows a step, and put in place once, when it is written).
function Game.importPlaces()
    if Work.busy("map.import") or Work.busy("map.importApply") then return end
    local where = FOLDER .. IMPORT
    local read, rout = Files.readFileJob(IMPORT, MOST_PLACE_ROWS)
    local plan, plannedBy, pout = nil, nil, nil
    Work.now("map.import", function()
        if read then
            if not read() then return false end
            read = nil
            if rout.rows then plannedBy, pout = Places.importPlanJob(rout.rows, rout.bad) end
            return plannedBy == nil
        end
        if not plannedBy() then return false end
        plan = pout.plan
        return true
    end, function()
        local rows = rout.rows
        if not rows then
            local why = rout.why
            local key = why == "missing" and "UI_SecondNature_map_importMissing" or (why == "cut short" and "UI_SecondNature_map_importCut" or "UI_SecondNature_map_importTooLong")
            Ask.tell("places.import", getText(key, where))
            return
        end
        if plan.notOurs then Ask.tell("places.import", getText("UI_SecondNature_map_importNotOurs")) return end
        if plan.newer then Ask.tell("places.import", getText("UI_SecondNature_map_importNewer")) return end
        if plan.invalid then
            log:event("export", { what = "places not imported", bad = plan.bad })
            Ask.tell("places.import", getText("UI_SecondNature_map_importInvalid", where))
            return
        end
        Ask.confirm("places.import", getText("UI_SecondNature_map_importAsk", counted(#plan.places, "placesCountOne", "placesCount"), counted(#plan.routes, "routesCountOne", "routesCount"), counted(#plan.collections, "collectionsCountOne", "collectionsCount"), counted(plan.already, "importAlreadyOne", "importAlready"), counted(plan.bad, "importBadOne", "importBad")), function()
            -- Applied in steps, once: the places, routes and collections are put in place when all are written.
            local apply, aout = Places.importApplyJob(plan)
            Work.now("map.importApply", apply, function()
                if not aout.ok then Game.tell("saveFailed") end
            end)
            return true
        end)
    end)
end

-- The settings profiles, in a file of their own: settings only, apart from places and
-- anything seen (PRD section 13: presets exported separately from private observations).
function Game.exportProfiles()
    if #Options.profiles == 0 then Ask.tell("profiles.export", getText("UI_SecondNature_map_profilesNone")) return false end
    -- Asked first, as an export of places is (PRD section 13: exports reviewable): what goes, and whether the dates go too.
    -- The rows are made now, from the profiles the question counts: a profile saved, imported, changed or deleted while it is
    -- open is not what the player said yes to, and the answer writes these.
    local version = Options.profilesVersion
    local plain, plainLeft = Options.exportRowsCounted(false)
    local dated, datedLeft = Options.exportRowsCounted(true)
    Ask.choose("profiles.export", counted(#plain - 1, "profilesExportAskOne", "profilesExportAsk"),
        getText("UI_SecondNature_map_profilesExportPlain"), function() return Game.writeProfiles(false, plain, plainLeft, version) end,
        getText("UI_SecondNature_map_profilesExportDates"), function() return Game.writeProfiles(true, dated, datedLeft, version) end)
    return true
end

-- Writes profiles to a new file, with or without the dates they were saved: `rows` and `left` as Options.exportRowsCounted made
-- them when the question was asked (`version`, Options.profilesVersion then), or the profiles as they are now.
function Game.writeProfiles(withDates, rows, left, version)
    if not rows then rows, left = Options.exportRowsCounted(withDates) end
    -- A new file, never over one there: a second export in the same second takes the next free name.
    local stamp, name, ok = getTimestamp(), nil, false
    for n = 1, 20 do
        name = n == 1 and string.format("profiles-%d.txt", stamp) or string.format("profiles-%d-%d.txt", stamp, n)
        -- A name taken by a file (whole or not) is passed over; a write to a free name that fails stops the export, so a
        -- failing disk is not left holding a broken file for every name tried.
        if not Files.plainExists(name) then
            ok = Files.writeFile(name, rows)
            break
        end
    end
    -- What was written is what was asked about; whether the profiles changed while the question was open is said.
    log:event("export", { what = "profiles exported", ok = ok, profiles = #rows - 1, dates = withDates, file = name, leftOut = left,
        changedSinceAsked = version ~= nil and version ~= Options.profilesVersion or nil })
    if ok then Game.told("exported", FOLDER .. name) else Game.tell("exportFailed") end
    return ok
end

-- The values in force, saved as a profile under a name the player gives; one of the same name is
-- replaced only on yes. Asked from a setting's menu or the Mod Options page.
function Game.saveProfile()
    Ask.text("profile.save", getText("UI_SecondNature_map_profileSaveAsk"), "", function(name)
        local function save(replace)
            local profile, why = Options.saveProfile(name, replace)
            if not profile then
                Ask.tell("profile.save", getText("UI_SecondNature_map_profileRefused_" .. string.gsub(why or "not saved", " ", "_")))
                return false
            end
            Game.told("profileSaved", profile.name)
            return true
        end
        local there = Options.findProfile(Options.profileName(name) or "")
        if there then Ask.confirm("profile.replace", getText("UI_SecondNature_map_profileReplaceAsk", there.name), function() return save(true) end) else return save(false) end
    end, false, Options.LONGEST_NAME)
end

-- Reads Zomboid/Lua/SecondNature/map/import-profiles.txt, says what it would add, and adds it on yes.
function Game.importProfiles()
    if Work.busy("map.importProfiles") then return end
    local where = FOLDER .. PROFILES_IN
    local read, rout = Files.readFileJob(PROFILES_IN, Options.MOST_PROFILES + 100)
    Work.now("map.importProfiles", read, function()
        local rows, why, unreadable = rout.rows, rout.why, rout.bad
        if not rows then
            local key = why == "missing" and "UI_SecondNature_map_importMissing" or (why == "cut short" and "UI_SecondNature_map_importCut" or "UI_SecondNature_map_importTooLong")
            log:event("export", { what = "profiles not imported", why = why, file = where })
            Ask.tell("profiles.import", getText(key, where))
            return
        end
        local plan, refused = Options.importPlan(rows, unreadable)
        if not plan then
            log:event("export", { what = "profiles not imported", why = refused, file = where })
            Ask.tell("profiles.import", getText(refused == "newer" and "UI_SecondNature_map_profilesImportNewer" or "UI_SecondNature_map_profilesImportNotOurs"))
            return
        end
        if #plan.add == 0 then
            Ask.tell("profiles.import", getText("UI_SecondNature_map_profilesImportNothing", tostring(plan.bad), tostring(plan.over)))
            return
        end
        Ask.confirm("profiles.import", getText("UI_SecondNature_map_profilesImportAsk", tostring(#plan.add), tostring(plan.renamed), tostring(plan.bad), tostring(plan.over)), function()
            local ok, why = Options.importApply(plan)
            if not ok then Ask.tell("profiles.import", getText("UI_SecondNature_map_profileRefused_" .. string.gsub(why or "not saved", " ", "_"))) end
            return ok
        end)
    end)
end

end
