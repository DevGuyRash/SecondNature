local ContainerContinuity={}
ContainerContinuity.__index=ContainerContinuity

local function key(point)
    if type(point)~="table" then return nil end
    for _,name in ipairs({"x","y","z"}) do
        local value=point[name]
        if type(value)~="number" or value~=value or value%1~=0 or math.abs(value)>10000000 then return nil end
    end
    return point.x..":"..point.y..":"..point.z
end

function ContainerContinuity.new(sessionId,limit)
    return setmetatable({sessionId=tostring(sessionId),limit=limit or 4096,sequence=0,count=0,retirement=0,tiles={}},ContainerContinuity)
end

function ContainerContinuity:identify(point,objectIndex)
    local id=key(point)
    if not id then return nil end
    local tile=self.tiles[id]
    if not tile then
        if self.count>=self.limit then self.tiles={};self.count=0;self.retirement=self.retirement+1 end
        self.sequence=self.sequence+1
        tile={revision=self.sequence,reason="loaded_fixture_continuity_unverified"}
        self.tiles[id]=tile;self.count=self.count+1
    end
    if type(objectIndex)=="number" and objectIndex>=0 and objectIndex%1==0 then
        tile.maxObjectIndex=math.max(tile.maxObjectIndex or objectIndex,objectIndex)
    else tile.unknownObjectIndex=true end
    return self.sessionId..":"..tile.revision,tile.reason
end

function ContainerContinuity:invalidate(point,reason,objectIndex)
    local id=key(point)
    local tile=id and self.tiles[id]
    if not tile then return false end
    if type(objectIndex)=="number" and objectIndex>=0 and not tile.unknownObjectIndex and tile.maxObjectIndex
        and objectIndex>tile.maxObjectIndex then return false end
    self.sequence=self.sequence+1
    tile.revision=self.sequence
    tile.reason=reason or "loaded_fixture_continuity_changed"
    return true
end

function ContainerContinuity:clear()
    self.tiles={};self.count=0
end

return ContainerContinuity
