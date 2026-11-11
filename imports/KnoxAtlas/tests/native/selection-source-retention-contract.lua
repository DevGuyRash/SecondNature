local Ids=require "KnoxAtlas/RecordIds"
local Refs=require "KnoxAtlas/SelectionRefs"
local function retained()
    local refs=Refs.new()
    local context={source={version="held-native-snapshot",backing=string.rep("x",1048576)}}
    probeWatch(context)
    Refs.append(refs,Ids.array({"held"}),context)
    assert(Refs.context(refs,"held")==context)
    return refs,Refs.clone(refs)
end
local original,clone=retained()
assert(probeLive()==1,"A selected source context remains alive while two selections hold it")
assert(Refs.remove(original,"held"))
assert(probeLive()==1,"Removing the first selection preserves the independent held clone")
assert(Refs.remove(clone,"held"))
assert(probeLive()==0,"Removing both selections releases every source context reference")
assert(not Refs.context(original,"held") and not Refs.context(clone,"held"))
print("PASS removed singleton contexts release owned source backing while independent clones retain it")
return "PASS selection source retention"
