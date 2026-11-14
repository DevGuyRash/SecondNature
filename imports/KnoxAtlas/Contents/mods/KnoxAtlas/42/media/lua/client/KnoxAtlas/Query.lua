local Tables=require "KnoxAtlas/Tables"
local JobBoundary=require "KnoxAtlas/JobBoundary"
local Catalog=require "KnoxAtlas/Catalog"
local RecordIds=require "KnoxAtlas/RecordIds"
local Data=require "KnoxAtlas/CatalogData"
local Text=require "KnoxAtlas/Text"
local Scheduler=require "KnoxAtlas/Scheduler"
local Regex = require "KnoxAtlas/Regex"
local Membership=require "KnoxAtlas/QueryMembership"
local Numbers=require "KnoxAtlas/Numbers"
local Candidates=require "KnoxAtlas/LocationCandidates"
local Query = {}

function Query.contains(result,id)
    if result.matchIds then return RecordIds.has(result.matchIds,id) end
    if result._matchBuilder then return result._matchBuilder.has(id) end
    if result.matchedSet then return not not result.matchedSet[id] end
    for _,value in ipairs(result.entityIds or result.matchedIds or {}) do if value==id then return true end end
    return false
end

function Query.ids(result)
    return result.matchIds or RecordIds.array(result.entityIds or result.matchedIds or {})
end

function Query.context(result) return result._context or result end

