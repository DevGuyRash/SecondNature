package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
local stock = arg and arg[1]
if not loadUpstream and stock then
    function loadUpstream(name) return assert(loadfile(stock .. "/lua/" .. name))() end
end
-- The game's getText reads its text as a format string (Translator.getText -> String.format): a lone percent sign throws, which
-- in B42.22.2 broke Options.lua at load. Options > Mods passes every option's name, tooltip and choice through it.
function getText(value)
    assert(not tostring(value):find("%", 1, true), "getText would throw on a percent sign: " .. tostring(value))
    return value
end
local disk = {}
function getFileWriter(name, create, append)
    assert(name == "ModOptions.ini" and create and not append)
    disk = {}
    return {write=function(_, line) disk[#disk+1] = line:gsub("\r?\n$", "") end, close=function() end}
end
function getFileReader(name, create)
    assert(name == "ModOptions.ini" and create)
    local index = 0
    return {readLine=function() index=index+1;return disk[index] end, close=function() end}
end
luautils={split=function(line, separator)
    local out={}
    for part in line:gmatch("[^" .. separator .. "]+") do out[#out+1]=part end
    return out
end}
if loadUpstream then
    loadUpstream("client/PZAPI/ModOptions.lua")
else
    local records={}
    PZAPI={ModOptions={}}
    function PZAPI.ModOptions:getOptions(id) return records[id] end
    function PZAPI.ModOptions:create(id)
        local options={dict={}}
        records[id]=options
        function options:getOption(key) return self.dict[key] end
        function options:addDescription() end
        function options:addSlider(key,name,_,_,_,value,tooltip) getText(name);getText(tooltip or "");self.dict[key]={value=value};return self.dict[key] end
        function options:addTickBox(key,name,value,tooltip) getText(name);getText(tooltip or "");self.dict[key]={value=value};return self.dict[key] end
        options.addKeyBind=options.addTickBox
        function options:addComboBox(key, name, tooltip)
            getText(name);getText(tooltip or "")
            local option={id=key,name=name,tooltip=tooltip,values={},selected=1}
            function option:addItem(label) self.values[#self.values+1]=getText(label) end
            function option:getValue() return self.selected end
            function option:setValue(value) self.selected=value end
            self.dict[key]=option
            return option
        end
        return options
    end
end
package.loaded["PZAPI/ModOptions"]=true
local Options=require "SecondNature/Autopilot/Options"
Options.awayMs() -- the first read builds the page from the module's schema
local modes=PZAPI.ModOptions:getOptions("SecondNature")
local away=modes:getOption("autopilot.recoveryAway")
assert(away:getValue()==2 and Options.awayMs()==15000 and Options.awayLabel()=="15 seconds")
for index,seconds in ipairs({60,15,300,600,180}) do
    away:setValue(index)
    assert(Options.awayMs()==seconds*1000 and away.values[index]==Options.awayLabel())
end
away:setValue(2)
local groups={
    {"recovery","Autopilot / relief"},
    {"capped","Capped practice"},
    {"rotation","Train Both"},
}
local function rows(kind)
    if kind=="meditation" then
        return "MindfulnessTier","Mindfulness", {"No minimum","Mindfulness (level 3)","Strong Mindfulness (level 6)","Perfect Mindfulness (level 10)"}
    end
    return "YogaZenTier","Yoga Zen", {"No minimum","Zen I (level 1)","Zen II (level 3)","Zen III (level 3)","Zen IV (level 6)"}
end
for _, group in ipairs(groups) do
    for _, kind in ipairs({"meditation","yoga"}) do
        local suffix, label, expected=rows(kind)
        local option=assert(modes:getOption("autopilot."..group[1]..suffix))
        assert(option.name == group[2] .. ": minimum " .. label)
        assert(option.tooltip:find("highest unlocked tier",1,true))
        assert(#option.values==#expected)
        for i,value in ipairs(expected) do assert(option.values[i]==value) end
        assert(Options.minimumTier(group[1],kind)==#expected-1)
    end
end
modes:getOption("autopilot.recoveryMindfulnessTier"):setValue(3)
modes:getOption("autopilot.cappedYogaZenTier"):setValue(2)
modes:getOption("autopilot.cappedMindfulnessTier"):setValue(1)
modes:getOption("autopilot.rotationYogaZenTier"):setValue(5)
assert(Options.minimumTier("recovery","meditation")==2 and Options.minimumTier("recovery","yoga")==4)
assert(Options.minimumTier("capped","meditation")==0 and Options.minimumTier("capped","yoga")==1)
assert(Options.minimumTier("rotation","meditation")==3 and Options.minimumTier("rotation","yoga")==4)
assert(Options.minimumTier("invalid","yoga")==0 and Options.minimumTier("rotation","invalid")==0)
if loadUpstream then
    PZAPI.ModOptions:save()
    local saved=table.concat(disk,"\n")
    assert(saved:find("combobox|SecondNature|autopilot.recoveryMindfulnessTier|3",1,true))
    assert(saved:find("combobox|SecondNature|autopilot.cappedYogaZenTier|2",1,true))
    assert(saved:find("combobox|SecondNature|autopilot.rotationYogaZenTier|5",1,true))
    modes:getOption("autopilot.recoveryMindfulnessTier"):setValue(1)
    modes:getOption("autopilot.cappedYogaZenTier"):setValue(1)
    modes:getOption("autopilot.rotationYogaZenTier"):setValue(1)
    modes:getOption("autopilot.cappedMindfulnessTier"):setValue(4)
    PZAPI.ModOptions:load()
    assert(Options.minimumTier("capped","meditation")==0, "an explicitly saved No minimum overrides the default")
    assert(Options.minimumTier("recovery","meditation")==2 and Options.minimumTier("capped","yoga")==1)
    assert(Options.minimumTier("rotation","yoga")==4)
    print("PASS installed stock Mod Options round-trip (in-memory, never writes player settings)")
end
for _, invalid in ipairs({false,0,-1,5.9,99,"missing",0/0,math.huge}) do
    modes:getOption("autopilot.rotationYogaZenTier"):setValue(invalid)
    assert(Options.minimumTier("rotation","yoga")==0, "bad stored value must switch off")
end
print("PASS six separate native combo definitions, stable ordering and highest-tier defaults that preserve explicit No minimum")

-- A session override of a choice is what Autopilot behaves by and what the window shows (Settings.get, not the stored position).
do
    local Settings = require "SecondNature/Core/Data/Settings"
    assert(Options.outdoorTrips() == "quiet" and Options.choiceIndex("outdoorTrips") == 1, "stored default")
    Settings.override("autopilot.outdoorTrips", "never")
    assert(Options.outdoorTrips() == "never", "behaviour follows the override")
    assert(Options.choiceIndex("outdoorTrips") == 2 and Options.choice("outdoorTrips").id == "never", "and the window shows it")
    Settings.override("autopilot.recoveryAway", "10")
    assert(Options.awayMs() == 600000, "a numeric choice too")
    Settings.override("autopilot.cappedYogaZenTier", "1")
    assert(Options.minimumTier("capped", "yoga") == 1, "and a tier")
    Settings.override("autopilot.outdoorTrips", nil)
    Settings.override("autopilot.recoveryAway", nil)
    Settings.override("autopilot.cappedYogaZenTier", nil)
    assert(Options.outdoorTrips() == "quiet", "taken away, the stored one is back")
    print("PASS an override of a choice is what Autopilot uses and shows")
end

-- "If zombies come while you are away": fight or flee first is the default; with no fight rung on the safety ladder the window
-- shows (and offers) what it then does, Log off; with one it shows it.
do
    local Ladder = require "SecondNature/Core/Safety/Ladder"
    assert(Options.dangerAway() == "fight", "the default is fight or flee first")
    assert(#Options.dangerAwayEntries == 4 and Options.dangerAwayEntries[1].id == "logoff", "the first three keep their places")
    assert(Options.choice("dangerAway").id == "logoff" and Options.choiceIndex("dangerAway") == 1, "no rung: the window shows Log off")
    assert(not Options.choiceShown(Options.dangerAwayEntries[4]) and Options.choiceShown(Options.dangerAwayEntries[1]), "and does not offer fight")
    Ladder.rung({id = "test.fight", owner = "test", order = Ladder.FIGHT, applies = function() return false end, act = function() return false end})
    assert(Options.choice("dangerAway").id == "fight" and Options.choiceShown(Options.dangerAwayEntries[4]), "a rung: fight is shown and offered")
    Ladder.unrung("test.fight")
    print("PASS fight or flee first is the default, shown and offered only with a rung")
end
