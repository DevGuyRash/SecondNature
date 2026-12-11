-- The HUD's body figures: every body part the game has a mask for, in both
-- figures, each box inside the canvas, and the image files shipped.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
local Regions = require "SecondNature/Autopilot/Hud/BodyRegions"
-- The game's BodyPartType values a survivor can be hurt on (front view).
local parts = {"Head", "Neck", "Torso_Upper", "Torso_Lower", "Groin", "UpperArm_R", "ForeArm_R", "Hand_R",
    "UpperArm_L", "ForeArm_L", "Hand_L", "UpperLeg_R", "LowerLeg_R", "Foot_R", "UpperLeg_L", "LowerLeg_L", "Foot_L"}
local width, height = Regions.canvas[1], Regions.canvas[2]
-- The game's Kahlua has no io library: there the files are checked by the release tests instead.
local function exists(path)
    if not (io and io.open) then return true end
    local f = io.open(path, "rb"); if f then f:close(); return true end return false
end
local base = "mods/SecondNature/common/media/ui/SecondNature/hud/"
for _, figure in ipairs({"male", "female"}) do
    local boxes = Regions[figure]
    assert(boxes, figure)
    assert(exists(base .. figure .. "/body.png") and exists(base .. figure .. "/outline.png"), figure .. " body and outline")
    for _, name in ipairs(parts) do
        local box = boxes[name]
        assert(box, figure .. " " .. name)
        local x, y, w, h = box[1], box[2], box[3], box[4]
        assert(x >= 0 and y >= 0 and w > 0 and h > 0 and x + w <= width and y + h <= height, figure .. " " .. name .. " inside the canvas")
        assert(exists(base .. figure .. "/" .. name .. ".png"), figure .. " " .. name .. ".png")
    end
    -- The survivor's right is on the viewer's left, as in the game's Health panel.
    assert(boxes.Hand_R[1] < boxes.Hand_L[1] and boxes.Foot_R[1] < boxes.Foot_L[1], figure .. " sides")
    -- Head above neck above torso above groin above legs above feet.
    assert(boxes.Head[2] < boxes.Neck[2] and boxes.Neck[2] < boxes.Torso_Upper[2] and boxes.Torso_Lower[2] < boxes.Groin[2]
        and boxes.Groin[2] < boxes.UpperLeg_R[2] and boxes.UpperLeg_R[2] < boxes.LowerLeg_R[2] and boxes.LowerLeg_R[2] < boxes.Foot_R[2], figure .. " order")
end
print("HUD regions PASS")
