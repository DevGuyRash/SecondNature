local Numbers = {}

local function digit(byte)
    return byte and byte >= 48 and byte <= 57
end

local function token(text)
    if #text > 128 then return false end
    local index = text:byte(1) == 45 and 2 or 1
    local first = index
    while digit(text:byte(index)) do index = index + 1 end
    if index == first or text:byte(first) == 48 and index > first + 1 then return false end
    if text:byte(index) == 46 then
        index = index + 1
        first = index
        while digit(text:byte(index)) do index = index + 1 end
        if index == first then return false end
    end
    local exponent = text:byte(index)
    if exponent == 69 or exponent == 101 then
        index = index + 1
        local sign = text:byte(index)
        if sign == 43 or sign == 45 then index = index + 1 end
        first = index
        while digit(text:byte(index)) do index = index + 1 end
        if index == first then return false end
    end
    return index > #text
end

function Numbers.text(value)
    if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
        return nil, "non-finite number"
    end
    if value == 0 then return "0" end
    local text = tostring(value)
    if not token(text) then return nil, "non-JSON numeric locale" end
    if tonumber(text) ~= value then
        text = string.format("%.17g", value)
        if not token(text) then return nil, "non-JSON numeric locale" end
    end
    if tonumber(text) ~= value then return nil, "number text loses precision" end
    return text
end

return Numbers
