local root=(arg and arg[0] or ''):match('^(.*)/tests/native/native-road-codec-boundaries.lua$') or '.'
if package and package.path then package.path=root..'/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;'..package.path end
local Codec=require 'KnoxAtlas/NativeRoadCodec'
local Json=require 'KnoxAtlas/Json'
local Text=require 'KnoxAtlas/Text'
local Scheduler=require 'KnoxAtlas/Scheduler'
local reference=probeReferenceCodec and probeReferenceCodec() or assert(loadfile(assert(arg[1],'Frozen codec source required')))()
local clock=probeNanos and function()return probeNanos()/1000000 end or function()return os.clock()*1000 end
local cpu=probeCpuNanos and function()return probeCpuNanos()/1000000 end or clock
local function run(job,expected)
 local scheduler=Scheduler.new(clock)
 local result,failure,maximum=nil,nil,0
 scheduler:submit(job,function(value,error)result=value;failure=error end)
 while #scheduler.jobs>0 do local before=cpu();scheduler:tick(1,1000);maximum=math.max(maximum,cpu()-before)end
 if expected then assert(failure and failure:find(expected,1,true),tostring(failure))else assert(not failure,failure)end
 return result,maximum
end
local function clone(value)local out={};for key,item in pairs(value)do out[key]=item end;return out end
local function equal(a,b)
 assert(#a==#b,'Exact encoded segment count')
 for i,value in ipairs(a)do assert(value==b[i],'Exact encoded frame bytes at segment '..i)end
end
local note=string.rep('x',509)..assert(Text.fromCodepoint(0x1f6e3))..'~\n'..assert(Text.fromCodepoint(0xe9))
for _,length in ipairs({0,1,511,512,513,32767,32768})do
 local value={schema=1,wordBytes=3,format=Codec.encoding,note=note,sections={}}
 for _,kind in ipairs(Codec.kinds)do value.sections[kind]={count=0,width=0,starts={},blocks={}}end
 local block=string.rep('A',math.max(0,length-1))..(length>0 and '~' or '')
 value.sections.numbers.blocks={block,string.rep('~',32768),string.rep('Z',32768)}
 local old=run(reference.encodeJob(value))
 local encoded,encodeMaximum=run(Codec.encodeJob(value))
 equal(old,encoded)
 assert(Codec.checksum(encoded)==reference.checksum(old),'Exact native frame checksum')
 local decoded,decodeMaximum=run(Codec.decodeJob(encoded))
 local legacy=run(reference.decodeJob(encoded))
 assert(decoded.value.note==note and decoded.value.sections.numbers.blocks[1]==block,'Unicode metadata and literal tilde survive')
 assert(Json.encode(decoded.value)==Json.encode(legacy.value),'Exact legacy decoder value')
 local bodies={};for i,part in ipairs(encoded)do bodies[i]=part:sub(1,-2)end
 local body=table.concat(bodies)
 for _,size in ipairs({511,512,513,65535})do
  local chunks={};for offset=1,#body,size do chunks[#chunks+1]=body:sub(offset,offset+size-1)..'~'end
  local actual=run(Codec.decodeJob(chunks));local expected=run(reference.decodeJob(chunks))
  assert(Json.encode(actual.value)==Json.encode(expected.value),'Split escape tokens at piece and segment boundaries')
 end
 local corrupt=clone(encoded);corrupt[1]=corrupt[1]:sub(1,510)..'~2'..corrupt[1]:sub(513)
 run(Codec.decodeJob(corrupt),'Invalid native cache escape')
 run(reference.decodeJob(corrupt),'Invalid native cache escape')
 corrupt=clone(encoded);corrupt[1]=corrupt[1]:sub(1,-2)..'X'
 run(Codec.decodeJob(corrupt),'Native cache segment terminator missing')
 corrupt=clone(encoded);corrupt[#corrupt]=corrupt[#corrupt]:sub(1,-7)..'~'
 run(Codec.decodeJob(corrupt),'Native cache trailing data')
 print('EXACT_CODEC_FRAME_BOUNDARY_OK',length,#encoded,encodeMaximum,decodeMaximum,Text.nativeUtf16 and 'native_utf16' or 'portable_utf8')
end
local value={schema=1,wordBytes=3,format=Codec.encoding,sections={}}
for _,kind in ipairs(Codec.kinds)do value.sections[kind]={count=0,width=0,starts={},blocks={}}end
value.sections.strings.blocks={assert(Text.fromCodepoint(0x1f6e3))}
run(Codec.encodeJob(value),'Native cache blocks must be bounded ASCII data')
run(reference.encodeJob(value),'Native cache blocks must be bounded ASCII data')
print('NATIVE_ROAD_CODEC_ESCAPES_UNICODE_AND_FRAME_BYTES_OK')
