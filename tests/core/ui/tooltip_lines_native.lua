-- The card's wrap of a tooltip layout row's setters (Tooltip/Lines.wrapLayoutItem) against the game's own Java class,
-- ObjectTooltip.LayoutItem, as Kahlua exposes it (tools/NativeTooltipCheck.java runs this). The game finds a Java method by how
-- many arguments it is given: setLabel and setValue take five, setValueRight two, setValueRightNoPlus one (a float or an int). A wrapper
-- that passes one nil more breaks the setter for every mod, for the rest of the session. Run only in that check.
local layout = newLayout()
local item = layout:addItem()
local index = getmetatable(item).__index
assert(type(index) == "table", "the row's class has methods Lua can wrap")

local function calls(row)
    row:setLabel("Label", 1, 1, 1, 1)
    row:setValue("Value", 0.5, 0.5, 0.5, 1)
    row:setValueRight(5, true)
    row:setValueRight(-2, false)
    row:setValueRightNoPlus(2.5)
    row:setValueRightNoPlus(3)
end
calls(layout:addItem()) -- as the game takes them, before anything is wrapped

local Lines = require "SecondNature/Core/UI/Tooltip/Lines"
Lines.wrapLayoutItem(index)
assert(index.setValueRight ~= nil and index.setValueRightNoPlus ~= nil, "the setters are still there")
calls(layout:addItem()) -- and after: no extra argument reaches Java
print("PASS the wrapped layout setters take what the game's Java takes")
