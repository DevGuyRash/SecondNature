if package and package.path then package.path="./Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local Bridge=require "KnoxAtlas/Bridge"
local Rules=require "KnoxAtlas/Rules"

getGameVersion=function() return "42.22" end
getCore=function() return {getGameAndBuildVersion=function() return "42.22.2" end} end
local current=Bridge.new(0)
assert(current.nativeBuild=="42.22" and current.build=="42.22.2",
    "native base versions must not hide the patch identity needed by data and rule compatibility")
assert(Rules.snapshot({build=current.build}).coverage.nativeImplementationVerified,
    "the reviewed exact patch must select its native rule adapter")
getCore=function() return {} end
assert(Bridge.new(0).build=="42.22","an absent full-version getter preserves the explicit native fallback")
assert(not Rules.snapshot({build=Bridge.new(0).build}).coverage.nativeImplementationVerified,
    "a base-only fallback must not inherit reviewed patch semantics")
getCore=nil
getGameVersion=function() return "42.22.3" end
assert(Bridge.new(0).build=="42.22.3")
assert(not Rules.snapshot({build="42.22.3"}).coverage.nativeImplementationVerified)
getGameVersion=nil
assert(Bridge.new(0).build=="unknown")
return "PASS exact stable patch identity, guarded fallback, and rule applicability"
