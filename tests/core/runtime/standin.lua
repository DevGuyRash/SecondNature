-- A minimal stand-in for Runtime/Log until the real one is in use by these suites: the part of its contract the
-- runtime services rely on. `guard` returns all of fn's results, or nothing on an error (recording it) and,
-- after three failures at one site, rests that site. `module(id)` records event/warn/error calls.
local function pack(...) return { n = select("#", ...), ... } end

return function()
    local L = { faults = {}, failures = {}, rested = {}, lines = {} }
    function L.guard(site, fn, ...)
        if L.rested[site] then return end
        local r = pack(pcall(fn, ...))
        if not r[1] then
            L.faults[#L.faults + 1] = site
            L.failures[site] = (L.failures[site] or 0) + 1
            if L.failures[site] >= 3 then L.rested[site] = true end
            return
        end
        return unpack(r, 2, r.n)
    end
    function L.module(id)
        local m = {}
        for _, level in ipairs({ "event", "warn", "error" }) do
            m[level] = function(name, fields) L.lines[#L.lines + 1] = { id = id, level = level, name = name, fields = fields } end
        end
        return m
    end
    function L.count(level, name)
        local n = 0
        for _, line in ipairs(L.lines) do if line.level == level and (not name or line.name == name) then n = n + 1 end end
        return n
    end
    package.preload["SecondNature/Core/Runtime/Log"] = function() return L end
    package.loaded["SecondNature/Core/Runtime/Log"] = nil
    return L
end
