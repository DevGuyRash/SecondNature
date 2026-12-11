-- Shared admission for supplies and native hunger relief. A native first
-- moodle is evidence of a need, not a receipt or permission to force intake.
-- residualThreshold: a need being finished off (care already started on it)
-- carries on only while more than this is left. Well under a portion's worth
-- of leftovers (half a percent is still finished), well over what the game's
-- metabolism adds back in the second after a drink or meal (0.00003), which
-- is not a reason to drink or eat again.
local Clock = require "SecondNature/Core/Runtime/Clock"
local Needs={careThreshold=0.15,restoredThreshold=0.000001,residualThreshold=0.001}

function Needs.level(player,kind)
    return player:getMoodles():getMoodleLevel(kind=="water" and MoodleType.THIRST or MoodleType.HUNGRY)
end

function Needs.valueDue(value,level,threshold)
    return type(value)=="number" and value>Needs.restoredThreshold and value<=1
        and (value>=(threshold or Needs.careThreshold) or (level or 0)>=1)
end

-- The diet goal as a need: calories to eat now, even when not hungry, while the
-- game still lets the survivor eat (its own "can't eat more" is Food Eaten 3).
-- Read at most twice a second; callers ask many times while choosing food.
local dietRead
function Needs.diet(player)
    local at=Clock.wallMs()
    if dietRead and dietRead.player==player and at>=dietRead.at and at-dietRead.at<500 then return dietRead.want end
    local ok,want=pcall(function()
        if player:getMoodles():getMoodleLevel(MoodleType.FOOD_EATEN)>=3 then return 0 end
        return require("SecondNature/Autopilot/Diet").want(player)
    end)
    want=ok and type(want)=="number" and want>0 and want or 0
    dietRead={player=player,at=at,want=want}
    return want
end

function Needs.due(player,kind,threshold)
    local stat=kind=="water" and CharacterStat.THIRST or CharacterStat.HUNGER
    return Needs.valueDue(player:getStats():get(stat),Needs.level(player,kind),threshold)
end

-- Due is a reason to act between practices. Pressing is a reason to break one
-- off: the second moodle, where the game's own penalties begin. The first
-- moodle appears at 12-15% and is not worth a forfeited session.
function Needs.pressing(player,kind)
    return Needs.level(player,kind)>=2
end

function Needs.critical(player,kind)
    return Needs.level(player,kind)>=4
end

function Needs.lowHealth(player)
    return player:getBodyDamage():getOverallBodyHealth()<=50
end
-- A completed fixture action with no hydration receipt is not a drink.
-- Try that exact fixture once more after a delay, then only if the native
-- resource itself changes. Other fixtures and newly found items remain live.
function Needs.rejectDryReceipt(rejected,object,now)
    local old=rejected[object]
    local amount=object:getFluidAmount()
    local square=object.getSquare and object:getSquare()
    local again=type(old)=="table" and old.noIntake and old.amount==amount and old.square==square
    rejected[object]={noIntake=true,amount=amount,square=square,retryAt=not again and now+60000 or nil}
end

-- Separate from rejection/stock evidence. An ambiguous native stop changes
-- scheduling order only while this character's thirst is unresolved.
local worldDrinkRetryKey = {}
local drinkRetryMs, sweepLimit = 5000, 64

local function orderKey(object)
    local s=object:getSquare()
    -- Same master reached through two fixture parts is one resource. Co-located
    -- fixture masters have distinct native object indices.
    return tostring(s:getX())..":"..tostring(s:getY())..":"..tostring(s:getZ())..":"
        ..tostring(object.getObjectIndex and object:getObjectIndex() or object)
end

function Needs.deferWorldDrink(rejected,object,now)
    if now<=0 or not object:getSquare() then return false end
    local sweep=rejected[worldDrinkRetryKey] or {taps={},count=0,serial=0}
    rejected[worldDrinkRetryKey]=sweep
    if not sweep.taps[object] then
        if sweep.count>=sweepLimit then
            local oldest
            for tap,r in pairs(sweep.taps) do
                if not oldest or r.seq<sweep.taps[oldest].seq then oldest=tap end
            end
            sweep.taps[oldest]=nil
        else sweep.count=sweep.count+1 end
    end
    sweep.serial=sweep.serial+1
    sweep.taps[object]={at=now,seq=sweep.serial,square=object:getSquare(),amount=object:getFluidAmount()}
    if sweep.count==sweepLimit then sweep.cursor=orderKey(object) end
    return true
end

function Needs.worldDrinkRank(rejected,object,now)
    local sweep=rejected and rejected[worldDrinkRetryKey]
    local record=sweep and sweep.taps[object]
    if not record then return 0,false end
    now=now or Clock.wallMs()
    if object:getSquare()~=record.square or now<record.at then
        sweep.taps[object]=nil; sweep.count=sweep.count-1
        return 0,false
    end
    -- A refill can rearm this tap, but a level change (rain, another drinker)
    -- is not our receipt. Keep its place behind untried sources.
    return record.seq,now-record.at<drinkRetryMs and object:getFluidAmount()==record.amount
end

function Needs.worldDrinkDeferred(rejected,object,now)
    local _,waiting=Needs.worldDrinkRank(rejected,object,now)
    return waiting
end

function Needs.allowDrinkRoute(rejected,object,now,forRefill,olderThan)
    if forRefill then return true end
    local rank,waiting=Needs.worldDrinkRank(rejected,object,now)
    return not waiting and (not olderThan or rank<olderThan)
end

-- With more resources than the bounded history, don't repeatedly mistake
-- the just-evicted oldest tap for the only new one: use a stable ring.
function Needs.drinkOverflow(rejected)
    local sweep=rejected and rejected[worldDrinkRetryKey]
    return sweep and sweep.cursor~=nil
end

-- Three-way tournament for already admitted drinks. nil means keep the
-- caller's normal tie-break (distance, reserve, measured trip time, etc.).
function Needs.drinkFirst(rejected,left,right,now)
    local sweep=rejected and rejected[worldDrinkRetryKey]
    if not sweep or left==right then return nil end
    local x=left and Needs.worldDrinkRank(rejected,left,now) or 0
    local y=right and Needs.worldDrinkRank(rejected,right,now) or 0
    if x~=y then return x<y end
    if not (x==0 and sweep.cursor and left and right and left:getSquare() and right:getSquare()) then return nil end
    local a,b=orderKey(left),orderKey(right)
    if a==b then return nil end
    if (a>sweep.cursor)~=(b>sweep.cursor) then return a>sweep.cursor end
    return a<b
end

function Needs.hasDrinkSweep(rejected) return rejected and rejected[worldDrinkRetryKey]~=nil end
function Needs.endDrinkSweep(rejected) if rejected then rejected[worldDrinkRetryKey]=nil end end

function Needs.supplyRejected(rejected,key,now)
    local entry=rejected[key]
    if type(entry)=="number" then
        if (now or Clock.wallMs())<entry then return true end
        rejected[key]=nil
    elseif type(entry)=="table" and entry.noIntake then
        if (key.getSquare and key:getSquare())~=entry.square or key:getFluidAmount()~=entry.amount then
            rejected[key]=nil -- real refill/replacement/movement; admit only through ordinary safety checks
        else return not entry.retryAt or (now or Clock.wallMs())<entry.retryAt end
    else return entry end
    return false
end
return Needs
