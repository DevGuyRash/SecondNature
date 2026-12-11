-- String helpers.
local Text = {}

-- Lower case text of anything (nil and numbers included).
function Text.lower(s) return string.lower(tostring(s)) end

-- A number to `digits` places (2 unless given) without the zeros the places leave at the end: 1.50 is "1.5", 2.00 is "2".
function Text.decimal(n, digits)
    return (string.format("%." .. (digits or 2) .. "f", n):gsub("(%..-)0+$", "%1"):gsub("%.$", ""))
end

function Text.trim(s)
    return (string.gsub(string.gsub(s, "^%s+", ""), "%s+$", ""))
end

-- Pieces between each plain (not pattern) `sep`, empty pieces kept. An empty separator splits nothing.
function Text.split(s, sep)
    local out, from = {}, 1
    if sep == nil or sep == "" then return { s } end
    while true do
        local a, b = string.find(s, sep, from, true)
        if not a then
            out[#out + 1] = string.sub(s, from)
            return out
        end
        out[#out + 1] = string.sub(s, from, a - 1)
        from = b + 1
    end
end

-- "west point" as "West point".
function Text.capital(s)
    return string.upper(string.sub(s, 1, 1)) .. string.sub(s, 2)
end

function Text.startsWith(s, prefix) return string.sub(s, 1, #prefix) == prefix end

-- Text safe to hand to ISRichTextPanel and ISToolTip.description. Those read "<...>" as a command and decode only
-- &lt; and &gt; (not &amp;), so only < and > are escaped; a newline is the panel's own " <LINE> "; returns dropped.
function Text.escapeRich(text)
    local s = tostring(text or "")
    s = string.gsub(s, "<", "&lt;")
    s = string.gsub(s, ">", "&gt;")
    s = string.gsub(s, "\r", "")
    s = string.gsub(s, "\n", " <LINE> ")
    return s
end

return Text
