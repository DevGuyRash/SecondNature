-- Lab-only UX-06/SYS-09: server policy, profile layers and settings-file privacy.
-- Run: tools/lab.py --root R lua - < lab/serverprofiles.lua
-- SETUP: changes only a lab world's settings and its private lab-cache profiles.
-- Run once with Map.MapAllKnown=true, then on the same cache with it false.
-- Set SERVERBATCH_PRIVATE to literal lab account/server/address tokens before running;
-- tokens are never printed. No identity getters are used. Allowed profile stays for phase two.
if not isClient() then return "FAIL client expected true; measured false" end
local O = require "KnoxAtlas/Options"
local S = require "KnoxAtlas/Store"
local out = {}
local function check(name, got, want)
    out[#out + 1] = string.format("%s: expected %s; measured %s %s", name, tostring(want), tostring(got), got == want and "OK" or "FAIL")
end
if not O.worldLoaded or not O.profilesLoaded then return "BLOCKED: wait for settings and profiles to load" end
local option = getSandboxOptions():getOptionByName("Map.MapAllKnown")
if not option then return "BLOCKED: Map.MapAllKnown missing" end
local allowed = option:getValue() == true
check("policy follows server", O.allowed("unexplored"), allowed)
local name = allowed and "ServerBatch Allowed" or "ServerBatch Forbidden"
if O.findProfile(name) then return "BLOCKED: reserved profile already exists; use a fresh lab cache or delete it through Options.deleteProfile" end
-- SETUP: exercise one setting through the public setters. This batch owns these lab values.
O.set("arrive", 15)
O.set("arrive", 30, "world")
O.set("arrive", 45, "session")
check("session precedence", O.get("arrive"), 45)
check("session source", O.source("arrive"), "session")
O.unsetSession("arrive")
check("world precedence", O.get("arrive"), 30)
check("world source", O.source("arrive"), "world")
O.unsetWorld("arrive")
check("page precedence", O.get("arrive"), 15)
check("page source", O.source("arrive"), "page")
local ok = O.set("unexplored", true, "session")
check("reveal setter accepted", ok, allowed)
check("effective reveal", O.get("unexplored"), allowed)
local p, why = O.saveProfile(name)
if not p then return table.concat(out, "\n") .. "\nFAIL saveProfile: " .. tostring(why) end
check("saved reveal field", p.values.unexplored, allowed and true or nil)
local loaded = S.load("shared/profiles")
local found = nil
for _, row in ipairs(loaded or {}) do if row.name == name then found = row end end
check("profile read back", found ~= nil, true)
check("disk reveal field", found and found.values and found.values.unexplored, allowed and true or nil)
if not allowed then
    local previous = O.findProfile("ServerBatch Allowed")
    check("allowed profile survived restart", previous ~= nil, true)
    if previous then
        local plan = O.profilePlan(previous, "session")
        local reason, applied = nil, false
        for _, row in ipairs(plan.flagged) do if row.id == "unexplored" then reason = row.why end end
        for _, row in ipairs(plan.apply) do if row.id == "unexplored" then applied = true end end
        check("retained reveal flag", reason, "not allowed")
        check("reveal in apply list", applied, false)
    end
end
-- Only arrive differs: exercise session and page too, with one change each and undo.
local single = { name = "ServerBatch Layer", values = { arrive = 45 } }
local sessionPlan = O.applyProfile(single, "session")
check("session profile changes", sessionPlan and #sessionPlan.changes, 1)
check("session profile applied", O.get("arrive"), 45)
check("session profile source", O.source("arrive"), "session")
O.undoProfile()
check("session undo", O.get("arrive"), 15)
single.values.arrive = 30
local pagePlan = O.applyProfile(single, "page")
check("page profile changes", pagePlan and #pagePlan.changes, 1)
check("page profile applied", O.get("arrive"), 30)
O.undoProfile()
check("page undo", O.get("arrive"), 15)
-- The world application writes one value, changes one, then undoes it.
local plan = O.applyProfile({ name = "ServerBatch Layer", values = { arrive = 30 } }, "world")
check("world profile writes", plan and #plan.apply, 1)
check("world profile changes", plan and #plan.changes, 1)
check("world applied", O.get("arrive"), 30)
O.undoProfile()
check("undo back to page", O.get("arrive"), 15)
-- SETUP: leave a known world setting on disk for the privacy scan and reconnect check.
O.set("arrive", 30, "world")
check("save world settings", O.saveWorld(), true)
local tokens = SERVERBATCH_PRIVATE
if type(tokens) ~= "table" or #tokens < 3 then
    out[#out + 1] = "BLOCKED privacy: provide at least account, server name and address as SERVERBATCH_PRIVATE"
else
    for _, file in ipairs({ "settings.txt", "settings.new.txt" }) do
        local reader = getFileReader(S.root .. S.world .. "/" .. file, false)
        local hits, lines = 0, 0
        if reader then
            while true do
                local line = reader:readLine()
                if not line then break end
                lines = lines + 1
                for _, token in ipairs(tokens) do
                    if type(token) ~= "string" or token == "" then hits = hits + 1
                    elseif line:find(token, 1, true) then hits = hits + 1 end
                end
            end
            reader:close()
        end
        check(file .. " readable", lines > 0, true)
        check(file .. " identity token hits", hits, 0)
    end
end
return table.concat(out, "\n")
