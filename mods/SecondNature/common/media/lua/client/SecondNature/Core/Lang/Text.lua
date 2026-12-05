-- String helpers.
local Text = {}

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

function Text.startsWith(s, prefix) return string.sub(s, 1, #prefix) == prefix end

-- Text safe to hand to ISRichTextPanel and ISToolTip.description. Those read "<...>" as a command and decode only
-- &lt; and &gt; (not &amp;), so only < and > are escaped; a newline is the panel's own " <LINE> "; returns dropped.
function Text.escapeRich(text)
    local s = tostring(text == nil and "" or text)
    s = string.gsub(s, "<", "&lt;")
    s = string.gsub(s, ">", "&gt;")
    s = string.gsub(s, "\r", "")
    s = string.gsub(s, "\n", " <LINE> ")
    return s
end

-- A folder-safe name for any text: every byte as four hex digits, in folders of 24 bytes ("/" between). This is
-- LootBox's former world folder name, kept exactly so that its saved data can be found again.
-- Non-ASCII text is read as the interpreter reads it (bytes in Lua, characters in Kahlua), as it was before.
function Text.hexKey(text)
    text = tostring(text)
    local codes = {}
    for index = 1, #text do codes[index] = string.format("%04x", string.byte(text, index)) end
    local hex = table.concat(codes)
    hex = string.gsub(hex, string.rep(".", 96), "%0/")
    hex = string.gsub(hex, "/$", "")
    return hex
end

return Text
