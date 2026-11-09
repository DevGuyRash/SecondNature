local Bridge=require "KnoxAtlas/Bridge"
local Storage=require "KnoxAtlas/Storage"
local files={}
local oldReader,oldWriter=getFileReader,getFileWriter
getFileReader=function(path)
    local text=files[path]
    if text==nil then return nil end
    local at=1
    return {readLine=function()
        if at>#text then return nil end
        local finish=text:find("\n",at,true)
        local line=text:sub(at,finish and finish-1 or #text)
        at=finish and finish+1 or #text+1
        return line
    end,close=function() end}
end
getFileWriter=function(path)
    return {write=function(_,text) files[path]=text end,close=function() end}
end
local io=Bridge.storageIO({})
files["exact.txt"]=string.rep("a",65536)
local text,error=io.read("exact.txt",65536)
assert(text and #text==65536,error)
files["over.txt"]=string.rep("a",65537)
assert(io.read("over.txt",65536)==nil,"A larger segment must still fail the bound")
files["lines.txt"]="one\ntwo"
assert(io.read("lines.txt",7)=="one\ntwo","Count inserted separators once")
local store=assert(Storage.new(io,{id="reader-boundary-fixture"}))
local payload=string.rep("segment-boundary",11000)
local job=store:saveJob("memory",{schema=1,payload=payload})
local finished
for _=1,100000 do
    local state=job.step(2048)
    if state.done then assert(not state.error,state.error); finished=state.result; break end
end
assert(finished,"A segmented private save must finish")
local restored,status=store:load("memory")
assert(restored and restored.payload==payload,status and status.error)
assert(status.state=="loaded","A verified multi-segment generation must load normally")
getFileReader,getFileWriter=oldReader,oldWriter
print("PASS native Bridge reader bounds and multi-segment persistence; file API adapter is simulated")
return "PASS native Bridge reader and Storage integration"
