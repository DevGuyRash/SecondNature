local marker = "KNOXATLAS_PROBE"
local pending = {}
local counts = {}
local sequence = 0
local session = tostring(getTimestampMs and getTimestampMs() or 0)
local candidates = {
    "httpRequest", "sendHTTPRequest", "downloadFile", "HttpRequest",
    "newHTTPRequest", "fetch", "java", "luajava", "getPublicServersList",
    "getUrlInputStream", "openUrl", "getSteamWorkshopItemDetails",
    "getFileWriter", "getGameVersion", "isClient", "isServer"
}

local function quote(value)
    local text = tostring(value):gsub("[\\\"%z\1-\31]", function(char)
        if char == "\\" then return "\\\\" end
        if char == '"' then return '\\"' end
        return string.format("\\u%04x", string.byte(char))
    end)
    return '"' .. text .. '"'
end

local function scalarCall(name)
    if type(_G[name]) ~= "function" then return "null" end
    local ok, value = pcall(_G[name])
    if not ok then return "null" end
    if type(value) == "boolean" then return tostring(value) end
    if type(value) == "number" then return string.format("%.0f", value) end
    return quote(value)
end

local function observe(event, persist)
    counts[event] = (counts[event] or 0) + 1
    if counts[event] > 8 or sequence >= 64 then return end
    sequence = sequence + 1
    local globals = {}
    for _, name in ipairs(candidates) do
        globals[#globals + 1] = quote(name) .. ":" .. quote(type(_G[name]))
    end
    local line = '{"marker":' .. quote(marker)
        .. ',"schema_version":1,"event":' .. quote(event)
        .. ',"sequence":' .. tostring(sequence) .. ',"session":' .. quote(session)
        .. ',"client":' .. scalarCall("isClient") .. ',"server":' .. scalarCall("isServer")
        .. ',"game_version":' .. scalarCall("getGameVersion")
        .. ',"timestamp_ms":' .. scalarCall("getTimestampMs")
        .. ',"globals":{' .. table.concat(globals, ",") .. '}}'
    print(marker .. " " .. line)
    pending[#pending + 1] = line
    if persist and type(getFileWriter) == "function" then
        local ok, failure = pcall(function()
            local writer = getFileWriter("KnoxAtlas/probe-observations.txt", true, true)
            if not writer then error("getFileWriter returned nil") end
            local written, writeFailure = pcall(function()
                writer:write(table.concat(pending, "\n") .. "\n")
            end)
            writer:close()
            if not written then error(writeFailure) end
            pending = {}
        end)
        if not ok then print(marker .. " persistence unavailable " .. tostring(failure)) end
    end
end

observe("client_lua_load", false)
for _, event in ipairs({"OnGameBoot", "OnMainMenuEnter", "OnGameStart", "OnCreatePlayer", "OnConnected"}) do
    local eventName = event
    if Events and Events[eventName] then
        Events[eventName].Add(function() observe(eventName, eventName ~= "OnGameBoot") end)
    else
        observe(eventName .. "_unavailable", false)
    end
end
