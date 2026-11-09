local Tables=require "KnoxAtlas/Tables"
local JobBoundary=require "KnoxAtlas/JobBoundary"
local Catalog=require "KnoxAtlas/Catalog"
local Regex = require "KnoxAtlas/Regex"
local Query = {}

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

local function fold(value)
    return (value:gsub("[A-Z]", function(char) return string.char(char:byte() + 32) end))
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
    local function literal(value)
        if value.type == "string" then return quote(value.value) end
        if value.type == "boolean" then return value.value and "true" or "false" end
        return string.format("%.17g",value.value) .. (value.unit and " " .. value.unit or "")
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
    return render(ast)
end

local function atPath(value,path)
    if type(value)~="table" then return nil end
    if value[path]~=nil then return value[path] end
    for part in path:gmatch("[^.]+") do
        if type(value)~="table" then return nil end
        value=value[part]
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
    if type(catalog)~="table" or type(catalog.ids)~="table" or type(catalog.entitiesById)~="table" then
        boundaryError="Expected a catalog snapshot"; catalog={ids={},entitiesById={},signature="invalid"}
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
    local currentIndex=limits.startIndex
    local matchedIds={}
    local result={rows={},entityIds=matchedIds,matchedIds=matchedIds,total=0,unknown=0,partial=false,facets={},reasons={},catalogSignature=catalog and catalog.signature,
        catalogRevision=catalog and catalog.revision,queryText=text,queryAst=ast,scope=scope,examined=0,countExact=false,selectionComplete=false,pending=true,unknownMembership=0,locationsComplete=true}
    local reasonSet={}
    local function reason(message)
        result.partial=true
        if not reasonSet[message] then reasonSet[message]=true; result.reasons[#result.reasons+1]=message end
    end
    local function spend() coroutine.yield() end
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
    local groups,memberships,parents={},{},{}
    result.outputKind=outputKind
    local virtualEntities,searchIds={},catalog.ids
    local function resolve(id) return virtualEntities[id] or catalog.entitiesById[id] end
    local function visible(entity)
        if not suppliedLimits.includeEntity then return true end
        local ok,allowed=pcall(suppliedLimits.includeEntity,entity)
        if not ok then JobBoundary.fail("Visibility predicate failed") end
        return allowed==true
    end
    local function claimsFor(entity,context)
        if context and context.claims then return context.claims end
        return entity.claims or {}
    end
    local function groupingKind(entity)
        return entity.kind=="memory_container" and "container" or entity.kind
    end
    local locationCache,locationVisits={},0
    local locationParents={in_container=true,in_room=true,in_building=true,in_area=true,located_at=true,at=true,
        part_of=true,member_of=true,location=true,within=true}
    local function pointsFor(entity,context)
        local cached=not context and locationCache[entity.id]
        if cached then return cached.points,cached.candidates,cached.complete end
        local points,seen,candidates,candidateByPoint={},{},{},{}
        local complete=true
        local function gap(message)
            complete=false; result.locationsComplete=false; reason(message)
        end
        local function add(point)
            if validPoint(point) then
                local key=tostring(point.mapId) .. "|" .. tostring(point.z) .. "|" .. point.x .. "|" .. point.y
                if not seen[key] then
                    if #points>=limits.maxLocations then gap("Location candidates exceed the per-entity limit"); return nil end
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
            local queue={{id=entity.id,depth=0}}
            local head,relations=1,0
            local function candidate(target,point,visit)
                local key=add(point)
                if not key then return end
                local value=candidateByPoint[key]
                if not value then
                    value={point=point,locationId=target.id,possible=true,evidence={},relationIds={},placementEvidence=target.claims or {}}
                    candidateByPoint[key]=value; candidates[#candidates+1]=value
                end
                local seenClaims,seenRelations={},{}
                for i=1,#value.evidence do seenClaims[value.evidence[i].id or value.evidence[i]]=true end
                for i=1,#value.relationIds do seenRelations[value.relationIds[i]]=true end
                local path={}
                while visit and visit.edge do path[#path+1]=visit.edge; visit=visit.parent end
                for i=#path,1,-1 do
                    spend()
                    local edge=path[i]
                    local claim=edge.claim
                    if claim and not seenClaims[claim.id or claim] then
                        if #value.evidence>=256 then gap("Location candidate evidence exceeds the per-location limit"); return end
                        value.evidence[#value.evidence+1]=claim; seenClaims[claim.id or claim]=true
                    end
                    if edge.id and not seenRelations[edge.id] then
                        if #value.relationIds>=256 then gap("Location candidate evidence exceeds the per-location limit"); return end
                        value.relationIds[#value.relationIds+1]=edge.id; seenRelations[edge.id]=true
                    end
                end
            end
            while head<=#queue do
                spend()
                local visit=queue[head]; head=head+1
                if visit.depth>0 then locationVisits=locationVisits+1 end
                local target=resolve(visit.id)
                if not target then gap("A location candidate refers to an unavailable entity")
                elseif visible(target) then
                    local located=false
                    if visit.depth>0 then
                        local function mapped(point)
                            if validPoint(point) then located=true; candidate(target,point,visit) end
                        end
                        mapped(target.point); mapped(target.properties and target.properties.point)
                        for i=1,#(target.claims or {}) do
                            spend()
                            local claim=target.claims[i]
                            if claim.applicability~="incompatible" then mapped(claim.point) end
                        end
                    end
                    if not located then
                        for _,edge in pairs(catalog.relationsByFrom and catalog.relationsByFrom[visit.id] or {}) do
                            spend()
                            relations=relations+1
                            if relations>limits.maxRelations then gap("Location candidates exceed the relation limit"); break end
                            if type(edge)=="table" and (edge.kind=="possible_source" or visit.depth>0 and locationParents[edge.kind])
                                and (not edge.claim or edge.claim.applicability~="incompatible") then
                                local ancestor,cycle=visit,false
                                while ancestor do
                                    spend()
                                    if ancestor.id==edge.to then cycle=true; break end
                                    ancestor=ancestor.parent
                                end
                                if not cycle then
                                    if visit.depth>=limits.maxJoinDepth then gap("A location candidate exceeds the depth limit")
                                    elseif #queue>=limits.maxJoinVisits then gap("Location candidates exceed the visit limit")
                                    elseif locationVisits+#queue-head+1>=limits.maxLocationVisits then
                                        gap("Search reached the total location visit limit; refine to inspect more candidates"); break
                                    else queue[#queue+1]={id=edge.to,depth=visit.depth+1,parent=visit,edge=edge} end
                                end
                            end
                        end
                    end
                end
                if relations>limits.maxRelations then break end
            end
            locationCache[entity.id]={points=points,candidates=candidates,complete=complete}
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
        if node.phrase then terms[1]=fold(node.value) else for term in fold(node.value):gmatch("%S+") do terms[#terms+1]=term end end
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
                            for token in value:gmatch("[^%s%p]+") do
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
    local scopeMatch
    local function evaluateGroup(node,group,trace)
        local kind=node.within
        local members=groups[kind] and groups[kind][group.id]
        if not members then return UNKNOWN end
        local all=node.mode=="all"
        local unknown=false
        for i=1,#node.children do
            local childMatched,childUnknown=false,false
            for j=1,#members do
                spend()
                local member=members[j]
                local entity=resolve(member.id)
                local childTrace={}
                local context={groupId=group.id,claims=member.claims,pathClaims=member.pathClaims,point=entityPoint(group,group.claims or {})}
                local scoped=scopeMatch(entity,true,context)
                local state=scoped==FALSE and FALSE or evaluate(node.children[i],entity,context,childTrace)
                if scoped==UNKNOWN and state~=FALSE then state=UNKNOWN end
                if state==TRUE then
                    childMatched=true
                    for k=1,#childTrace do trace[#trace+1]=childTrace[k] end
                    break
                elseif state==UNKNOWN then childUnknown=true end
            end
            if childMatched and not all then return TRUE end
            if not childMatched then
                if childUnknown or members.partial then unknown=true elseif all then return FALSE end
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
            local candidates=memberships[entity.id] and memberships[entity.id][node.within]
            local uncertain=false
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
    local function addParent(child,parent,claim)
        if type(child)~="string" or type(parent)~="string" or child==parent then return end
        local list=parents[child]
        if not list then list={}; parents[child]=list end
        list[#list+1]={id=parent,claim=claim}
    end
    local forward={in_container=true,in_room=true,in_building=true,in_area=true,in_route=true,located_at=true,at=true,
        part_of=true,member_of=true,possible_source=true,spawns_in=true,distribution=true,source=true,location=true,
        observed_in=true,stored_in=true,spawn=true,within=true}
    local reverse={contains=true,has_room=true,has_container=true,has_member=true}
    local function buildGroups()
        if not Tables.any(requiredKinds) then return end
        local relationCount,membershipCount,joinsIncomplete=0,0,false
        local function mergeClaims(target,extra,members)
            local seen={}
            for i=1,#target do spend(); seen[target[i].id or target[i]]=true end
            for i=1,#extra do
                spend()
                local key=extra[i].id or extra[i]
                if not seen[key] then
                    if #target>=256 then members.partial=true; joinsIncomplete=true; reason("Location evidence exceeds the per-member limit"); break end
                    target[#target+1]=extra[i]; seen[key]=true
                end
            end
        end
        local function virtual(kind,data,point)
            local id=data.id or kind .. ":current"
            if not catalog.entitiesById[id] then
                virtualEntities[id]={id=id,kind=kind,name=data.name or (kind=="route" and "Current route" or "Nearby area"),aliases={},
                    properties={point=point},claims={{id=id .. ":scope",sourceId="private_" .. kind,lineageId=id,evidence="annotation",applicability="matched",certainty="user-defined",point=point}}}
                if searchIds==catalog.ids then local copy={}; for i=1,#catalog.ids do spend(); copy[i]=catalog.ids[i] end; searchIds=copy end
                searchIds[#searchIds+1]=id
            end
            return id
        end
        local routePoints=scope.route and (scope.route.points or scope.route.geometry)
        local routeId,areaId
        if requiredKinds.route and routePoints and #routePoints>=2 then routeId=virtual("route",scope.route,routePoints[1]) end
        if requiredKinds.area and scope.area then areaId=virtual("area",scope.area,scope.area.center) end
        for i=1,#searchIds do
            spend()
            local entity=resolve(searchIds[i])
            if entity then
                local p=entity.properties or {}
                for kind in pairs(requiredKinds) do
                    if groupingKind(entity)==kind then
                        groups[kind]=groups[kind] or {}
                        groups[kind][entity.id]={}
                    end
                end
                for _,kind in ipairs({"container","room","building","area","route"}) do addParent(entity.id,p[kind .. "Id"]) end
                for j=1,#(entity.claims or {}) do
                    spend()
                    local claim=entity.claims[j]
                    if claim.applicability~="incompatible" then addParent(entity.id,claim.locationId,claim) end
                end
                local point=entityPoint(entity,entity.claims or {})
                if point and visible(entity) then
                    if routeId then
                        for j=2,#routePoints do
                            spend()
                            if pointMatches(point,routePoints[j-1]) and pointMatches(point,routePoints[j])
                                and segmentDistanceSquared(point,routePoints[j-1],routePoints[j])<=(scope.route.width or 30)^2 then
                                addParent(entity.id,routeId); break
                            end
                        end
                    end
                    if areaId and pointMatches(point,scope.area.center)
                        and segmentDistanceSquared(point,scope.area.center,scope.area.center)<=scope.area.radius^2 then addParent(entity.id,areaId) end
                end
                for _,relation in pairs(catalog.relationsByFrom and catalog.relationsByFrom[entity.id] or {}) do
                    spend()
                    relationCount=relationCount+1
                    if relationCount>limits.maxRelations then reason("Location joins exceed the relation limit"); joinsIncomplete=true; break end
                    if type(relation)=="table" then
                        if not relation.claim or relation.claim.applicability~="incompatible" then
                            if forward[relation.kind] then addParent(relation.from or entity.id,relation.to,relation.claim)
                            elseif reverse[relation.kind] then addParent(relation.to,relation.from or entity.id,relation.claim)
                            else
                                local target=resolve(relation.to)
                                if target and requiredKinds[groupingKind(target)] then
                                    joinsIncomplete=true; reason("An unsupported location relation cannot establish group membership")
                                end
                            end
                        end
                    end
                end
            end
        end
        for i=1,#searchIds do
            local id=searchIds[i]
            local entity=resolve(id)
            if entity and visible(entity) then
                local queue={{id=id,depth=0,claims={},pathClaims={}}}
                local head,seen=1,{}
                memberships[id]={}
                while head<=#queue do
                    spend()
                    if head>limits.maxJoinVisits then reason("A location join exceeds the visit limit"); result.unknownMembership=result.unknownMembership+1; joinsIncomplete=true; break end
                    local visit=queue[head]; head=head+1
                    local target=resolve(visit.id)
                    local key=visit.id .. "|" .. (visit.claims[1] and (visit.claims[1].id or tostring(visit.claims[1])) or "")
                    if not seen[key] then
                        seen[key]=true
                        local targetKind=target and groupingKind(target)
                        if target and requiredKinds[targetKind] then
                            local members=groups[targetKind][target.id]
                            memberships[id][targetKind]=memberships[id][targetKind] or {}
                            local existing=memberships[id][targetKind][target.id]
                            if existing then
                                mergeClaims(existing.claims,visit.claims,members)
                                mergeClaims(existing.pathClaims,visit.pathClaims,members)
                            elseif #members<limits.maxMembers and membershipCount<limits.maxMemberships then
                                local member={id=id,claims=visit.claims,pathClaims=visit.pathClaims}
                                if id==target.id then member.claims=entity.claims or {} end
                                members[#members+1]=member
                                membershipCount=membershipCount+1
                                memberships[id][targetKind][target.id]=member
                            else members.partial=true; joinsIncomplete=true; reason("Location groups exceed the membership limit") end
                        end
                        local edges=parents[visit.id] or {}
                        if visit.depth<limits.maxJoinDepth then
                            for j=1,#edges do
                                spend()
                                if #queue>=limits.maxJoinVisits then reason("A location join exceeds the visit limit"); result.unknownMembership=result.unknownMembership+1; joinsIncomplete=true; break end
                                local claims={}
                                for k=1,#visit.claims do claims[k]=visit.claims[k] end
                                local pathClaims={}
                                for k=1,#visit.pathClaims do pathClaims[k]=visit.pathClaims[k] end
                                if edges[j].claim then
                                    if #claims==0 then claims[1]=edges[j].claim end
                                    pathClaims[#pathClaims+1]=edges[j].claim
                                elseif visit.depth==0 then
                                    for k=1,#(entity.claims or {}) do claims[k]=entity.claims[k] end
                                end
                                queue[#queue+1]={id=edges[j].id,depth=visit.depth+1,claims=claims,pathClaims=pathClaims}
                            end
                        elseif #edges>0 then reason("A location join exceeds the depth limit"); result.unknownMembership=result.unknownMembership+1; joinsIncomplete=true end
                    end
                end
            end
        end
        local coverage=catalog.coverage or {}
        if coverage.partial or coverage.complete==false or coverage.locationComplete==false or coverage.relationsComplete==false then joinsIncomplete=true end
        if joinsIncomplete then for _,byId in pairs(groups) do for _,members in pairs(byId) do spend(); members.partial=true end end end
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
            local key=claim.id or claim
            if not seen[key] then seen[key]=true; evidence[#evidence+1]=claim end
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
        for i=1,#candidates do
            for j=1,#candidates[i].evidence do collect(candidates[i].evidence[j]) end
        end
        return evidence
    end
    local function facetValues(entity)
        local deltas={}
        for i=1,#facetFields do
            spend()
            local field=facetFields[i]
            local values=valuesFor(entity,field)
            local delta={field=field,values={},unknown=not values.known or values.unknown or false}
            deltas[#deltas+1]=delta
            local seen={}
            for j=1,#values do
                local value=tostring(values[j].value)
                if not seen[value] then seen[value]=true; delta.values[#delta.values+1]=value end
            end
        end
        return deltas
    end
    local function commitFacets(deltas)
        for i=1,#deltas do
            local delta=deltas[i]
            local facet=result.facets[delta.field]
            if not facet then facet={values={},unknown=0,partial=false}; result.facets[delta.field]=facet end
            if delta.unknown then facet.unknown=facet.unknown+1 end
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
        if #lists==1 and lists[1].count==nil then return lists[1] end
        local heap,ids={},{}
        local function less(a,b) return a.id<b.id or a.id==b.id and a.list<b.list end
        local function push(entry)
            local index=#heap+1
            while index>1 do local parent=math.floor(index/2); if not less(entry,heap[parent]) then break end; heap[index]=heap[parent]; index=parent end
            heap[index]=entry
        end
        for i=1,#lists do spend(); if Catalog.postingCount(lists[i])>0 then push({id=Catalog.postingId(catalog,lists[i],1),list=i,position=1}) end end
        while #heap>0 do
            spend()
            local top,last=heap[1],table.remove(heap)
            if #heap>0 then
                local index=1
                while index*2<=#heap do
                    local child=index*2
                    if child<#heap and less(heap[child+1],heap[child]) then child=child+1 end
                    if not less(heap[child],last) then break end
                    heap[index]=heap[child]; index=child
                end
                heap[index]=last
            end
            if ids[#ids]~=top.id then ids[#ids+1]=top.id end
            local nextId=Catalog.postingId(catalog,lists[top.list],top.position+1)
            if nextId then push({id=nextId,list=top.list,position=top.position+1}) end
        end
        return ids
    end
    local function prefilter()
        local facets=catalog.postings and catalog.postings.facets
        if not facets or not facets.kind or catalog.postings.partial then return end
        local allowed=kindConstraint(ast)
        if outputKind~="entity" then
            local outputKinds={[fold(outputKind)]=true}
            if outputKind=="container" then outputKinds.memory_container=true end
            if allowed then for kind in pairs(allowed) do if not outputKinds[kind] then allowed[kind]=nil end end
            else allowed=outputKinds end
        end
        if not allowed then return end
        local lists={}
        for kind,list in pairs(facets.kind) do
            spend()
            if allowed[fold(tostring(kind))] then lists[#lists+1]=list end
        end
        if #lists==1 and not Tables.any(virtualEntities) then searchIds=lists[1]
        else
            local ids=mergePostings(lists)
            if #lists==1 then local copy={}; for i=1,#ids do spend(); copy[i]=ids[i] end; ids=copy end
            for id,entity in pairs(virtualEntities) do if allowed[fold(entity.kind)] then ids[#ids+1]=id end end
            searchIds=ids
        end
        result.prefilter={index="kind",candidates=#searchIds,catalog=#catalog.ids}
    end
    local function textPrefilter()
        local postings=catalog.postings
        local index=postings and postings.text
        if not index or not index.complete or not index.grams or Tables.any(requiredKinds)
            or limits.maxTextValues<index.maxValues or limits.maxFieldBytes<index.maxBytes
            or #(index.fallbackIds or {})==#catalog.ids then return end
        local best,bestLists,bestCost
        local function candidate(value,fuzzy)
            if value=="" then return end
            local parts=fuzzy and #value<=limits.maxFuzzyLength and limits.fuzzyDistance+1 or 1
            if #value<parts then return end
            local lists,cost={},0
            for part=1,parts do
                local first=math.floor((part-1)*#value/parts)+1
                local last=math.floor(part*#value/parts)
                local width=math.min(3,last-first+1)
                local chosen,smallest
                for at=first,last-width+1 do
                    spend()
                    local list=index.grams[width][value:sub(at,at+width-1)] or {}
                    local count=Catalog.postingCount(list)
                    if not smallest or count<smallest then chosen,smallest=list,count end
                    if smallest==0 then break end
                end
                lists[#lists+1],cost=chosen,cost+smallest
            end
            if parts>1 then
                for width=1,math.min(3,#value) do
                    local choices,seen={},{}
                    for at=1,#value-width+1 do
                        spend()
                        local gram=value:sub(at,at+width-1)
                        if not seen[gram] then
                            seen[gram]=true
                            choices[#choices+1]={gram=gram,list=index.grams[width][gram] or {}}
                        end
                    end
                    local minimumDistinctGramsForEditBudget=width*limits.fuzzyDistance+1
                    if #choices>=minimumDistinctGramsForEditBudget then
                        table.sort(choices,function(a,b)
                            local ac,bc=Catalog.postingCount(a.list),Catalog.postingCount(b.list)
                            return ac==bc and a.gram<b.gram or ac<bc
                        end)
                        local alternative,alternativeCost={},0
                        for i=1,minimumDistinctGramsForEditBudget do alternative[i]=choices[i].list; alternativeCost=alternativeCost+Catalog.postingCount(choices[i].list) end
                        if alternativeCost<cost then lists,cost=alternative,alternativeCost end
                    end
                end
            end
            if not bestCost or cost<bestCost then best,bestLists,bestCost=value,lists,cost end
        end
        local function term(node)
            if node.type=="text" then
                if node.phrase then candidate(fold(node.value),false)
                else for value in fold(node.value):gmatch("%S+") do candidate(value,suppliedLimits.fuzzy) end end
            elseif node.type=="and" then for i=1,#node.children do term(node.children[i]) end end
        end
        term(ast)
        if not best then return end
        bestLists[#bestLists+1]=index.fallbackIds or {}
        local ids=mergePostings(bestLists)
        local allowed=kindConstraint(ast)
        if allowed or outputKind~="entity" then
            local filtered={}
            for i=1,#ids do
                spend()
                local entity=resolve(ids[i])
                if entity and (not allowed or allowed[fold(entity.kind)]) and (outputKind=="entity" or groupingKind(entity)==outputKind) then
                    filtered[#filtered+1]=ids[i]
                end
            end
            ids=filtered
        end
        searchIds=ids
        result.prefilter={index=result.prefilter and "kind+text" or "text",term=best,candidates=#ids,catalog=#catalog.ids,
            touchedPostings=bestCost+#(index.fallbackIds or {}),fallbacks=#(index.fallbackIds or {})}
    end
    local worker=JobBoundary.create(function()
        buildGroups()
        prefilter()
        textPrefilter()
        for i=limits.startIndex,#searchIds do
            currentIndex=i
            spend()
            if result.examined>=limits.maxCandidates then reason("Search reached the candidate limit; continue or refine the query"); result.countExact=false; result.selectionComplete=false; break end
            local entity=resolve(searchIds[i])
            if entity then
                local scoped=scopeMatch(entity)
                if scoped~=FALSE then
                    local trace={}
                    local state=evaluate(ast,entity,nil,trace)
                    if scoped==UNKNOWN and state~=FALSE then state=UNKNOWN end
                    if state==TRUE then
                        local deltas=facetValues(entity)
                        local points,candidates,complete=pointsFor(entity)
                        result.total=result.total+1
                        if #matchedIds<limits.maxMatches then matchedIds[#matchedIds+1]=entity.id
                        else result.selectionTruncated=true; reason("Matching IDs exceed the selection limit; refine before selecting all") end
                        if #result.rows<limits.maxResults then
                            result.rows[#result.rows+1]={id=entity.id,entity=entity,name=entity.name or entity.id,kind=entity.kind,
                                point=complete and #points==1 and points[1] or nil,locations=points,
                                locationCandidates=candidates,locationsComplete=complete,requiresLocationChoice=#candidates>0 or #points>1 or not complete and #points>0,
                                matchedBy=trace,evidence=rowEvidence(entity,trace,candidates)}
                        else reason("Matching rows exceed the display limit; total counts include undisplayed matches") end
                        commitFacets(deltas)
                    elseif state==UNKNOWN then result.unknown=result.unknown+1 end
                end
                result.examined=result.examined+1
            end
            currentIndex=i+1
        end
        local coverage=catalog.coverage or {}
        if coverage.partial or coverage.complete==false then reason("Catalog coverage is partial") end
        if result.unknownMembership>0 then reason("Some location memberships are unknown") end
        for _,facet in pairs(result.facets) do facet.partial=result.partial end
        result.countExact=currentIndex>#searchIds
        result.selectionComplete=result.countExact and not result.selectionTruncated
        if currentIndex<=#searchIds then result.resume={startIndex=currentIndex,catalogSignature=catalog.signature,queryText=text,signature=signature} end
        result.pending=false
        result.outputKind=outputKind
        return result
    end)
    function job.cancel() canceled=true end
    function job.step(maxOps,frameBudget)
        if done then return {done=true,progress=1,result=not failure and result or nil,error=failure} end
        if failure then done=true; return {done=true,progress=1,error=failure} end
        local budget=tonumber(maxOps) or 1024
        if budget~=budget or budget<0 then budget=0 end
        budget=math.floor(math.min(budget,65536))
        if canceled then done=true; reason("Search canceled"); result.canceled=true; result.countExact=false; result.selectionComplete=false end
        while budget>0 and not done do
            if canceled then done=true; reason("Search canceled"); result.canceled=true; result.countExact=false; result.selectionComplete=false; break end
            if operations>=limits.maxOps then
                done=true; reason("Search reached the operation limit; continue or refine the query"); result.countExact=false; result.selectionComplete=false
                result.resume={startIndex=currentIndex,catalogSignature=catalog.signature,queryText=text,signature=signature}; break
            end
            budget,operations=budget-1,operations+1
            local ok,value=JobBoundary.resume(worker)
            if not ok then done,failure=true,"Query evaluation failed: " .. tostring(value)
            elseif coroutine.status(worker)=="dead" then done=true; result=value end
            if frameBudget and frameBudget.clock()>=frameBudget.deadline then break end
        end
        local progress=#searchIds==0 and 1 or math.min(0.999,currentIndex/math.max(1,#searchIds))
        if done then progress=1 end
        if done then
            result.pending=false
            for _,facet in pairs(result.facets) do facet.partial=result.partial end
        end
        result.operations=operations
        return {done=done,progress=progress,result=not failure and result or nil,error=failure}
    end
    return job
end

return Query
