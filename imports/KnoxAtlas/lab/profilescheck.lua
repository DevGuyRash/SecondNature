-- Developer-only, never shipped. Settings in layers and settings profiles (Options) in the running game, where the Mod Options page
-- is the game's own (PZAPI.ModOptions) and the files are written by its file writer: values set on the page, for this world and for
-- this session; a profile saved from them and read back from Zomboid/Lua/KnoxAtlas/shared/profiles.txt; applied to each layer and
-- undone; exported and read back as an import. Every setting it touches is put back and the profiles it made are deleted at the end.
-- It changes the settings and the profiles file: run it only in a lab.
--   tools/lab.py --root DIR lua - --timeout 300 < lab/profilescheck.lua
local Options = require "KnoxAtlas/Options"
local Store = require "KnoxAtlas/Store"
local out = {}
local function say(fmt, ...) out[#out + 1] = string.format(fmt, ...) end
local function state(id) return tostring(Options.get(id)) .. "@" .. Options.source(id) end
local was = { arrive = Options.get("arrive"), voice = Options.get("voice"), pins = Options.get("pins"), labels = Options.get("labels") }

-- Layers.
Options.set("arrive", 30)
Options.set("voice", false, "world")
Options.set("pins", 30, "session")
say("layers: arrive %s, voice %s, pins %s (want 30@page, false@world, 30@session)", state("arrive"), state("voice"), state("pins"))

-- A profile from the values in force, read back from its file.
local p, why = Options.saveProfile("Lab A")
local lines, reader = {}, getFileReader("KnoxAtlas/shared/profiles.txt", false)
if reader then
    while true do local line = reader:readLine() if not line then break end lines[#lines + 1] = line end
    reader:close()
end
local text = table.concat(lines, "\n")
say("saved: %s %s; the file has %d lines, ends with the marker %s, holds Lab A %s, arrive 30 %s, pins 30 %s, no key %s",
    tostring(p ~= nil), tostring(why), #lines, tostring(lines[#lines] == "#end"), tostring(text:find('"name":"Lab A"', 1, true) ~= nil),
    tostring(text:find('"arrive":30', 1, true) ~= nil), tostring(text:find('"pins":30', 1, true) ~= nil), tostring(text:find('"key"', 1, true) == nil))

-- Back to plain values, then the profile applied to each layer.
Options.set("arrive", 15) Options.unsetWorld("voice") Options.unsetSession("pins")
say("cleared: arrive %s, voice %s, pins %s", state("arrive"), state("voice"), state("pins"))
local plan = Options.applyProfile(p, "session")
say("session (only what differs is written): %d written, %d changed; arrive %s, voice %s, pins %s (want 30, false, 30 all @session)", #plan.apply, #plan.changes, state("arrive"), state("voice"), state("pins"))
local here = tostring(getWorld():getWorld())
Options.loadWorld(here)
say("the same world loaded again (as Start over does): arrive %s, pins %s, undo kept %s (want 30@session, 30@session, true)", state("arrive"), state("pins"), tostring(Options.lastApplied ~= nil))
Options.loadWorld(here .. "-elsewhere")
Options.loadWorld(here)
say("another world loaded, then this one: arrive %s, pins %s, undo kept %s (want 15, 60, false)", state("arrive"), state("pins"), tostring(Options.lastApplied ~= nil))
plan = Options.applyProfile(p, "world")
local own = 0
for _ in pairs(Options.world) do own = own + 1 end
say("world: %d written, %d changed, %d flagged (the settings the same in every world); this world's own values %d; arrive %s, voice %s, results %s (want 3, 3, 5, 3, 30@world, false@world, 60@page)",
    #plan.apply, #plan.changes, #plan.flagged, own, state("arrive"), state("voice"), state("results"))
Options.undoProfile()
say("world undone: arrive %s, voice %s", state("arrive"), state("voice"))
Options.set("labels", false) Options.set("labels", false, "world")
plan = Options.applyProfile(p, "page")
say("page: %d changed, %d held by this world; arrive %s, labels %s (want 30@page, false@world)", #plan.changes, #plan.held, state("arrive"), state("labels"))
Options.undoProfile()
Options.unsetWorld("labels") Options.set("labels", was.labels)
say("page undone: arrive %s", state("arrive"))

-- Exported and read back as an import.
local name = string.format("profiles-lab-%d.txt", getTimestamp())
local written = Store.writeFile(name, Options.exportRows(false))
local rows = Store.readFile(name, 200)
local import = rows and Options.importPlan(rows)
say("export written %s; read back %d rows; import would add %d, renamed %d (the name is taken), bad %d", tostring(written), rows and #rows or -1,
    import and #import.add or -1, import and import.renamed or -1, import and import.bad or -1)

-- Put back.
Options.deleteProfile(p)
Options.set("arrive", was.arrive) Options.set("voice", was.voice) Options.set("pins", was.pins)
say("put back: arrive %s, voice %s, pins %s; profiles left %d", state("arrive"), state("voice"), state("pins"), #Options.profiles)
return table.concat(out, "\n")
