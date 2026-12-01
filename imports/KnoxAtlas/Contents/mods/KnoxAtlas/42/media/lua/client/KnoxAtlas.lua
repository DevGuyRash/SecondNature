-- KnoxAtlas: find things, go there, and remember what you saw.
if isServer() and not isClient() then return end
if KnoxAtlas and KnoxAtlas.loaded then return KnoxAtlas end

KnoxAtlas = { version = "2.4.2", loaded = true }

function KnoxAtlas.activeMods()
    local list, out = getActivatedMods(), {}
    for i = 0, list:size() - 1 do out[#out + 1] = tostring(list:get(i)) end
    return out
end

local Log = require "KnoxAtlas/Log"
require "KnoxAtlas/Snap"
local Options = require "KnoxAtlas/Options"

Log.guard("options", Options.register)
Log.guard("install", require("KnoxAtlas/Install").run)

return KnoxAtlas