function Query.pageReader(context)
    return function(page,requested,basicOnly,visibilityRequest)
        local count=context.pageSize
        local first=(math.max(1,page or 1)-1)*count
        local ids={}
        if requested then
            if #requested>100 then return {key="query-page",priority=2,signature=context.catalogSignature,step=function() return {done=true,error="Prepare at most 100 result details per batch"} end} end
            for index,id in ipairs(requested) do ids[index]=id end
        else
            for index=first+1,math.min(context.matchIds.count,first+count) do ids[#ids+1]=RecordIds.at(context.matchIds,index) end
        end
        local options={}
        for key,value in pairs(context.options) do options[key]=value end
        options.deferDetails=false;options.basicRows=basicOnly==true;options.selectionIds=ids;options.snapshotVisibility=context.visibility
        if visibilityRequest then options.includeEntity=visibilityRequest.includeEntity;options.preparationWindow=visibilityRequest.window end
        options.maxResults=math.max(1,#ids)
        local child=Query.searchJob(context._catalog,context.queryAst,context.scope,options)
        return {key="query-page",priority=2,signature=context.catalogSignature..":page:"..tostring(page or "ids"),step=function(maxOps,budget)
            local state=child.step(maxOps,budget)
            if state.done and state.result then
                state.result.page=page or 1;state.result.pageSize=count
                state.result.pageCount=math.max(1,math.ceil(context.matchIds.count/count))
            end
            return state
        end,cancel=child.cancel}
    end
end

Query.grammar = {
    operators = "NOT, AND, OR in decreasing precedence; parentheses; = != < <= > >=; IN, NOT IN, MATCHES; IS UNKNOWN, IS KNOWN",
    groups = "ANY(...), ALL(...), ANY_OF(...), ALL_OF(...) WITHIN entity/container/room/building/area/route; each child matches one member, ALL requires every child within one group",
    examples = {'kind IN (item, vehicle) AND name MATCHES /axe|van/i', 'ALL_OF(item:Module.A, item:Module.B) WITHIN building AND observed.age <= 48 game_hours'},
    text = "Plain search requires every whitespace-separated term in an ID, name, localized name, alias or remembered item; ASCII folding, exact non-ASCII UTF-8 bytes, no normalization",
    unknown = "Missing and incompatible numeric units are unknown; NOT preserves unknown; IS UNKNOWN explicitly selects them",
    corridor = "scope.route={points={Point,...},width=tiles,mode='spatial'} filters spatial proximity only; route.detour requires supplied network detour data",
    numbers = "Units convert only within tiles, physical distance, game time, wall time, volume, mass or percent; physical distance is never assumed equivalent to tiles",
    grouping = "AND applies to the same entity. A WITHIN group allows separate members but preserves each member's location-bound claims. Possible sources remain possible sources. Scope.kind chooses output groups; a sole explicit WITHIN kind selects that kind when scope.kind is entity.",
    limits = "Search, joins, field lengths, fuzzy work and regex are capped. Partial results include reasons and a continuation cursor, never a fabricated complete empty result."
}

local UNKNOWN, FALSE, TRUE = -1, 0, 1
local groupKinds = {entity=true, container=true, room=true, building=true, area=true, route=true}
local unitTable = {
    tile={"tiles",1}, tiles={"tiles",1},
    m={"distance",1}, meter={"distance",1}, meters={"distance",1}, km={"distance",1000},
    game_hour={"game_time",1}, game_hours={"game_time",1}, game_day={"game_time",24}, game_days={"game_time",24},
    second={"wall_time",1}, seconds={"wall_time",1}, s={"wall_time",1}, minute={"wall_time",60}, minutes={"wall_time",60},
    hour={"wall_time",3600}, hours={"wall_time",3600},
    l={"volume",1}, liter={"volume",1}, liters={"volume",1}, ml={"volume",0.001},
    kg={"mass",1}, g={"mass",0.001}, percent={"percent",1}, ["%"]={"percent",1}
}
local defaultUnits = {["observed.age"]="game_hours", ["memory.age"]="game_hours", ["route.detour"]="tiles", distance="tiles"}
local facetFields = {"kind", "category", "source", "map", "mod", "region", "floor", "evidence", "applicability", "memory.state"}

local function nextToken(text, pattern, at)
    local first, last = text:find(pattern, at)
    if first then return text:sub(first, last), last + 1 end
end

local function tokens(text, pattern)
    local at = 1
    return function()
        if at > #text then return nil end
        local ok, value, after = coroutine.resume(coroutine.create(nextToken), text, pattern, at)
        if not ok then error(value, 0) end
        at = after or #text + 1
        return value
    end
end

local function fold(value)
    local lowered=value:lower()
    if lowered==value then return value end
    local ascii=#lowered==#value
    if ascii then
        for first=1,#value,64 do
            local last=math.min(first+63,#value)
            local bytes,lowerBytes={value:byte(first,last)},{lowered:byte(first,last)}
            for index,byte in ipairs(bytes) do
                if byte>127 or byte>=65 and byte<=90 and lowerBytes[index]~=byte+32 then ascii=false;break end
            end
            if not ascii then break end
        end
    end
    if ascii then return lowered end
    local parts,first=nil,1
    for index=1,#value do
        local byte=value:byte(index)
        if byte>=65 and byte<=90 then
            parts=parts or {}
            parts[#parts+1]=value:sub(first,index-1)
            parts[#parts+1]=string.char(byte+32)
            first=index+1
        end
    end
    if not parts then return value end
    parts[#parts+1]=value:sub(first)
    return table.concat(parts)
end

local function quote(value)
    return '"' .. value:gsub('[\\"\n\r\t]', function(char)
        return ({['\\']='\\\\', ['"']='\\"', ['\n']='\\n', ['\r']='\\r', ['\t']='\\t'})[char]
    end) .. '"'
end

local function lex(text)
    local tokens, position = {}, 1
    local function token(kind, value, start, extra)
        tokens[#tokens + 1] = {kind=kind, value=value, position=start, flags=extra}
        if #tokens > 2048 then JobBoundary.fail("Query exceeds the token limit") end
    end
    while position <= #text do
        local char, start = text:sub(position, position), position
        if char:match("%s") then position = position + 1
        elseif char == '"' or char == "'" then
            local delimiter, value, closed = char, {}, false
            position = position + 1
            while position <= #text do
                char = text:sub(position, position)
                position = position + 1
                if char == delimiter then closed = true; break end
                if char == "\\" then
                    char = text:sub(position, position)
                    if char == "" then break end
                    position = position + 1
                    local escapes = {n="\n", r="\r", t="\t", ['\\']='\\', ['"']='"', ["'"]="'"}
                    if not escapes[char] then JobBoundary.fail("Unsupported string escape at byte " .. (position - 1)) end
                    char = escapes[char]
                end
                value[#value + 1] = char
            end
            if not closed then JobBoundary.fail("Unclosed string at byte " .. start) end
            token("string", table.concat(value), start)
        elseif char == "/" then
            position = position + 1
            local parts, closed, inClass = {}, false, false
            while position <= #text do
                char = text:sub(position, position)
                position = position + 1
                if char == "\\" then
                    parts[#parts + 1] = char
                    if position <= #text then parts[#parts + 1] = text:sub(position, position); position = position + 1 end
                elseif char == "/" and not inClass then closed = true; break
                else
                    if char == "[" then inClass = true elseif char == "]" then inClass = false end
                    parts[#parts + 1] = char
                end
            end
            if not closed then JobBoundary.fail("Unclosed /regex/ at byte " .. start) end
            local flagStart = position
            while text:sub(position, position):match("^[A-Za-z]$") do position = position + 1 end
            token("regex", table.concat(parts), start, text:sub(flagStart, position - 1))
        elseif char:match("[(),]") then token(char, char, start); position = position + 1
        elseif char:match("[=<>!]") then
            local value = char
            position = position + 1
            if text:sub(position, position) == "=" or char == "<" and text:sub(position, position) == ">" then
                value = value .. text:sub(position, position); position = position + 1
            end
            if value == "!" then JobBoundary.fail("Use NOT or != at byte " .. start) end
            if value == "==" then value = "=" elseif value == "<>" then value = "!=" end
            token("operator", value, start)
        else
            while position <= #text and not text:sub(position, position):match('[%s(),=<>!"\'/]') do position = position + 1 end
            local value = text:sub(start, position - 1)
            if value == "" then JobBoundary.fail("Unexpected character at byte " .. position) end
            local number = tonumber(value)
            local compactNumber,compactUnit
            if not number then
                compactNumber,compactUnit=value:match("^([+-]?%d+%.?%d*)([%a_%%]+)$")
                if not compactNumber then compactNumber,compactUnit=value:match("^([+-]?[%d%.]+[eE][+-]?%d+)([%a_%%]+)$") end
                local parsed=compactNumber and tonumber(compactNumber)
                if parsed and parsed==parsed and math.abs(parsed)<math.huge and unitTable[fold(compactUnit)] then
                    token("number",parsed,start)
                    token("word",fold(compactUnit),start+#compactNumber)
                    compactUnit=true
                else compactUnit=nil end
            end
            if number and number == number and number ~= math.huge and number ~= -math.huge then token("number", number, start)
            elseif not compactUnit then token("word", value, start) end
        end
    end
    tokens[#tokens + 1] = {kind="end", position=#text + 1}
    return tokens
end

function Query.parse(text)
    if type(text) ~= "string" then return nil, "Query must be text" end
    if #text > 8192 then return nil, "Query exceeds the 8192-byte limit" end
    local reader = JobBoundary.create(function() return lex(text) end)
    local ok, tokens = JobBoundary.resume(reader)
    if not ok then return nil, coroutine.status(reader) == "suspended" and tokens or "Could not read query" end
    local advanced = false
    for i = 1, #tokens do
        local value = tokens[i]
        local upper = value.kind == "word" and string.upper(value.value) or ""
        if value.kind == "operator" or value.kind == "regex" or value.kind == "(" or value.kind == ")" or value.kind == ","
            or upper == "AND" or upper == "OR" or upper == "NOT" or upper == "IN" or upper == "MATCHES" or upper == "IS" or upper == "WITHIN" then advanced = true end
    end
    if not advanced then
        if #tokens == 2 and tokens[1].kind == "string" then return {type="text", value=tokens[1].value, phrase=true} end
        return {type="text", value=(text:gsub("^%s+", ""):gsub("%s+$", ""))}
    end
    local position, depth, nodes = 1, 0, 0
    local function current() return tokens[position] end
    local function keyword(value) return current().kind == "word" and string.upper(current().value) == value end
    local function fail(message) JobBoundary.fail(message .. " at byte " .. current().position) end
    local function take(kind)
        local value = current()
        if value.kind ~= kind then fail("Expected " .. kind) end
        position = position + 1
        return value
    end
    local function node(value)
        nodes = nodes + 1
        if nodes > 1024 then fail("Query exceeds the expression limit") end
        return value
    end
    local function literal()
        local value = current()
        position = position + 1
        if value.kind == "number" then
            local result = {type="number", value=value.value}
            if current().kind == "word" and unitTable[fold(current().value)] then result.unit=fold(current().value); position=position+1 end
            return result
        elseif value.kind == "word" or value.kind == "string" then
            if value.kind == "word" and (string.upper(value.value) == "TRUE" or string.upper(value.value) == "FALSE") then
                return {type="boolean", value=string.upper(value.value) == "TRUE"}
            end
            return {type="string", value=value.value}
        end
        position = position - 1
        fail("Expected a string, number or boolean")
    end
    local expression
    local function primary()
        depth = depth + 1
        if depth > 64 then fail("Query nesting exceeds the limit") end
        local result
        if current().kind == "(" then
            position = position + 1
            result = expression()
            take(")")
        elseif (keyword("TEXT") or keyword("PHRASE")) and tokens[position + 1].kind == "(" then
            local phrase=keyword("PHRASE")
            position=position+2
            local value=take("string").value
            take(")")
            result=node({type="text",value=value,phrase=phrase or nil})
        elseif (keyword("ANY") or keyword("ALL") or keyword("ANY_OF") or keyword("ALL_OF")) and tokens[position + 1].kind == "(" then
            local mode = string.upper(current().value):sub(1, 3) == "ALL" and "all" or "any"
            position = position + 2
            local children = {expression()}
            while current().kind == "," do position = position + 1; children[#children + 1] = expression() end
            take(")")
            local within = "entity"
            if keyword("WITHIN") then
                position = position + 1
                within = fold(take("word").value)
                if not groupKinds[within] then fail("WITHIN requires entity, container, room, building, area or route") end
            end
            result = node({type="group", mode=mode, within=within, children=children})
        else
            local field = current()
            if field.kind ~= "word" and field.kind ~= "string" and field.kind ~= "number" then fail("Expected a field, search term or group") end
            position = position + 1
            local name = tostring(field.value)
            if current().kind == "operator" then
                local op = take("operator").value
                result = node({type="predicate", field=name, op=op, value=literal()})
            elseif keyword("IN") or keyword("NOT") and tokens[position + 1].kind == "word" and string.upper(tokens[position + 1].value) == "IN" then
                local op = "in"
                if keyword("NOT") then op="not_in"; position=position+1 end
                position = position + 1
                take("(")
                local values = {literal()}
                while current().kind == "," do position=position+1; values[#values+1]=literal() end
                take(")")
                result = node({type="predicate", field=name, op=op, values=values})
            elseif keyword("MATCHES") then
                position = position + 1
                local value = take("regex")
                local program, regexError = Regex.compile(value.value, value.flags)
                if not program then fail(regexError) end
                result = node({type="predicate", field=name, op="matches", value={type="string", value=value.value}, flags=value.flags})
            elseif keyword("IS") then
                position = position + 1
                local negate = false
                if keyword("NOT") then negate=true; position=position+1 end
                local op
                if keyword("UNKNOWN") or keyword("NULL") then op=negate and "known" or "unknown"
                elseif keyword("KNOWN") then op=negate and "unknown" or "known"
                else fail("IS requires UNKNOWN, NULL or KNOWN") end
                position = position + 1
                result = node({type="predicate", field=name, op=op})
            elseif name:find(":", 1, true) and field.kind == "word" then
                result = node({type="predicate", field="id", op="=", value={type="string", value=name}})
            else result = node({type="text", value=name, phrase=field.kind == "string" or nil}) end
        end
        depth = depth - 1
        return result
    end
    local function unary()
        if keyword("NOT") then
            position = position + 1
            depth = depth + 1
            if depth > 64 then fail("Query nesting exceeds the limit") end
            local result = node({type="not", child=unary()})
            depth = depth - 1
            return result
        end
        return primary()
    end
    local function conjunction()
        local children = {unary()}
        while keyword("AND") do position=position+1; children[#children+1]=unary() end
        if #children == 1 then return children[1] end
        return node({type="and", children=children})
    end
    expression = function()
        local children = {conjunction()}
        while keyword("OR") do position=position+1; children[#children+1]=conjunction() end
        if #children == 1 then return children[1] end
        return node({type="or", children=children})
    end
    local parser = JobBoundary.create(expression)
    local success, ast = JobBoundary.resume(parser)
    if not success then return nil, coroutine.status(parser) == "suspended" and ast or "Could not parse query" end
    if current().kind ~= "end" then return nil, "Unexpected token at byte " .. current().position .. "; use AND or OR between expressions" end
    return ast
end

local function validate(ast)
    local count, active = 0, {}
    local operators = {["="]=true, ["!="]=true, ["<"]=true, ["<="]=true, [">"]=true, [">="]=true,
        ["in"]=true, not_in=true, matches=true, known=true, unknown=true}
    local function literal(value)
        if type(value) ~= "table" then return false end
        if value.type == "string" then return type(value.value) == "string" and #value.value <= 8192
        elseif value.type == "number" then return type(value.value) == "number" and value.value == value.value and math.abs(value.value) < math.huge
            and (value.unit == nil or unitTable[value.unit] ~= nil)
        elseif value.type == "boolean" then return type(value.value) == "boolean" end
        return false
    end
    local walk
    walk = function(node, depth)
        count = count + 1
        if type(node) ~= "table" or depth > 64 or count > 1024 or active[node] then return false end
        active[node] = true
        local ok = true
        if node.type == "text" then ok=type(node.value)=="string" and #node.value<=8192 and (node.phrase==nil or type(node.phrase)=="boolean")
        elseif node.type == "not" then ok=walk(node.child,depth+1)
        elseif node.type == "and" or node.type == "or" or node.type == "group" then
            ok=type(node.children)=="table" and #node.children>0 and #node.children<=1024
            if node.type == "group" then ok=ok and (node.mode=="all" or node.mode=="any") and groupKinds[node.within or "entity"] end
            if ok then for i=1,#node.children do if not walk(node.children[i],depth+1) then ok=false; break end end end
        elseif node.type == "predicate" then
            ok=type(node.field)=="string" and #node.field>0 and #node.field<=128 and operators[node.op]
            if ok and (node.op=="in" or node.op=="not_in") then
                ok=type(node.values)=="table" and #node.values>0 and #node.values<=256
                if ok then for i=1,#node.values do if not literal(node.values[i]) then ok=false; break end end end
            elseif ok and node.op~="known" and node.op~="unknown" then ok=literal(node.value) end
            if node.op=="matches" then ok=ok and node.value.type=="string" and (node.flags==nil or type(node.flags)=="string") end
        else ok=false end
        active[node] = nil
        return ok
    end
    return walk(ast,1)
end

function Query.format(ast)
    if not validate(ast) then return nil, "Invalid query AST" end
    local failure
    local function literal(value)
        if value.type == "string" then return quote(value.value) end
        if value.type == "boolean" then return value.value and "true" or "false" end
        local text, err = Numbers.text(value.value)
        if not text then failure = err; return "" end
        return text .. (value.unit and " " .. value.unit or "")
    end
    local render
    render = function(node)
        if node.type=="text" then
            return (node.phrase and "PHRASE(" or "TEXT(") .. quote(node.value) .. ")"
        elseif node.type=="not" then return "NOT (" .. render(node.child) .. ")"
        elseif node.type=="and" or node.type=="or" then
            local parts={}
            for i=1,#node.children do parts[i]="(" .. render(node.children[i]) .. ")" end
            return table.concat(parts,node.type=="and" and " AND " or " OR ")
        elseif node.type=="group" then
            local parts={}
            for i=1,#node.children do parts[i]=render(node.children[i]) end
            return (node.mode=="all" and "ALL(" or "ANY(") .. table.concat(parts,", ") .. ") WITHIN " .. (node.within or "entity")
        end
        local prefix=(node.field:match("^[%a_][%w_.:-]*$") and node.field or quote(node.field)) .. " "
        if node.op=="known" or node.op=="unknown" then return prefix .. "IS " .. string.upper(node.op)
        elseif node.op=="matches" then
            local pattern=node.value.value
            local parts, escaped={},false
            for i=1,#pattern do
                local char=pattern:sub(i,i)
                if char=="/" and not escaped then parts[#parts+1]="\\" end
                parts[#parts+1]=char
                if char=="\\" then escaped=not escaped else escaped=false end
            end
            return prefix .. "MATCHES /" .. table.concat(parts) .. "/" .. (node.flags or "")
        elseif node.op=="in" or node.op=="not_in" then
            local parts={}
            for i=1,#node.values do parts[i]=literal(node.values[i]) end
            return prefix .. (node.op=="in" and "IN (" or "NOT IN (") .. table.concat(parts,", ") .. ")"
        end
        return prefix .. node.op .. " " .. literal(node.value)
    end
    local text = render(ast)
    if failure then return nil, failure end
    return text
end

local function atPath(value,path)
    if type(value)~="table" then return nil end
    if value[path]~=nil then return value[path] end
    local first=1
    while first<=#path do
        local last=path:find(".",first,true) or #path+1
        if last>first then
            if type(value)~="table" then return nil end
            value=value[path:sub(first,last-1)]
        end
        first=last+1
    end
    return value
end

local function append(list,value,unit)
    if #list>=256 then list.truncated=true; list.unknown=true; return end
    if type(value)=="string" or type(value)=="number" or type(value)=="boolean" then list.known=true; list[#list+1]={value=value,unit=unit}
    elseif type(value)=="table" and value.known~=false then
        if value.value~=nil then append(list,value.value,value.unit or unit)
        else
            list.known=true
            for i=1,math.min(#value,256) do append(list,value[i],unit) end
            if #value>256 then list.truncated=true; list.unknown=true end
        end
    end
end

local function entityPoint(entity, claims)
    if entity.point then return entity.point end
    if entity.properties and entity.properties.point then return entity.properties.point end
    for i=1,#claims do
        if claims[i].point and claims[i].applicability~="incompatible" then return claims[i].point end
    end
    return nil
end

local function pointMatches(a,b)
    return (not a.mapId or not b.mapId or a.mapId==b.mapId) and (a.z==nil or b.z==nil or a.z==b.z)
end

local function validPoint(point)
    return type(point)=="table" and type(point.x)=="number" and type(point.y)=="number"
        and point.x==point.x and point.y==point.y and math.abs(point.x)<math.huge and math.abs(point.y)<math.huge
end

local function segmentDistanceSquared(point,a,b)
    local dx,dy=b.x-a.x,b.y-a.y
    local denominator=dx*dx+dy*dy
    local t=denominator>0 and ((point.x-a.x)*dx+(point.y-a.y)*dy)/denominator or 0
    t=math.max(0,math.min(1,t))
    local x,y=point.x-a.x-t*dx,point.y-a.y-t*dy
    return x*x+y*y
end

function Query.searchJob(catalog,ast,scope,suppliedLimits)
    local boundaryError
    if scope~=nil and type(scope)~="table" then boundaryError="Invalid search scope"; scope=nil end
    if suppliedLimits~=nil and type(suppliedLimits)~="table" then boundaryError="Invalid search limits"; suppliedLimits=nil end
    scope=scope or {}
    suppliedLimits=suppliedLimits or {}
    if suppliedLimits.deferDetails~=nil and type(suppliedLimits.deferDetails)~="boolean" then boundaryError="Deferred details must be a boolean" end
    if suppliedLimits.basicRows~=nil and type(suppliedLimits.basicRows)~="boolean" then boundaryError="Basic result rows must be a boolean" end
    if type(catalog)~="table" or type(catalog.idSource)~="table" or type(catalog.entitiesById)~="table" then
        boundaryError="Expected a catalog snapshot"; catalog={idSource=RecordIds.array({}),entitiesById={},signature="invalid"}
    end
    local limits={maxCandidates=200000,maxResults=20000,maxMatches=100000,maxOps=10000000,maxFieldBytes=16384,maxMembers=20000,
        maxJoinDepth=16,maxJoinVisits=4096,maxRelations=250000,maxMemberships=100000,maxLocations=256,maxLocationVisits=16384,
        maxTextValues=256,maxFuzzyLength=128,fuzzyDistance=1,startIndex=1}
    for key,default in pairs(limits) do
        local value=suppliedLimits[key]
        if value~=nil then
            if type(value)~="number" or value~=value or value<1 or value>default*64 then boundaryError="Invalid search limit " .. key
            else limits[key]=math.floor(value) end
        end
    end
    limits.fuzzyDistance=math.min(limits.fuzzyDistance,2)
    local text,formatError=Query.format(ast)
    if not text then boundaryError=formatError end
    if not groupKinds[scope.kind or "entity"] then boundaryError="Invalid search scope" end
    if suppliedLimits.includeEntity~=nil and type(suppliedLimits.includeEntity)~="function" then boundaryError="includeEntity must be a predicate" end
    local candidateKinds
    if suppliedLimits.candidateKinds~=nil then
        if type(suppliedLimits.candidateKinds)~="table" then boundaryError="candidateKinds must be a kind set"
        elseif type(suppliedLimits.includeEntity)~="function" then boundaryError="candidateKinds requires includeEntity"
        else
            candidateKinds={}
            for kind,allowed in pairs(suppliedLimits.candidateKinds) do
                if type(kind)~="string" or kind=="" or allowed~=true then boundaryError="candidateKinds must contain kind strings with true values"
                else candidateKinds[fold(kind)]=true end
            end
        end
    end
    if scope.route~=nil and type(scope.route)~="table" then boundaryError="Invalid route scope" end
    if scope.area~=nil and type(scope.area)~="table" then boundaryError="Invalid nearby area scope" end
    if type(scope.route)=="table" then
        local points=scope.route.points or scope.route.geometry
        if points~=nil then
            if type(points)~="table" or #points>20000 then boundaryError="Route corridor exceeds the point limit"
            else for i=1,#points do if not validPoint(points[i]) then boundaryError="Invalid route corridor point"; break end end end
        end
        if scope.route.width~=nil and (type(scope.route.width)~="number" or scope.route.width~=scope.route.width or scope.route.width<0 or scope.route.width==math.huge) then boundaryError="Invalid route corridor width" end
    end
    if type(scope.area)=="table" and (not validPoint(scope.area.center) or type(scope.area.radius)~="number" or scope.area.radius~=scope.area.radius or scope.area.radius<0 or scope.area.radius==math.huge) then boundaryError="Nearby area requires a center and a nonnegative radius in tiles" end
    if scope.nowGameHours~=nil and (type(scope.nowGameHours)~="number" or scope.nowGameHours~=scope.nowGameHours or math.abs(scope.nowGameHours)==math.huge) then boundaryError="Invalid observation clock" end
    if scope.selection~=nil and type(scope.selection)~="table" then boundaryError="Invalid selection scope" end
    local signature=(catalog and catalog.signature or "invalid") .. "|" .. (text or "invalid") .. "|" .. tostring(scope.signature or scope.id or "")
        .. "|" .. tostring(scope.kind or "entity") .. "|" .. tostring(scope.floor or "") .. "|" .. tostring(scope.region or "")
        .. "|" .. tostring(scope.nowGameHours or "") .. "|" .. tostring(type(scope.route)=="table" and (scope.route.signature or scope.route.id) or "")
        .. "|" .. tostring(suppliedLimits.signature or "")
    local job={key="query",priority=30,signature=signature}
    local canceled,done,failure,operations=false,false,boundaryError,0
    local phase,finalizationOperations="evaluating",0
    local currentIndex=limits.startIndex
    local deferred=suppliedLimits.deferDetails==true
    local includeEntity=suppliedLimits.includeEntity
    local filterVisibility=includeEntity~=nil
    local matchedIds={}
    local matchedBuilder=deferred and RecordIds.builder(catalog.idSource)
    local result={rows={},entityIds=matchedIds,matchedIds=matchedIds,total=0,unknown=0,partial=false,facets={},reasons={},catalogSignature=catalog and catalog.signature,
        catalogRevision=catalog and catalog.revision,queryText=text,queryAst=ast,scope=scope,examined=0,countExact=false,selectionComplete=false,pending=true,unknownMembership=0,locationsComplete=true}
    if suppliedLimits.basicRows then result.locationsComplete=nil;result.detailsPending=true end
    local reasonSet={}
    local function reason(message)
        result.partial=true
        if not reasonSet[message] then reasonSet[message]=true; result.reasons[#result.reasons+1]=message end
    end
    local detailPulse,stepLimit,stepRemaining
    local pendingOperations=0
    local function spend()
        if detailPulse then detailPulse();return end
        pendingOperations=pendingOperations+1
        if pendingOperations>=8 or stepRemaining and pendingOperations>=stepRemaining
            or phase=="evaluating" and operations+pendingOperations>=limits.maxOps then
            local charged=pendingOperations;pendingOperations=0
            coroutine.yield(charged)
        elseif stepLimit and pendingOperations%4==0 and stepLimit.clock()>=stepLimit.deadline then
            local charged=pendingOperations;pendingOperations=0
            coroutine.yield(charged)
        end
    end
    local programs,childOrder,nodeText={},{},{}
    local requiredKinds={}
    local outputKind=scope.kind or "entity"
    local function prepare(node)
        if node.type=="not" then nodeText[node.child]=Query.format(node.child) end
        if node.type=="predicate" and node.op=="matches" then
            local program,err=programs[node]
            if not program then program,err=Regex.compile(node.value.value,node.flags,suppliedLimits.regex) end
            if not program then return nil,err end
            programs[node]=program
        end
        if node.type=="group" and (node.within or "entity")~="entity" then requiredKinds[node.within]=true end
        if node.children then for i=1,#node.children do local ok,err=prepare(node.children[i]); if not ok then return nil,err end end end
        if node.child then return prepare(node.child) end
        if node.type=="and" then
            local function cost(child)
                if child.type=="predicate" then return child.op=="matches" and 10 or 1 end
                if child.type=="text" then return 3 end
                if child.type=="group" then return 20 end
                return 5
            end
            local ordered={}
            for i=1,#node.children do ordered[i]={node=node.children[i],position=i} end
            table.sort(ordered,function(a,b) local ca,cb=cost(a.node),cost(b.node); return ca==cb and a.position<b.position or ca<cb end)
            childOrder[node]={}
            for i=1,#ordered do childOrder[node][i]=ordered[i].node end
        end
        return true
    end
    if not failure then
        local ok,err=prepare(ast)
        if not ok then failure=err end
        if outputKind=="entity" then
            local sole
            for kind in pairs(requiredKinds) do if sole then sole=false; break else sole=kind end end
            if sole then outputKind=sole end
        end
        if outputKind~="entity" then requiredKinds[outputKind]=true end
    end
    local membership
    local claimIdentities={}
    local function locationClaim(claim)
        local value=Catalog.locationClaim(claim,spend)
        local key,owner=Catalog.locationClaimIdentity(claim)
        if owner then claimIdentities[value]={key=key,owner=owner} end
        return value
    end
    result.outputKind=outputKind
    local virtualEntities,searchIds={},suppliedLimits.selectionIds and RecordIds.array(suppliedLimits.selectionIds) or catalog.idSource
    local function searchSize() return searchIds.count or #searchIds end
    local function searchId(index) return searchIds.kind and RecordIds.at(searchIds,index) or searchIds[index] end
    local function extendSearch(id)
        if searchIds.kind then searchIds=RecordIds.concat({searchIds,RecordIds.array({id})}) else searchIds[#searchIds+1]=id end
    end
    local function resolve(id) return virtualEntities[id] or Catalog.resolve(catalog,id,spend) end
    local visibilitySeen=deferred and RecordIds.builder(catalog.idSource)
    local visibilityAllowed=deferred and RecordIds.builder(catalog.idSource)
    local visibilityFrozen=false
    local requestVisibility={}
    local visibilityTouches=0
    local function visible(entity,unknown)
        if suppliedLimits.snapshotVisibility then
            local snapshot=suppliedLimits.snapshotVisibility
            if RecordIds.has(snapshot.seen,entity.id) then return RecordIds.has(snapshot.allowed,entity.id) end
            if suppliedLimits.preparationWindow and includeEntity then
                visibilityTouches=visibilityTouches+1
                if requestVisibility[entity.id]~=nil then return requestVisibility[entity.id] end
                local ok,allowed=pcall(includeEntity,entity)
                if not ok then JobBoundary.fail("Visibility predicate failed") end
                requestVisibility[entity.id]=allowed==true
                return allowed==true
            end
            if unknown then unknown("Visibility was not captured for this location in the matching snapshot") end
            return false
        end
        if not filterVisibility then return true end
        if deferred then
            if visibilityFrozen then
                if RecordIds.has(visibilitySeen,entity.id) then return RecordIds.has(visibilityAllowed,entity.id) end
            elseif visibilitySeen.has(entity.id) then return visibilityAllowed.has(entity.id) end
            if visibilityFrozen then
                if unknown then unknown("Visibility was not captured for this location in the matching snapshot") end
                return false
            end
        end
        local ok,allowed=pcall(includeEntity,entity)
        if not ok then JobBoundary.fail("Visibility predicate failed") end
        if deferred then
            local ordinal=Catalog.indexOf(catalog,entity.id)
            visibilitySeen.add(ordinal,entity.id)
            if allowed==true then visibilityAllowed.add(ordinal,entity.id) end
        end
        return allowed==true
    end
    local function claimsFor(entity,context)
        if context and context.claims then return context.claims end
        return entity.claims or {}
    end
    local function groupingKind(entity)
        return entity.kind=="memory_container" and "container" or entity.kind
    end
    local locationState={cache={},count=0,visits=0,facts={},edges={},edgeCount=0,result=result,reason=reason}
    local locationParents={in_container=true,in_room=true,in_building=true,in_area=true,located_at=true,at=true,
        part_of=true,member_of=true,location=true,within=true}
    local function pointsFor(entity,context,owner)
        owner=owner or locationState
        local cached=not context and owner.cache[entity.id]
        if cached then return cached.points,cached.candidates,cached.complete end
        local points,seen={},{ }
        local candidates={}
        local complete,full=true,false
        local function gap(message)
            complete=false;owner.result.locationsComplete=false;owner.reason(message)
        end
        local function add(point)
            if validPoint(point) then
                local key=tostring(point.mapId) .. "|" .. tostring(point.z) .. "|" .. point.x .. "|" .. point.y
                if not seen[key] then
                    if #points>=limits.maxLocations then gap("Location candidates exceed the per-entity limit");full=true; return nil end
                    seen[key]=true; points[#points+1]=point
                end
                return key
            end
        end
        add(entity.point); add(entity.properties and entity.properties.point)
        local claims=claimsFor(entity,context)
        for i=1,#claims do
            spend()
            local claim=claims[i]
            if claim.applicability~="incompatible" then
                add(claim.point)
                if claim.locationId then
                    local location=resolve(claim.locationId)
                    if location then
                        add(location.point); add(location.properties and location.properties.point)
                        for j=1,#(location.claims or {}) do spend(); if location.claims[j].applicability~="incompatible" then add(location.claims[j].point) end end
                    end
                end
            end
        end
        if #points==0 and context then add(context.point) end
        if not context then
            local level={{id=entity.id,depth=0}}
            local relations,visits=0,0
            owner.facts=owner.facts or {};owner.edges=owner.edges or {};owner.edgeCount=owner.edgeCount or 0
            owner.candidateFacts=owner.candidateFacts or {}
            local candidateBuilder=Candidates.builder(owner.candidateFacts,limits.maxLocations,gap,spend,catalog)
            local function candidate(target,point,visit)
                local key=add(point)
                if key and not candidateBuilder.add(target,point,visit,key.."\0"..target.id) then full=true end
            end
            while #level>0 and not full do
                local following={}
                for _,entry in ipairs(level) do
                    while not full do
                        local visit=entry
                        if entry.read then
                            local edge=entry.read()
                            if not edge then break end
                            spend();relations=relations+1
                            if relations>limits.maxRelations then gap("Location candidates exceed the relation limit");full=true;break end
                            if type(edge)=="table" and (edge.kind=="possible_source" or entry.parent.depth>0 and locationParents[edge.kind])
                                and (not edge.claim or edge.claim.applicability~="incompatible") then
                                local ancestor,cycle=entry.parent,false
                                while ancestor do
                                    spend()
                                    if ancestor.id==edge.to then cycle=true;break end
                                    ancestor=ancestor.parent
                                end
                                if not cycle and entry.parent.depth>=limits.maxJoinDepth then
                                    gap("A location candidate exceeds the depth limit");visit=nil
                                elseif not cycle then
                                    local key=edge.claim and edge.claim.sourceId and edge.claim.id and edge.claim.sourceId.."\0"..edge.claim.id.."\0"..edge.id.."\0"..edge.from.."\0"..edge.to
                                    if key then
                                        local shared=owner.edges[key]
                                        if shared then edge=shared
                                        elseif owner.edgeCount<limits.maxJoinVisits then owner.edges[key]=edge;owner.edgeCount=owner.edgeCount+1 end
                                    end
                                    visit={id=edge.to,depth=entry.parent.depth+1,parent=entry.parent,edge=edge}
                                else visit=nil end
                            else visit=nil end
                        end
                        if visit then
                            spend();visits=visits+1
                            if visits>limits.maxJoinVisits then gap("Location candidates exceed the visit limit");full=true;break end
                            local target=owner.facts[visit.id]
                            if target==nil then
                                if visit.depth>0 then
                                    if owner.visits>=limits.maxLocationVisits then
                                        gap("Search reached the total location visit limit; refine to inspect more candidates");full=true;break
                                    end
                                    owner.visits=owner.visits+1
                                end
                                target=resolve(visit.id);owner.facts[visit.id]=target or false
                            end
                            if not target then gap("A location candidate refers to an unavailable entity")
                            elseif visible(target,gap) then
                                local located=false
                                if visit.depth>0 then
                                    local function mapped(point)
                                        if validPoint(point) then located=true;candidate(target,point,visit) end
                                    end
                                    mapped(target.point);mapped(target.properties and target.properties.point)
                                    for i=1,#(target.claims or {}) do
                                        spend()
                                        local claim=target.claims[i]
                                        if claim.applicability~="incompatible" then mapped(claim.point) end
                                    end
                                end
                                if not located then following[#following+1]={parent=visit,read=Catalog.relations(catalog,visit.id,spend)} end
                            end
                        end
                        if not entry.read then break end
                    end
                    if full then break end
                end
                level=following
            end
            candidates=candidateBuilder.finish()
            if suppliedLimits.deferDetails and owner.count>=128 then owner.cache={};owner.count=0 end
            owner.cache[entity.id]={points=points,candidates=candidates,complete=complete};owner.count=owner.count+1
        end
        return points,candidates,complete
    end
    local function valuesFor(entity,field,context)
        local values,properties={},entity.properties or {}
        local claims=claimsFor(entity,context)
        if field=="id" or field=="kind" or field=="name" then
            append(values,entity[field])
            if field=="id" and entity.kind=="remembered_item" and type(properties.itemId)=="string" then
                append(values,properties.itemId:sub(1,5)=="item:" and properties.itemId or "item:" .. properties.itemId)
            end
        elseif field=="alias" or field=="aliases" then append(values,entity.aliases)
        elseif field=="source" or field=="evidence" or field=="applicability" or field=="certainty" or field=="lineage" then
            local key=({source="sourceId",lineage="lineageId"})[field] or field
            for i=1,#claims do spend(); if claims[i][key]==nil then values.unknown=true else append(values,claims[i][key]) end end
            if #claims==0 then append(values,field=="source" and entity.sourceIds or entity[field] or properties[field]) end
        elseif field=="observed.age" or field=="memory.age" then
            for i=1,#claims do
                spend()
                local observed=claims[i].observedGameHours
                if claims[i].evidence=="observation" or observed~=nil then
                    if observed and scope.nowGameHours and scope.nowGameHours>=observed then append(values,scope.nowGameHours-observed,"game_hours") else values.unknown=true end
                end
            end
            if #values==0 then append(values,atPath(properties,field),"game_hours") end
        elseif field=="floor" or field=="map" or field=="x" or field=="y" or field=="z" then
            local points,_,complete=pointsFor(entity,context)
            if not complete then values.unknown=true end
            if (field=="x" or field=="y" or field=="z") and #points>1 then values.unknown=true
            else for i=1,#points do append(values,points[i][field=="floor" and "z" or field=="map" and "mapId" or field]) end end
            if #values==0 then append(values,atPath(properties,field)) end
        elseif field=="memory.state" and not atPath(properties,field) and (properties.memoryId or entity.kind=="remembered_item") then
            for _,key in ipairs({"entered","inspected","observedEmpty","contentsRemembered","changedSinceObservation","manualComplete","excluded","quarantined"}) do
                if properties[key]==true then append(values,key) end
            end
            values.known=true
        else append(values,atPath(properties,field),(properties.units and properties.units[field]) or defaultUnits[field]) end
        if values.truncated then reason("A property exceeds the per-entity value limit") end
        return values
    end
    local function compare(actual,wanted,op)
        local a,b=actual.value,wanted.value
        if type(a)~=type(b) then return UNKNOWN end
        if type(a)=="number" then
            if a~=a or math.abs(a)==math.huge then return UNKNOWN end
            if wanted.unit then
                local actualUnit=actual.unit and unitTable[actual.unit]
                local wantedUnit=unitTable[wanted.unit]
                if not actualUnit or not wantedUnit or actualUnit[1]~=wantedUnit[1] then return UNKNOWN end
                a,b=a*actualUnit[2],b*wantedUnit[2]
            end
        elseif type(a)=="string" then
            if not Catalog.textFits(a,limits.maxFieldBytes,spend) then reason("An input field exceeds the byte limit"); return UNKNOWN end
            a,b=fold(a),fold(b)
        elseif op~="=" and op~="!=" then return UNKNOWN end
        local yes
        if op=="=" or op=="!=" then yes=a==b
        elseif op=="<" then yes=a<b elseif op=="<=" then yes=a<=b
        elseif op==">" then yes=a>b elseif op==">=" then yes=a>=b end
        if op=="!=" then yes=not yes end
        return yes and TRUE or FALSE
    end
    local function fuzzyMatch(a,b)
        if #a>limits.maxFuzzyLength or #b>limits.maxFuzzyLength or math.abs(#a-#b)>limits.fuzzyDistance then return false end
        local distance=limits.fuzzyDistance
        local previous={}
        for j=0,math.min(#b,distance) do previous[j]=j end
        for i=1,#a do
            spend()
            local row={}
            if i<=distance then row[0]=i end
            local minimum=distance+1
            for j=math.max(1,i-distance),math.min(#b,i+distance) do
                local cost=a:byte(i)==b:byte(j) and 0 or 1
                row[j]=math.min((row[j-1] or distance+1)+1,(previous[j] or distance+1)+1,(previous[j-1] or distance+1)+cost)
                minimum=math.min(minimum,row[j])
            end
            if minimum>distance then return false end
            previous=row
        end
        return (previous[#b] or distance+1)<=distance
    end
    local function textValues(entity)
        local values=Catalog.textValues(entity,limits.maxTextValues,spend,suppliedLimits.aliases)
        if values.rememberedTruncated then reason("Remembered text values exceed the per-entity limit") end
        if values.truncated then reason("Search text exceeds the per-entity value limit") end
        return values
    end
    local function proof(entity,node,context,details)
        local claims=claimsFor(entity,context)
        local ids={}
        for i=1,#claims do if claims[i].id then ids[#ids+1]=claims[i].id end end
        return {entityId=entity.id,field=node.field or "text",operator=node.op or "text",value=node.value,groupId=context and context.groupId,
            claimIds=ids,evidence=claims,joinEvidence=context and context.pathClaims,detail=details}
    end
    local evaluate
    local function predicate(node,entity,context)
        local values=valuesFor(entity,node.field,context)
        if node.op=="unknown" then return (not values.known or values.unknown) and TRUE or FALSE
        elseif node.op=="known" then return (values.known and not values.unknown) and TRUE or FALSE end
        if #values==0 then
            if not values.known or values.unknown then return UNKNOWN end
            return (node.op=="!=" or node.op=="not_in") and TRUE or FALSE
        end
        local uncertain=values.unknown or false
        local negative=node.op=="!=" or node.op=="not_in"
        for i=1,#values do
            spend()
            local state=FALSE
            if node.op=="matches" then
                if type(values[i].value)~="string" then state=UNKNOWN
                else
                    local matcher,err=Regex.newMatcher(programs[node],values[i].value)
                    if not matcher then reason(err); state=UNKNOWN
                    else
                        local update
                        repeat spend(); update=matcher.step(1) until update.done
                        if update.error then reason(update.error); state=UNKNOWN else state=update.result and TRUE or FALSE end
                    end
                end
            elseif node.op=="in" or node.op=="not_in" then
                local missing=false
                for j=1,#node.values do
                    spend()
                    local match=compare(values[i],node.values[j],"=")
                    if match==TRUE then state=TRUE; break elseif match==UNKNOWN then missing=true end
                end
                if state~=TRUE and missing then state=UNKNOWN end
            else state=compare(values[i],node.value,negative and "=" or node.op) end
            if state==TRUE then
                if negative then return FALSE end
                return TRUE
            elseif state==UNKNOWN then uncertain=true end
        end
        if uncertain then return UNKNOWN end
        return negative and TRUE or FALSE
    end
    local function textPredicate(node,entity)
        if node.value=="" then return TRUE,"all" end
        local terms={}
        if node.phrase then terms[1]=fold(node.value) else for term in tokens(fold(node.value),"%S+") do terms[#terms+1]=term end end
        local values=textValues(entity)
        local uncertain,usedFuzzy=values.unknown or false,false
        for i=1,#terms do
            local found=false
            for j=1,#values do
                spend()
                local value=values[j].value
                if type(value)=="string" then
                    if not Catalog.textFits(value,limits.maxFieldBytes,spend) then uncertain=true; reason("An input field exceeds the byte limit")
                    else
                        value=fold(value)
                        if value:find(terms[i],1,true) then found=true; break end
                        if suppliedLimits.fuzzy and not node.phrase then
                            for token in tokens(value,"[^%s%p]+") do
                                if fuzzyMatch(terms[i],token) then found=true; usedFuzzy=true; break end
                            end
                            if found then break end
                        end
                    end
                end
            end
            if not found then return uncertain and UNKNOWN or FALSE end
        end
        return TRUE,usedFuzzy and "fuzzy alias/name/ID" or "ID/name/alias/remembered item"
    end
    local function combine(node,entity,context,trace)
        local unknown=false
        local conjunction=node.type=="and" or node.type=="group" and node.mode=="all"
        local children=childOrder[node] or node.children
        for i=1,#children do
            local childTrace={}
            local state=evaluate(children[i],entity,context,childTrace)
            if conjunction and state==FALSE then return FALSE end
            if not conjunction and state==TRUE then for j=1,#childTrace do trace[#trace+1]=childTrace[j] end; return TRUE end
            if state==UNKNOWN then unknown=true end
            if state==TRUE then for j=1,#childTrace do trace[#trace+1]=childTrace[j] end end
        end
        return unknown and UNKNOWN or conjunction and TRUE or FALSE
    end
    local seedCache={}
    local function memberSeeds(node)
        if not catalog.postings and not catalog.detailProjection then return nil end
        if limits.maxFieldBytes<(catalog.identityMaxBytes or 768) then return nil end
        if seedCache[node]~=nil then return seedCache[node] or nil end
        local ids
        if node.type=="predicate" and node.field=="id" then
            if node.op=="=" and node.value.type=="string" then ids={node.value.value}
            elseif node.op=="in" then
                ids={}
                for _,value in ipairs(node.values) do if value.type~="string" then ids=nil;break end;ids[#ids+1]=value.value end
            end
        elseif node.type=="and" then
            for _,child in ipairs(node.children) do local values=memberSeeds(child);if values and (not ids or #values<#ids) then ids=values end end
        elseif node.type=="or" then
            ids={};local seen={}
            for _,child in ipairs(node.children) do
                local values=memberSeeds(child)
                if not values then ids=nil;break end
                for _,id in ipairs(values) do if not seen[id] then seen[id]=true;ids[#ids+1]=id end end
            end
        end
        if ids and node.type=="predicate" then
            local actual,seen={},{ }
            for _,value in ipairs(ids) do
                for _,id in ipairs(Catalog.matchingIds(catalog,value,spend)) do if not seen[id] then seen[id]=true;actual[#actual+1]=id end end
                for id in pairs(virtualEntities) do if fold(id)==fold(value) and not seen[id] then seen[id]=true;actual[#actual+1]=id end end
            end
            ids=actual
        end
        seedCache[node]=ids or false
        return ids
    end
    local scopeMatch
    local function evaluateGroup(node,group,trace)
        local all=node.mode=="all"
        local unknown=false
        local members
        for i=1,#node.children do
            local childMatched,childUnknown=false,false
            local seeds=memberSeeds(node.children[i])
            local candidates={}
            local coverage=catalog.coverage or {}
            local incomplete=coverage.partial or coverage.complete==false or coverage.locationComplete==false or coverage.relationsComplete==false
            if seeds and group.kind~="area" and group.kind~="route" then
                for _,id in ipairs(seeds) do
                    local entity=resolve(id)
                    if entity then
                        local member,partial=membership.match(entity,group)
                        if member then candidates[#candidates+1]=member end
                        incomplete=incomplete or partial
                    end
                    spend()
                end
            else
                members=members or membership.members(group)
                candidates=members;incomplete=members.partial
            end
            for _,member in ipairs(candidates) do
                spend()
                local entity=resolve(member.id)
                local childTrace={}
                local context={groupId=group.id,claims=member.claims,pathClaims=member.pathClaims,point=entityPoint(group,group.claims or {})}
                local scoped=scopeMatch(entity,true,context)
                local state=scoped==FALSE and FALSE or evaluate(node.children[i],entity,context,childTrace)
                if scoped==UNKNOWN and state~=FALSE then state=UNKNOWN end
                if state==TRUE then
                    childMatched=true
                    for _,value in ipairs(childTrace) do trace[#trace+1]=value end
                    break
                elseif state==UNKNOWN then childUnknown=true end
            end
            if childMatched and not all then return TRUE end
            if not childMatched then
                if childUnknown or incomplete then unknown=true elseif all then return FALSE end
            end
        end
        if unknown then return UNKNOWN end
        return all and TRUE or FALSE
    end
    evaluate=function(node,entity,context,trace)
        spend()
        if node.type=="text" then
            local state,details=textPredicate(node,entity)
            if state==TRUE then trace[#trace+1]=proof(entity,node,context,details) end
            return state
        elseif node.type=="predicate" then
            local state=predicate(node,entity,context)
            if state==TRUE then trace[#trace+1]=proof(entity,node,context) end
            return state
        elseif node.type=="not" then
            local state=evaluate(node.child,entity,context,{})
            if state==UNKNOWN then return UNKNOWN end
            if state==FALSE then trace[#trace+1]={entityId=entity.id,operator="not",expression=nodeText[node.child],groupId=context and context.groupId}; return TRUE end
            return FALSE
        elseif node.type=="group" and (node.within or "entity")~="entity" then
            if entity.kind==node.within then return evaluateGroup(node,entity,trace) end
            local candidates,incomplete=membership.ancestors(entity,node.within)
            local uncertain=incomplete==true
            if not candidates then return UNKNOWN end
            for id in pairs(candidates) do
                local group=resolve(id)
                if group then
                    local localTrace={}
                    local state=evaluateGroup(node,group,localTrace)
                    if state==TRUE then for i=1,#localTrace do trace[#trace+1]=localTrace[i] end; return TRUE elseif state==UNKNOWN then uncertain=true end
                end
            end
            return uncertain and UNKNOWN or FALSE
        end
        return combine(node,entity,context,trace)
    end
    local function buildGroups()
        if not Tables.any(requiredKinds) then return end
        membership=Membership.new(Catalog.project(catalog),resolve,spend,limits,reason,visible,scope,virtualEntities,locationClaim)
        local function virtual(kind,data,point)
            local id=data.id or kind..":current"
            if not Catalog.has(catalog,id) then
                virtualEntities[id]={id=id,kind=kind,name=data.name or (kind=="route" and "Current route" or "Nearby area"),aliases={},
                    properties={point=point},claims={{id=id..":scope",sourceId="private_"..kind,lineageId=id,evidence="annotation",applicability="matched",certainty="user-defined",point=point}}}
                extendSearch(id)
            end
        end
        local routePoints=scope.route and (scope.route.points or scope.route.geometry)
        if requiredKinds.route and routePoints and #routePoints>=2 then virtual("route",scope.route,routePoints[1]) end
        if requiredKinds.area and scope.area then virtual("area",scope.area,scope.area.center) end
    end
    scopeMatch=function(entity,member,context)
        if not visible(entity) then return FALSE end
        if not member and outputKind~="entity" and groupingKind(entity)~=outputKind then return FALSE end
        local unknown=false
        if scope.floor~=nil then
            local values=valuesFor(entity,"floor",context)
            local found=false
            for i=1,#values do if values[i].value==scope.floor then found=true; break end end
            if not found then if not values.known or values.unknown then unknown=true else return FALSE end end
        end
        if scope.region~=nil then
            local values=valuesFor(entity,"region",context)
            if #values==0 then unknown=true
            else
                local found=false
                for i=1,#values do if values[i].value==scope.region then found=true end end
                if not found then return FALSE end
            end
        end
        if scope.selection and not member then
            local selected=scope.selection.entityIds or scope.selection
            local found=selected[entity.id]==true
            if not found then for i=1,#selected do spend(); if selected[i]==entity.id then found=true; break end end end
            if not found then return FALSE end
        end
        if scope.route and not (not member and entity.kind=="route") then
            local route=scope.route
            if route.mode and route.mode~="spatial" then
                local detour=valuesFor(entity,"route.detour")
                if #detour==0 or type(route.maxDetour)~="number" then unknown=true
                else
                    local state=compare(detour[1],{type="number",value=route.maxDetour,unit="tiles"},"<=")
                    if state==UNKNOWN then unknown=true elseif state==FALSE then return FALSE end
                end
            else
                local pointsForEntity,_,complete=pointsFor(entity,context)
                local points=route.points or route.geometry
                if #pointsForEntity==0 or type(points)~="table" or #points<2 or type(route.width)~="number" then unknown=true
                else
                    local found=false
                    for p=1,#pointsForEntity do
                        local point=pointsForEntity[p]
                        for i=2,#points do
                            spend()
                            if pointMatches(point,points[i-1]) and pointMatches(point,points[i]) and segmentDistanceSquared(point,points[i-1],points[i])<=route.width*route.width then found=true; break end
                        end
                        if found then break end
                    end
                    if not found then if complete then return FALSE else unknown=true end end
                end
            end
        end
        if scope.area and not (not member and entity.kind=="area") then
            local points,_,complete=pointsFor(entity,context)
            if #points==0 then unknown=true
            else
                local found=false
                for i=1,#points do spend(); if pointMatches(points[i],scope.area.center) and segmentDistanceSquared(points[i],scope.area.center,scope.area.center)<=scope.area.radius^2 then found=true; break end end
                if not found then if complete then return FALSE else unknown=true end end
            end
        end
        return unknown and UNKNOWN or TRUE
    end
    local function rowEvidence(entity,trace,candidates)
        local evidence,seen={},{}
        local function collect(claim)
            local identity=claimIdentities[claim]
            local owner=identity and identity.owner or false
            local key=identity and identity.key or claim.id or claim
            local claims=seen[owner]
            if not claims then claims={};seen[owner]=claims end
            if not claims[key] then claims[key]=true;evidence[#evidence+1]=claim end
        end
        for i=1,#(entity.claims or {}) do collect(entity.claims[i]) end
        for i=1,#trace do
            for j=1,#(trace[i].evidence or {}) do collect(trace[i].evidence[j]) end
            for j=1,#(trace[i].joinEvidence or {}) do collect(trace[i].joinEvidence[j]) end
            local member=resolve(trace[i].entityId)
            local wanted={}
            for j=1,#(trace[i].claimIds or {}) do wanted[trace[i].claimIds[j]]=true end
            if member then for j=1,#(member.claims or {}) do if wanted[member.claims[j].id] then collect(member.claims[j]) end end end
        end
        return Candidates.evidenceView(evidence,candidates)
    end
    local facetScratch={}
    for i,field in ipairs(facetFields) do facetScratch[i]={field=field,values={},seen={}} end
    local function facetValues(entity)
        for i,field in ipairs(facetFields) do
            spend()
            local delta=facetScratch[i]
            for j=#delta.values,1,-1 do delta.seen[delta.values[j]]=nil;delta.values[j]=nil end
            local values
            delta.unprepared=false
            if suppliedLimits.basicRows and (field=="map" or field=="floor") and not locationState.cache[entity.id] then
                values={}
                append(values,entity.properties and entity.properties[field])
                local function direct(point) if validPoint(point) then append(values,field=="map" and point.mapId or point.z) end end
                direct(entity.point);direct(entity.properties and entity.properties.point)
                for _,claim in ipairs(entity.claims or {}) do if claim.applicability~="incompatible" then direct(claim.point) end;spend() end
                delta.unprepared=true
            else values=valuesFor(entity,field) end
            delta.unknown=not values.known or values.unknown or false
            for j=1,#values do
                local value=tostring(values[j].value)
                if not delta.seen[value] then delta.seen[value]=true;delta.values[#delta.values+1]=value end
            end
        end
        return facetScratch
    end
    local function commitFacets(deltas)
        for i=1,#deltas do
            local delta=deltas[i]
            local facet=result.facets[delta.field]
            if not facet then facet={values={},unknown=0,partial=false}; result.facets[delta.field]=facet end
            if delta.unknown then facet.unknown=facet.unknown+1 end
            if delta.unprepared then
                facet.partial=true;facet.partialReason="joined_locations_not_prepared";facet.unpreparedCount=(facet.unpreparedCount or 0)+1
            end
            for j=1,#delta.values do local value=delta.values[j]; facet.values[value]=(facet.values[value] or 0)+1 end
        end
    end
    local function kindConstraint(node)
        if node.type=="predicate" and node.field=="kind" then
            if node.op=="=" and node.value.type=="string" then return {[fold(node.value.value)]=true} end
            if node.op=="in" then
                local allowed={}
                for i=1,#node.values do if node.values[i].type~="string" then return nil end; allowed[fold(node.values[i].value)]=true end
                return allowed
            end
        elseif node.type=="and" or node.type=="or" then
            local allowed
            for i=1,#node.children do
                local child=kindConstraint(node.children[i])
                if node.type=="or" and not child then return nil end
                if child then
                    if not allowed then allowed=child
                    elseif node.type=="and" then for kind in pairs(allowed) do if not child[kind] then allowed[kind]=nil end end
                    else for kind in pairs(child) do allowed[kind]=true end end
                end
            end
            return allowed
        end
        return nil
    end
    local function mergePostings(lists)
        local selected=RecordIds.builder(catalog.idSource,spend,true)
        for _,list in ipairs(lists) do
            local series=list.kind and list or RecordIds.postings(list,catalog.idSource,0)
            for index=1,series.count do
                local ordinal=RecordIds.baseOrdinal(series,index)
                local id
                if not ordinal then id=RecordIds.at(series,index);ordinal=Catalog.indexOf(catalog,id) end
                if ordinal then selected.add(ordinal) elseif id and virtualEntities[id] then selected.add(nil,id) end
                spend()
            end
        end
        return selected.finish()
    end
    local function kindCandidates(allowed)
        local postings=catalog.postings
        local layers=postings and (postings.facetLayers or {{facets=postings.facets,idSource=catalog.idSource,offset=0,partial=postings.partial}})
        if not layers or postings.partial then return end
        local lists={}
        for _,layer in ipairs(layers) do
            if layer.partial or not layer.facets or not layer.facets.kind and layer.idSource.count>0 then return end
            for kind,list in pairs(layer.facets.kind or {}) do
                if allowed[fold(tostring(kind))] then lists[#lists+1]=RecordIds.postings(list,layer.idSource,layer.offset) end
                spend()
            end
        end
        return #lists==1 and lists[1] or mergePostings(lists)
    end
    local function prefilter()
        local allowed=kindConstraint(ast)
        if outputKind~="entity" then
            local outputKinds={[fold(outputKind)]=true}
            if outputKind=="container" then outputKinds.memory_container=true end
            if allowed then for kind in pairs(allowed) do if not outputKinds[kind] then allowed[kind]=nil end end else allowed=outputKinds end
        end
        if not allowed then return end
        local candidates=kindCandidates(allowed)
        if not candidates then return end
        searchIds=candidates
        for id,entity in pairs(virtualEntities) do if allowed[fold(entity.kind)] then extendSearch(id) end end
        result.prefilter={index="kind",candidates=searchSize(),catalog=Catalog.count(catalog)}
    end
    local function blockPrefilter(index)
        if not index.complete or Tables.any(requiredKinds) or limits.maxTextValues<index.maxValues
            or limits.maxFieldBytes<index.maxBytes then return end
        local best,bestIds,bestCost
        local function candidate(value,fuzzy)
            if value=="" then return end
            local parts=fuzzy and #value<=limits.maxFuzzyLength and limits.fuzzyDistance+1 or 1
            if #value<parts then return end
            if fuzzy then for at=1,#value do if value:byte(at)>127 then return end end end
            local fragments={}
            local function estimate(fragment)
                if not index.gramBlocks then return math.huge end
                local width=math.min(3,#fragment)
                local cost
                for at=1,#fragment-width+1 do
                    local bucket=index.gramBlocks[width][fragment:sub(at,at+width-1)]
                    local amount=Catalog.textGramFrequency(bucket)
                    if not cost or amount<cost then cost=amount end
                end
                return cost or 0
            end
            local estimated=0
            for part=1,parts do
                local first=math.floor((part-1)*#value/parts)+1
                local last=math.floor(part*#value/parts)
                local fragment=Text.toBytes(value:sub(first,last),limits.maxFieldBytes,spend)
                if not fragment then return end
                fragments[#fragments+1]=fragment;estimated=estimated+estimate(fragment)
            end
            if parts>1 and index.gramBlocks then
                for width=1,math.min(3,#value) do
                    local choices,seen={},{ }
                    for at=1,#value-width+1 do
                        local gram=value:sub(at,at+width-1)
                        if not seen[gram] then seen[gram]=true;choices[#choices+1]={value=gram,cost=estimate(gram)} end
                        spend()
                    end
                    local required=width*limits.fuzzyDistance+1
                    if #choices>=required then
                        table.sort(choices,function(a,b) return a.cost==b.cost and a.value<b.value or a.cost<b.cost end)
                        local alternative,cost={},0
                        for index=1,required do alternative[index]=choices[index].value;cost=cost+choices[index].cost end
                        if cost<estimated then fragments,estimated=alternative,cost end
                    end
                end
            end
            local lists,cost={},0
            local tracker,distinct
            if bestCost then
                tracker,distinct=RecordIds.builder(catalog.idSource,spend,true),0
                for _,values in ipairs(index.fallbackLayers or {index.fallbackIds or {}}) do
                    for _,id in ipairs(values) do
                        local ordinal=Catalog.indexOf(catalog,id)
                        if ordinal then
                            if tracker.add(ordinal) then distinct=distinct+1 end
                        elseif id and virtualEntities[id] then
                            if tracker.add(nil,id) then distinct=distinct+1 end
                        end
                        spend()
                    end
                    spend()
                end
                if distinct>=bestCost then return end
            end
            for _,fragment in ipairs(fragments) do
                local ids={}
                local blockIds
                if index.gramBlocks and not fragment:find("\0",1,true) then
                    local width=math.min(3,#fragment)
                    local chosen,smallest
                    for at=1,#fragment-width+1 do
                        local bucket=index.gramBlocks[width][fragment:sub(at,at+width-1)]
                        local count=Catalog.textGramCount(bucket)
                        if not smallest or count<smallest then chosen,smallest=bucket,count end
                        if smallest==0 then break end
                        spend()
                    end
                    local seen={};blockIds={}
                    for position=1,smallest or 0 do
                        local ordinal=Catalog.textGramOrdinal(chosen,position)
                        if not seen[ordinal] then seen[ordinal]=true;blockIds[#blockIds+1]=ordinal end
                        spend()
                    end
                    for _,ordinal in ipairs(index.fallbackBlocks or {}) do if not seen[ordinal] then seen[ordinal]=true;blockIds[#blockIds+1]=ordinal end;spend() end
                end
                for position=1,blockIds and #blockIds or #index.blocks do
                    local block=index.blocks[blockIds and blockIds[position] or position]
                    local cursor=1
                    while true do
                        local found=block.text:find(fragment,cursor,true)
                        if not found then break end
                        local lo,hi=1,#block.starts/4
                        while lo<hi do
                            local mid=math.floor((lo+hi+1)/2)
                            if Data.number(block.starts,(mid-1)*4+1)<=found then lo=mid else hi=mid-1 end
                            spend()
                        end
                        local ordinal=Data.number(block.ordinals,(lo-1)*4+1)
                        local id=Catalog.idAt(catalog,ordinal+1)
                        if ids[#ids]~=id then
                            ids[#ids+1]=id
                            if tracker then
                                local mapped=Catalog.indexOf(catalog,id)
                                if mapped then
                                    if tracker.add(mapped) then distinct=distinct+1 end
                                elseif id and virtualEntities[id] then
                                    if tracker.add(nil,id) then distinct=distinct+1 end
                                end
                            end
                        end
                        cursor=found+1
                        spend()
                        if tracker and distinct>=bestCost then return end
                    end
                    spend()
                end
                lists[#lists+1]=ids;cost=cost+#ids
            end
            for i=1,#lists do lists[i]=RecordIds.array(lists[i]) end
            for _,values in ipairs(index.fallbackLayers or {index.fallbackIds or {}}) do lists[#lists+1]=RecordIds.array(values) end
            local ids=mergePostings(lists)
            if not bestCost or ids.count<bestCost then best,bestIds,bestCost=value,ids,ids.count end
        end
        local function term(node)
            if node.type=="text" then
                if node.phrase then candidate(fold(node.value),false)
                else for value in tokens(fold(node.value),"%S+") do candidate(value,suppliedLimits.fuzzy) end end
            elseif node.type=="predicate" and node.field=="name" and node.op=="=" and node.value.type=="string" then
                candidate(fold(node.value.value),false)
            elseif node.type=="and" then for _,child in ipairs(node.children) do term(child) end end
        end
        term(ast)
        if not best then return end
        local allowed=kindConstraint(ast)
        local filtered=RecordIds.builder(catalog.idSource,spend,true)
        for i=1,bestIds.count do
            local id=RecordIds.at(bestIds,i)
            local entity=resolve(id)
            if entity and (not allowed or allowed[fold(entity.kind)]) and (outputKind=="entity" or groupingKind(entity)==outputKind) then filtered.add(Catalog.indexOf(catalog,id),id) end
            spend()
        end
        searchIds=filtered.finish()
        result.prefilter={index="text",term=best,candidates=searchSize(),catalog=Catalog.count(catalog),
            touchedPostings=bestCost,fallbacks=#(index.fallbackIds or {})}
    end
    local function textPrefilter()
        local index=catalog.postings and catalog.postings.text
        if index and index.encoding=="blocks-v1" then blockPrefilter(index) end
    end
    local emptyQuery=ast and ast.type=="text" and ast.value==""
    local emptyTrace={}
    local function detailRow(entity,trace,owner)
        local points,candidates,complete=pointsFor(entity,nil,owner)
        if emptyQuery then trace={proof(entity,ast,nil,"all entities in the matching snapshot scope")} end
        return {id=entity.id,entity=entity,name=entity.name or entity.id,kind=entity.kind,
            point=complete and #points==1 and points[1] or nil,locationCount=#points,
            locationCandidates=candidates,locationsComplete=complete,
            requiresLocationChoice=Candidates.count(candidates)>0 or #points>1 or not complete and #points>0,
            matchedBy=trace,evidence=rowEvidence(entity,trace,candidates)}
    end
    local function basicRow(entity,trace)
        local direct
        local ambiguous=false
        local function add(point)
            if validPoint(point) then
                if direct and (direct.x~=point.x or direct.y~=point.y or direct.z~=point.z or direct.mapId~=point.mapId) then ambiguous=true
                else direct=point end
            end
        end
        add(entity.point);add(entity.properties and entity.properties.point)
        for _,claim in ipairs(entity.claims or {}) do if claim.applicability~="incompatible" then add(claim.point) end;spend() end
        if ambiguous then direct=nil end
        if emptyQuery then trace={proof(entity,ast,nil,"all entities in the matching snapshot scope")} end
        return {id=entity.id,entity=entity,name=entity.name or entity.id,kind=entity.kind,point=direct,
            locationCount=direct and 1 or 0,locationCandidates={},detailsPending=true,matchedBy=trace,evidence=rowEvidence(entity,trace,{})}
    end
    local detailContext
    if deferred then
        detailContext={_catalog=Catalog.project(catalog),queryAst=ast,scope=scope,catalogSignature=catalog.signature,pageSize=limits.maxResults,pending=true}
        result._catalog=detailContext._catalog;result.entityIds=nil;result.matchedIds=nil;result._matchBuilder=matchedBuilder
        result._context=detailContext;result.page=1;result.pageSize=limits.maxResults;result.pageCount=1;result.pagePending=false
    end
    local worker=JobBoundary.create(function()
        buildGroups()
        local candidateIds
        if candidateKinds and not suppliedLimits.selectionIds then candidateIds=kindCandidates(candidateKinds) end
        if not suppliedLimits.selectionIds then
            local ids=memberSeeds(ast)
            if ids then
                local candidates=RecordIds.builder(catalog.idSource,spend,true)
                for _,id in ipairs(ids) do
                    local ordinal=Catalog.indexOf(catalog,id)
                    if ordinal then candidates.add(ordinal) end
                    spend()
                end
                searchIds=candidates.finish()
                result.prefilter={index="identity",candidates=searchSize(),catalog=Catalog.count(catalog)}
            else prefilter();textPrefilter() end
        end
        for i=limits.startIndex,searchSize() do
            claimIdentities={}
            currentIndex=i
            spend()
            local id=searchId(i)
            if candidateIds and not RecordIds.has(candidateIds,id) and not (virtualEntities[id] and candidateKinds[fold(virtualEntities[id].kind)]) then
                if deferred and filterVisibility then visibilitySeen.add(Catalog.indexOf(catalog,id),id);spend() end
            else
                if result.examined>=limits.maxCandidates then reason("Search reached the candidate limit; continue or refine the query"); result.countExact=false; result.selectionComplete=false; break end
                local entity=resolve(id)
                if entity then
                    local visibilityStart=visibilityTouches
                    local scoped=scopeMatch(entity)
                    if scoped~=FALSE then
                        local trace=emptyQuery and emptyTrace or {}
                        local state=emptyQuery and TRUE or evaluate(ast,entity,nil,trace)
                        if scoped==UNKNOWN and state~=FALSE then state=UNKNOWN end
                        if state==TRUE then
                            local matchBasis=visibilityTouches>visibilityStart and "preparation_time" or "matching_snapshot"
                            local deltas=facetValues(entity)
                            result.total=result.total+1
                            if (deferred and matchedBuilder.count() or #matchedIds)<limits.maxMatches then
                                if deferred then matchedBuilder.add(Catalog.indexOf(catalog,entity.id),entity.id)
                                else matchedIds[#matchedIds+1]=entity.id end
                            else result.selectionTruncated=true; reason("Matching IDs exceed the selection limit; refine before selecting all") end
                            if #result.rows<limits.maxResults then
                                local row=suppliedLimits.basicRows and basicRow(entity,trace) or detailRow(entity,trace)
                                if visibilityTouches>visibilityStart then
                                    row.visibilityBasis="preparation_time";row.matchVisibilityBasis=matchBasis;row.visibilityWindow={}
                                    for key,value in pairs(suppliedLimits.preparationWindow) do row.visibilityWindow[key]=value end
                                end
                                result.rows[#result.rows+1]=row
                            elseif not suppliedLimits.deferDetails then reason("Matching rows exceed the display limit; total counts include undisplayed matches") end
                            commitFacets(deltas)
                        elseif state==UNKNOWN then result.unknown=result.unknown+1 end
                    end
                    result.examined=result.examined+1
                end
            end
            currentIndex=i+1
        end
        local coverage=catalog.coverage or {}
        if coverage.partial or coverage.complete==false then reason("Catalog coverage is partial") end
        if result.unknownMembership>0 then reason("Some location memberships are unknown") end
        for _,facet in pairs(result.facets) do facet.partial=facet.partial or result.partial end
        result.countExact=currentIndex>searchSize()
        result.selectionComplete=result.countExact and not result.selectionTruncated
        if currentIndex<=searchSize() then result.resume={startIndex=currentIndex,catalogSignature=catalog.signature,queryText=text,signature=signature} end
        Candidates.seal(locationState.candidateFacts)
        result.outputKind=outputKind
        if deferred then result.pageCount=math.max(1,math.ceil(matchedBuilder.count()/limits.maxResults)) end
        return true
    end)
    local completeSelection
    local function finalize()
        if deferred then
            result.matchIds=matchedBuilder.finish(spend);matchedBuilder=nil;result._matchBuilder=nil
            result.pageCount=math.max(1,math.ceil(result.matchIds.count/limits.maxResults))
            visibilitySeen=visibilitySeen.finish(spend);visibilityAllowed=visibilityAllowed.finish(spend)
            detailContext.matchIds=result.matchIds;detailContext.pending=false
            detailContext.visibility=filterVisibility and {seen=visibilitySeen,allowed=visibilityAllowed} or nil
            local options={}
            for key,value in pairs(suppliedLimits) do if key~="includeEntity" and key~="deferDetails" and key~="candidateKinds" then options[key]=value end end
            detailContext.options=options
            detailContext._pageFactory=Query.pageReader(detailContext)
            result._pageFactory=detailContext._pageFactory
            catalog=detailContext._catalog;searchIds=result.matchIds
            locationState.cache={};locationState.count=0
            includeEntity=nil;suppliedLimits=options
        end
        visibilityFrozen=true
        result.selectionComplete=completeSelection
        result.pending=false
        for _,facet in pairs(result.facets) do facet.partial=facet.partial or result.partial end
        return true
    end
    local function finishEvaluation()
        claimIdentities={}
        phase="finalizing"
        completeSelection=result.selectionComplete
        result.selectionComplete=false
        worker=JobBoundary.create(finalize)
    end
    local function cancel()
        reason("Search canceled");result.canceled=true;result.countExact=false;result.selectionComplete=false
        completeSelection=false
    end
    function job.cancel() canceled=true end
    function job.step(maxOps,frameBudget)
        if done then return {done=true,progress=1,result=not failure and result or nil,error=failure} end
        if failure and phase=="evaluating" then done=true; return {done=true,progress=1,error=failure} end
        local budget=tonumber(maxOps) or 1024
        if budget~=budget or budget<0 then budget=0 end
        budget=math.floor(math.min(budget,65536))
        if canceled then
            cancel()
            if phase=="evaluating" then finishEvaluation() end
        end
        while budget>0 and not done do
            if canceled then
                cancel()
                if phase=="evaluating" then finishEvaluation() end
            end
            if phase=="evaluating" and operations>=limits.maxOps then
                reason("Search reached the operation limit; continue or refine the query");result.countExact=false;result.selectionComplete=false
                result.resume={startIndex=currentIndex,catalogSignature=catalog.signature,queryText=text,signature=signature}
                finishEvaluation()
            end
            stepLimit=frameBudget
            stepRemaining=frameBudget and frameBudget.clock()>=frameBudget.deadline and 1 or budget
            local ok,value=JobBoundary.resume(worker)
            local charged=type(value)=="number" and value or pendingOperations+1
            if not ok or coroutine.status(worker)=="dead" then pendingOperations=0 end
            budget=budget-charged
            if phase=="evaluating" then operations=operations+charged else finalizationOperations=finalizationOperations+charged end
            if not ok then
                failure="Query evaluation failed: " .. tostring(value)
                result.partial=true;result.countExact=false;result.selectionComplete=false
                if phase=="evaluating" then finishEvaluation()
                else
                    done=true;worker=nil;result.pending=false
                    if detailContext then detailContext.pending=false end
                end
            elseif coroutine.status(worker)=="dead" then
                if phase=="evaluating" then finishEvaluation() else done=true;worker=nil end
            end
            if frameBudget and frameBudget.clock()>=frameBudget.deadline then break end
        end
        local progress=searchSize()==0 and 1 or math.min(0.999,currentIndex/math.max(1,searchSize()))
        if done then progress=1 end
        result.operations=operations
        result.finalizationOperations=finalizationOperations
        return {done=done,progress=progress,result=not failure and result or nil,error=done and failure or nil}
    end
    return job
end

return Query
