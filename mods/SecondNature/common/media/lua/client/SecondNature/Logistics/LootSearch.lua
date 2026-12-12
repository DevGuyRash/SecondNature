local Describe = require "SecondNature/Logistics/Describe"
local Name = require "SecondNature/Core/Items/Name"
local Regex = require "SecondNature/Core/Lang/Regex"
local Safe = require "SecondNature/Core/Lang/Safe"
local Text = require "SecondNature/Core/Lang/Text"

local LootSearch = {radius = {min = 1, max = 30, default = 10}}
local previous, compiled

function LootSearch.compile(text)
    if type(text) ~= "string" or not text:find("%S") then return nil, "Enter a name, tag or category" end
    if text == previous then return compiled end
    local value = Text.trim(text)
    local matcher
    if value:sub(1, 1) == "/" then
        if value:sub(-1) ~= "/" then return nil, "End the pattern with /" end
        local pattern, why = Regex.compile(value:sub(2, -2))
        if not pattern then return nil, "Invalid pattern: " .. why end
        matcher = function(field) return pattern:matches(Text.lower(field)) == true end
    else
        if #value > 256 then return nil, "Use at most 256 characters" end
        local terms = Text.split(Text.lower(value), ",")
        if #terms > 16 then return nil, "Use at most 16 search terms" end
        for i, term in ipairs(terms) do
            terms[i] = Text.trim(term)
            if terms[i] == "" then return nil, "Enter a term between commas" end
        end
        matcher = function(field)
            local lower = Text.lower(field)
            for _, term in ipairs(terms) do
                if lower:find(term, 1, true) then return true end
            end
            return false
        end
    end
    previous, compiled = text, matcher
    return matcher
end

function LootSearch.matches(text, graph, descriptor, item)
    local match = LootSearch.compile(text)
    if not match or not descriptor then return false end
    local kind, category = descriptor.fullType, descriptor.categoryId
    if match(kind) or match(Name.of(item, nil, true) or Name.ofType(kind)) then return true end
    if category and (match(category:sub(8)) or match(Describe.category(category))) then return true end
    for _, id in ipairs(graph:customMatches(descriptor)) do
        if match(graph.byId[id].name) then return true end
    end
    local script = Safe.call(item, "getScriptItem") or Safe.read(function() return getScriptManager():getItem(kind) end)
    local raw = {}
    local tags = Safe.try(Name.tagWords, script or item, raw)
    for _, tag in ipairs(tags or {}) do if match(tag) then return true end end
    for _, tag in ipairs(raw) do if match(tag) then return true end end
    return false
end

return LootSearch
