local source=debug.getinfo(1,"S").source:sub(2)
local root=source:match("^(.*)/tests/domain/catalog_relations%.lua$") or "."
package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path
dofile(root.."/tests/native/catalog-relations-contract.lua")
dofile(root.."/tests/native/catalog-relations-compaction-contract.lua")
