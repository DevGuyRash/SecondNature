-- Where a container is, for the supply scans: its own square or the square of the bag lying on the floor, and nothing for a car's
-- storage or a carried bag. (A vehicle part's container answers `getSquare` with the car's square, which would make a trunk, a
-- seat or a body's pockets look like a shelf on the floor; Supplies.sourceSquare has its own rules for those.)
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
local Grid = require "SecondNature/Autopilot/Grid"
local function check(ok, text) if not ok then error(text, 2) end end

local shelfSquare, bagSquare, carSquare = {name = "shelf"}, {name = "bag"}, {name = "car"}
local function container(fields)
    local c = {}
    function c:getSourceGrid() return fields.source end
    function c:getContainingItem() return fields.holder end
    function c:getSquare() return fields.square end   -- ItemContainer.getSquare: the car's for a vehicle part
    return c
end
check(Grid.containerSquare(container({source = shelfSquare})) == shelfSquare, "a shelf is on its own square")
local lying = {getWorldItem = function() return {getSquare = function() return bagSquare end} end}
check(Grid.containerSquare(container({holder = lying})) == bagSquare, "a bag lying on the floor is on its square")
check(Grid.containerSquare(container({square = carSquare})) == nil, "a car's storage is on no square of its own")
local carried = {getWorldItem = function() return nil end}
check(Grid.containerSquare(container({holder = carried})) == nil, "a carried bag is on none")
print("PASS where a container is")
