local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local Continuity=require "KnoxAtlas/ContainerContinuity"
local known=Continuity.new("known-object-index",2)
local at={x=0,y=0,z=0}
local stable=known:identify(at,0)
assert(not known:invalidate(at,"unrelated_append",1))
assert(known:identify(at,0)==stable)
assert(known:invalidate(at,"observed_object_removal",0))
assert(known:identify(at,0)~=stable)
local registry=Continuity.new("session-a",2)
local a={x=10,y=20,z=0}
local token=registry:identify(a)
assert(registry:identify(a)==token)
assert(not registry:invalidate({x=400,y=500,z=0},"unseen"))
assert(registry.count==1,"unseen event traffic does not allocate tile history")
assert(registry:invalidate(a,"observed_object_removal"))
local changed,reason=registry:identify(a)
assert(changed~=token and reason=="observed_object_removal")
assert(registry:identify({x=10,y=20,z=1})~=changed,"floors remain distinct")
registry:identify({x=30,y=40,z=0})
assert(registry.count<=2)
assert(registry:identify(a)~=changed,"budget eviction cannot reuse an earlier identity token")
local beforeClear=registry:identify(a)
registry:clear()
assert(registry:identify(a)~=beforeClear,"clear cannot reauthorize old continuity")
assert(Continuity.new("session-b",2):identify(a)~=token,"separate sessions do not share fixture continuity")
assert(registry:identify({x=0/0,y=0,z=0})==nil)
print("PASS bounded observed tile epochs, floor isolation, invalidation, eviction and session separation")
