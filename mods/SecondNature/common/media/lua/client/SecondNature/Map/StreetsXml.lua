-- A map's streets.xml read a line at a time, so that reading it never takes a step longer than the rest of the work.
-- The engine reads the whole file in one call (WorldMap.addStreetData -> WorldMapStreets.getOrCreateData -> WorldMapStreetsXML.read, a
-- DOM parse by PZXmlUtil.parseXml: 93 to 104 ms in the game, lab batch 3). This reads the file the way javap shows WorldMapStreetsXML (42.22.2)
-- reads it, but it is STRICT, not general: it accepts the one shape the game's own file has and nothing else, and gives anything else up
-- (`fallback`, with `why`), so that the engine reads the file and says what is wrong with it. It does not say what is wrong itself.
--
-- The shape it accepts, line by line, each line read on its own (nothing is joined across lines, nothing is searched in what came before):
--   - blank lines, and a line that is one whole comment, "<!-- ... -->" (its text without "--" and not ending in "-"), anywhere before the root closes;
--   - as the first line only, from its first byte, optionally, the declaration `<?xml version="1.0"?>` or `<?xml version="1.0" encoding="UTF-8"?>` (any other declaration or
--     encoding is the engine's);
--   - `<streets version="1">`, then for each street `<street name="..." width="...">`, then `<points>`, then a `<point x="..." y="..."/>` for each point
--     (at least one), then `</points>`, then `</street>`; then `</streets>`; and after it only blank lines and comments;
--   - each tag whole on its line, one to a line, with white space before and after it and nothing else; each attribute `name="value"` with double quotes
--     and a space before it, from the element's own set (streets: version; street: name, width; point: x, y; points: none), each at most once;
--   - values with no `<`, `>`, `&` or control character, no byte above 127 (UTF-8, a byte order mark), and a street name that is not only white space;
--   - `version` the plain digits 1; `width` plain decimal digits (an int out of range is 5, as in Java; missing is 5); `x` and `y` plain decimal digits
--     with an optional sign and fraction (missing is 0): anything else ("12000f", "0x10", " 12 ", "1e5", "NaN") is the engine's.
-- What it adds to the engine's own reading, nothing; where it accepts, it gives what the engine gives, with these differences, none detected:
--   - a point is the Lua number written, where the engine keeps a 32-bit float (a point written 11547.9 is 11547.900390625 there: 0.0004 tile);
--   - a number too large or too small for a float is the number here and infinity or 0 there.
-- A pending construct never grows past one line, and the work of a line is the length of the line. Plain Lua, tested outside the game.
local StreetsXml = {}
StreetsXml.__index = StreetsXml

-- `onStreet(name, width, pts)` is called for each street read; pts is { x1, y1, x2, y2, ... }.
function StreetsXml.new(onStreet)
    return setmetatable({ onStreet = onStreet, state = "start", street = nil, fallback = false, why = nil, streets = 0, lines = 0 }, StreetsXml)
end

-- Not read as the engine would: the caller reads the file with the engine, and is told why.
function StreetsXml:giveUp(why)
    if not self.fallback then self.fallback, self.why = true, why end
end

local ATTRIBUTES = {
    streets = { version = true },
    street = { name = true, width = true },
    points = {},
    point = { x = true, y = true },
}

-- The attributes of a tag's text after its name: { name = value }, or nil (and the reason) where it is not exactly ` name="value"` any number of
-- times, from the element's own set, each once, ending in nothing or `/`.
local function attributes(element, text)
    local out, at, n = {}, 1, #text
    while at <= n do
        local from, to, name, value = string.find(text, '^ +([%a_]+)="([^"<>&%c]*)"', at)
        if not from then break end
        if not ATTRIBUTES[element][name] then return nil, "an attribute it does not know (" .. element .. " " .. name .. ")" end
        if out[name] ~= nil then return nil, "an attribute twice (" .. element .. " " .. name .. ")" end
        out[name] = value
        at = to + 1
    end
    local rest = string.sub(text, at)
    if rest ~= "" and rest ~= "/" and rest ~= " /" then return nil, "a tag of a shape it does not read: " .. string.sub(text, 1, 40) end
    return out, nil, rest ~= ""
end

local INT_MAX, INT_MIN = 2147483647, -2147483648
local function number(text, kind, default)
    if text == nil or text == "" then return default end
    if kind == "int" then
        if string.find(text, "^%d+$") then
            local n = tonumber(text)
            if n > INT_MAX or n < INT_MIN then return default end
            return n
        end
        return nil
    end
    if string.find(text, "^[+-]?%d+%.?%d*$") or string.find(text, "^[+-]?%.%d+$") then return tonumber(text) end
    return nil
end

-- One line of the file, as read (no line break). Does its work on this line alone.
function StreetsXml:line(text)
    if self.fallback then return end
    self.lines = self.lines + 1
    if string.find(text, "\0", 1, true) or string.find(text, "[\1-\8\11\12\14-\31\127]") then return self:giveUp("a control character") end
    -- Not "[\128-\255]": the game's Lua reads a source file as text, so those escapes are not the bytes in a pattern there and a byte above 127 would pass.
    if string.find(text, "[^\1-\127]") then return self:giveUp("a byte above 127 (UTF-8 or a byte order mark)") end
    local trimmed = string.match(text, "^%s*(.-)%s*$")
    if trimmed == "" then return end
    local state = self.state
    -- A comment: one whole line.
    if string.sub(trimmed, 1, 4) == "<!--" then
        if string.sub(trimmed, -3) == "-->" and #trimmed >= 7 and not string.find(string.sub(trimmed, 5, -4), "--", 1, true)
            and string.sub(trimmed, -4, -4) ~= "-" then return end
        return self:giveUp("a comment that is not one whole line")
    end
    if state == "after" then return self:giveUp("something after the root element closes") end
    -- The declaration: the first line only.
    if string.sub(trimmed, 1, 5) == "<?xml" then
        -- From byte 1 of the file (XML allows nothing before it), so the line as it is, not trimmed; white space after it is allowed.
        if self.lines == 1 and (string.find(text, '^<%?xml version="1.0"%?>%s*$') or string.find(text, '^<%?xml version="1.0" encoding="UTF%-8"%?>%s*$')) then return end
        return self:giveUp("a declaration it does not read: " .. string.sub(trimmed, 1, 50))
    end
    local closing, name, rest = string.match(trimmed, "^<(/?)(%a+)([^<>]*)>$")
    if not name then return self:giveUp("a line that is not one whole tag: " .. string.sub(trimmed, 1, 40)) end
    if closing == "/" then
        if rest ~= "" then return self:giveUp("a closing tag of a shape it does not read") end
        if name == "streets" and state == "streets" then self.state = "after"
        elseif name == "street" and state == "afterPoints" then
            self.state = "streets"
            local s = self.street
            self.street = nil
            self.streets = self.streets + 1
            self.onStreet(s.name, s.width, s.pts)
        elseif name == "points" and state == "points" then
            if #self.street.pts == 0 then return self:giveUp("a street with no points") end
            self.state = "afterPoints"
        else return self:giveUp("a closing tag where the file does not have one: </" .. name .. ">") end
        return
    end
    if not ATTRIBUTES[name] then return self:giveUp("an element it does not know: <" .. name .. ">") end
    local attrs, why, selfClosing = attributes(name, rest)
    if not attrs then return self:giveUp(why) end
    if name == "streets" and state == "start" and not selfClosing then
        if attrs.version ~= "1" then return self:giveUp("a version that is not the plain digits 1") end
        self.state = "streets"
    elseif name == "street" and state == "streets" and not selfClosing then
        local width = number(attrs.width, "int", 5)
        if width == nil then return self:giveUp('a number it cannot be sure of (width="' .. tostring(attrs.width):sub(1, 30) .. '")') end
        if attrs.name == nil or string.find(attrs.name, "^%s*$") then return self:giveUp("a street with no name") end
        self.street = { name = attrs.name, width = width, pts = {} }
        self.state = "street"
    elseif name == "points" and state == "street" and not selfClosing then
        self.state = "points"
    elseif name == "point" and state == "points" and selfClosing then
        local x, y = number(attrs.x, "float", 0), number(attrs.y, "float", 0)
        if x == nil then return self:giveUp("a number it cannot be sure of (x=\"" .. tostring(attrs.x):sub(1, 30) .. "\")") end
        if y == nil then return self:giveUp("a number it cannot be sure of (y=\"" .. tostring(attrs.y):sub(1, 30) .. "\")") end
        local pts = self.street.pts
        pts[#pts + 1], pts[#pts + 2] = x, y
    else
        return self:giveUp("a tag where the file does not have one: <" .. name .. ">")
    end
end

-- The end of the file: not the shape (and so the engine's) where the root did not close.
function StreetsXml:finish()
    if self.fallback then return end
    if self.state ~= "after" then self:giveUp(self.state == "start" and "no root element" or "the file ends before the root element closes") end
end

return StreetsXml
