local first,middle,last=dofile("tests/support/probe_fixture.lua")
assert(type(first)=="table" and first.runs==1,"the file executes in the current probe environment")
assert(middle==nil and last=="third fixture return","fixture loading preserves every return position")
local second=dofile("./tests/support/probe_fixture.lua")
assert(second~=first and second.runs==2,"dofile executes again without require caching")
local remaining=dofile("tests/support/remaining_fixture.lua")
assert(type(remaining.fullSample)=="function" and type(remaining.reserve)=="function" and type(remaining.accept)=="function",
    "the actual remaining fixture resolves its nested learning fixture")
for _,path in ipairs({"Contents/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas/Memory.lua",
    "tests/support/../../Contents/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas/Memory.lua",
    "tests/support", "tests/support/no-such-fixture.lua"}) do
    local ok=pcall(dofile,path)
    assert(not ok,"the fixture loader must reject a path outside its approved Lua files or an absent file")
end
assert(not pcall(dofile),"a fixture filename is required")
assert(not pcall(dofile,{}),"a fixture filename must be text")
assert(not pcall(dofile,"tests/support/probe_fixture.lua","extra"),"the test fixture boundary takes exactly one path")
KnoxAtlasProbeFixtureFail=true
local ok,reason=pcall(dofile,"tests/support/probe_fixture.lua")
KnoxAtlasProbeFixtureFail=nil
assert(not ok and tostring(reason):find("synthetic fixture execution failure",1,true),"fixture execution errors reach the caller")
assert(rawget(_G,"next")==nil,"a test fixture loader cannot invent the missing native global next")
return "PASS native fixture file boundary, nested support, fresh execution, multiple returns, and failure propagation"
