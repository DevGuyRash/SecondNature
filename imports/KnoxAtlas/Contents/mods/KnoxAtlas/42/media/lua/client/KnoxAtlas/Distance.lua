local Distance = {}

local systems = {
    tiles={scale=1,unit="tiles"},
    metric={scale=1,unit="m",largeAt=1000,largeDivisor=1000,largeUnit="km"},
    imperial={scale=1/0.3048,unit="ft",largeAt=5280,largeDivisor=1609.344,largeUnit="mi"}
}

function Distance.format(tiles,preference,conversionKnown)
    if type(tiles)~="number" or tiles~=tiles or tiles<0 or tiles==math.huge then return nil end
    local system=systems[conversionKnown and preference or "tiles"] or systems.tiles
    local value=tiles*system.scale
    if value==math.huge then return nil end
    if system.largeAt and value>=system.largeAt then
        local tenths=math.floor(tiles/system.largeDivisor*10+0.5)
        return tostring(math.floor(tenths/10)).."."..tostring(tenths%10),system.largeUnit
    end
    return tostring(math.floor(value+0.5)),system.unit
end

return Distance
