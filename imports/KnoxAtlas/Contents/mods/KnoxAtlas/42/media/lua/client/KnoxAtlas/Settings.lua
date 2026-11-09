local Settings = {schema = {}, groups = {"Map", "Search", "Navigation", "Route", "Route library", "Vehicle", "Memory", "Respawn", "Providers", "Storage", "Performance", "Controls", "Privacy"}}

local function add(group, key, label, default, kind, extra)
    local row = {key=key, group=group, label=label, default=default, type=kind,
        scope="global,world,session", advanced=false, units="", description=label .. "."}
    for k,v in pairs(extra or {}) do row[k] = v end
    Settings.schema[#Settings.schema+1] = row
end

local function enum(group, key, label, default, options, extra)
    extra = extra or {}; extra.options = options
    add(group, key, label, default, "enum", extra)
end

local function number(group, key, label, default, min, max, units, extra)
    extra = extra or {}; extra.min=min; extra.max=max; extra.units=units
    local integers={rows=true,markers=true,segments=true,operations=true,sweeps=true,hypotheses=true,floor=true,bytes=true}
    extra.integer=integers[units] or false
    add(group,key,label,default,"number",extra)
end

enum("Map","map.reveal","Map knowledge","explored",{"explored","full"},{description="Full atlas displays available static geometry. It does not reveal actors or containers and remains subject to server map permissions."})
enum("Map","map.orientation","Orientation","native",{"native","north","heading","isometric"},{description="Heading rotates the compact navigation display. It does not rotate the game camera."})
add("Map","map.labels","Show Atlas labels",true,"boolean")
enum("Map","map.floor","Floor behavior","native",{"native","player","selected"})
number("Map","map.selectedFloor","Atlas selected floor",0,-32,31,"floor",{description="Filters Atlas markers and route sections when Floor behavior is selected. Native map floor controls remain unchanged."})
add("Map","map.clustering","Cluster nearby markers",true,"boolean")
enum("Map","map.contrast","Contrast","standard",{"standard","high","colorblind"})
number("Map","map.opacity","Overlay opacity",0.9,0.2,1,"fraction")
number("Map","map.panelWidth","Results panel width",300,220,480,"pixels")
number("Map","map.inspectorWidth","Inspector width",330,250,520,"pixels",{advanced=true})
add("Map","map.minimapMarkers","Show markers on native minimap",true,"boolean")
add("Map","map.minimapRoute","Show route on native minimap",true,"boolean")
add("Map","map.reducedMotion","Reduce animation",true,"boolean",{description="Atlas uses instant junction zoom and does not animate panel transitions."})
number("Search","search.debounceMs","Search delay",50,0,1500,"milliseconds")
add("Search","search.fuzzy","Use fuzzy names",true,"boolean")
add("Search","search.aliases","Search aliases",true,"boolean")
enum("Search","search.scope","Default match scope","entity",{"entity","container","room","building","area","route"})
enum("Search","search.combine","Combine filter groups","all",{"all","any","not"})
add("Search","search.regex","Allow regular expressions",true,"boolean",{advanced=true,description="Bounded expressions support the documented subset. Invalid syntax preserves the last valid result set."})
add("Search","search.rememberFilters","Remember last query",true,"boolean")
number("Search","search.pageSize","Result page size",100,10,500,"rows")
number("Search","search.markerCap","Marker limit",500,25,2000,"markers")
number("Search","search.maxRegexBytes","Expression limit",256,16,2048,"bytes",{advanced=true})
number("Search","search.maxFieldBytes","Search field limit",2048,128,16384,"bytes",{advanced=true})
enum("Navigation","navigation.follow","Follow mode","follow",{"follow","browse"})
number("Navigation","navigation.recenterSeconds","Automatic recenter delay",0,0,120,"seconds",{description="Zero keeps Browse until you explicitly recenter."})
add("Navigation","navigation.autoZoom","Automatic junction zoom",true,"boolean",{description="While following, zoom in within 80 tiles of a turn and return to the chosen zoom beyond 140 tiles. Manual zoom pauses automatic changes for 10 seconds."})
enum("Navigation","navigation.maneuverSize","Maneuver text size","large",{"normal","large","extra_large"})
enum("Navigation","navigation.units","Distance units","tiles",{"tiles","metric","imperial"},{capability="distanceConversion",unsupported="Physical distance conversion is unavailable. Guidance uses native tiles.",description="Tiles are native map units. Other units require verified conversion coverage."})
add("Navigation","navigation.sound","Guidance sound",false,"boolean",{capability="guidanceSound",unsupported="No verified native guidance sound is available.",description="Play a native UI cue once when a turn or arrival is within 80 tiles. This is not spoken guidance and follows the game's UI sound volume."})
number("Navigation","navigation.arrivalRadius","Arrival radius",12,2,100,"tiles")
number("Navigation","navigation.rerouteDistance","Off-route tolerance",30,5,200,"tiles")
number("Navigation","navigation.rerouteDelay","Reroute delay",2,0.5,15,"seconds",{advanced=true})
add("Navigation","navigation.drivingFirst","Open guidance while driving",false,"boolean")
add("Navigation","navigation.compact","Show compact navigation display",true,"boolean")
enum("Route","route.objective","Route objective","shortest",{"shortest","fastest","fuel","exposure","balanced"},{description="Time and fuel objectives require usable model coverage. Missing estimates remain unavailable."})
enum("Route","route.highways","Highway rule","off",{"off","prefer_avoid","exclude"})
enum("Route","route.surface","Surface rule","any",{"any","prefer_paved","paved_only"})
add("Route","route.enforceRegions","Enforce excluded regions",true,"boolean")
number("Route","route.turnPenalty","Turn penalty",0,0,300,"cost units",{advanced=true})
number("Route","route.uTurnPenalty","U-turn penalty",30,0,1000,"cost units",{advanced=true})
add("Route","route.allowUTurns","Allow U-turns",true,"boolean")
add("Route","route.staticRisk","Use static population priors",false,"boolean")
add("Route","route.observedRisk","Use aged personal sightings",false,"boolean")
number("Route","route.riskLifetime","Sighting lifetime",24,1,720,"game hours",{advanced=true})
number("Route","route.unknownRiskPrior","Unknown-area exposure assumption",0,0,10,"relative score per tile",{advanced=true,description="Zero leaves unseen exposure unknown. A positive value explicitly assumes this route-score rate for unknown areas. It is not a safety estimate or a probability."})
add("Route","route.manualBlocks","Respect manual closures",true,"boolean")
add("Route","route.inferConnectivity","Infer geometric road connections",false,"boolean",{advanced=true,description="Opt in to inferred road joins where native street data omits crossing levels. A geometric crossing may be an overpass or otherwise disconnected. Resulting routes are labeled inferred, not confirmed drivable."})
enum("Route","route.order","Stop order","manual",{"manual","preview_optimization"})
enum("Route","route.recalculationScope","Default recalculation scope","selectedLeg",{"approach","selectedLeg","fromStop","remaining"})
enum("Route","route.roadMode","Selected road action","must",{"must","prefer","avoid"})
enum("Route","route.roadDirection","Selected road direction","either",{"either","forward","reverse"})
number("Route","route.roadSectionLength","Default road section length",80,5,1000,"tiles",{advanced=true,description="Bounds a new road choice around the selected source segment. Existing saved intervals remain unchanged. Inspect its entry and exit before applying."})
number("Route","route.maxStops","Plan stop limit",100,2,300,"stops",{advanced=true})
number("Route","route.optimizeSweeps","Optimization work limit",4,1,20,"sweeps",{advanced=true})
number("Route","route.distanceWeight","Balanced distance weight",1,0,10,"weight",{advanced=true})
number("Route","route.timeWeight","Balanced time weight",1,0,10,"weight",{advanced=true})
number("Route","route.fuelWeight","Balanced fuel weight",1,0,10,"weight",{advanced=true})
number("Route","route.riskWeight","Balanced exposure weight",1,0,10,"weight",{advanced=true})
add("Route library","library.autosave","Recover unfinished drafts",true,"boolean")
number("Route library","library.autosaveSeconds","Draft save delay",10,2,120,"seconds",{advanced=true})
enum("Route library","library.loadSettings","Load route preferences","saved",{"saved","current","ask"})
enum("Route library","library.startMode","Default trip action","new",{"new","resume"})
add("Route library","library.confirmDelete","Confirm route deletion",true,"boolean")
add("Route library","library.confirmReplace","Confirm unsaved replacement",true,"boolean")
add("Route library","library.exportProgress","Include trip progress on export",false,"boolean",{advanced=true})
add("Vehicle","vehicle.autoDetect","Detect current vehicle",true,"boolean")
add("Vehicle","vehicle.manualProfile","Manual vehicle profile","","string",{maxBytes=128})
enum("Vehicle","vehicle.trailer","Trailer assumption","detect",{"detect","none","manual"})
number("Vehicle","vehicle.cruiseSpeed","Manual cruise speed",0,0,200,"km/h",{description="Zero leaves cruise speed unknown. A script maximum is not a measured cruising speed."})
number("Vehicle","vehicle.fuelReserve","Fuel reserve",10,0,100,"percent")
add("Vehicle","vehicle.learnTime","Learn active travel time",true,"boolean")
add("Vehicle","vehicle.learnFuel","Learn validated fuel intervals",true,"boolean")
number("Memory","memory.dwellSeconds","Inspection dwell",1,0,30,"seconds")
add("Memory","memory.natural","Remember world fixtures",true,"boolean",{description="Remember inspected world fixtures. Player-built storage is learned only when the own-storage rules allow it."})
add("Memory","memory.vehicles","Remember inspected vehicles",true,"boolean")
add("Memory","memory.corpses","Remember inspected corpses",false,"boolean")
add("Memory","memory.bags","Remember inspected bags",false,"boolean")
add("Memory","memory.itemDetail","Remember item counts",true,"boolean")
add("Memory","memory.excludeOwnStorage","Exclude own storage from learning",true,"boolean")
add("Memory","memory.labels","Show memory labels",true,"boolean")
add("Memory","memory.reminders","Show revisit reminders",false,"boolean")
number("Memory","memory.settleMs","Transfer settling delay",750,100,5000,"milliseconds",{advanced=true})
add("Respawn","respawn.directProperties","Use verified session rules",true,"boolean")
add("Respawn","respawn.inference","Estimate revisit usefulness",true,"boolean")
enum("Respawn","respawn.display","Estimate display","qualitative",{"qualitative","validated_percent"},{description="Percentages remain unavailable until prospective calibration and independent coverage pass."})
enum("Respawn","respawn.contamination","Contamination sensitivity","strict",{"strict","balanced"})
number("Respawn","respawn.notificationHours","Reminder spacing",12,1,168,"game hours")
number("Respawn","respawn.maxHypotheses","Mechanics hypothesis limit",128,16,128,"hypotheses",{advanced=true})
add("Providers","providers.enabled","Enable installed snapshot packs",false,"boolean",{description="Reads validated data from enabled Workshop packs. Steam delivers updates. Atlas performs no web requests."})
enum("Providers","providers.refreshPolicy","Installed pack check policy","on_load",{"manual","on_load","interval","combined"})
number("Providers","providers.intervalHours","Installed pack check interval",24,1,168,"hours")
enum("Providers","providers.stalePolicy","Old snapshot behavior","label",{"label","hide"})
enum("Providers","providers.precedence","Supplementary source policy","local_first",{"local_first","supplementary"})
number("Providers","providers.maxPackMiB","Snapshot segment size limit",8,1,8,"MiB",{advanced=true,description="Each installed JSON segment is bounded to eight MiB by the current storage format. Larger providers can supply several segments."})
number("Storage","storage.cacheMiB","Public cache budget",256,16,2048,"MiB")
number("Storage","storage.ramMiB","Metadata working budget",96,32,128,"MiB",{advanced=true})
number("Storage","storage.observationMiB","Observation detail budget",32,4,256,"MiB")
number("Storage","storage.aggregateMiB","Aggregate budget",16,2,64,"MiB",{advanced=true})
number("Storage","storage.retentionDays","Observation retention",90,7,3650,"game days")
number("Storage","storage.aggregateDays","Aggregate retention",365,30,3650,"game days",{advanced=true})
enum("Performance","performance.preset","Work preset","balanced",{"balanced","low_overhead"})
number("Performance","performance.batchMs","Background frame budget",1,0.1,2,"milliseconds",{advanced=true})
number("Performance","performance.maxOps","Background operation budget",1000,50,10000,"operations",{advanced=true})
number("Performance","performance.overlayCap","Overlay geometry limit",2000,100,10000,"segments",{advanced=true})
add("Performance","performance.diagnostics","Show diagnostics",false,"boolean")
add("Controls","controls.open","Open Atlas","Ctrl+F7","string",{maxBytes=32,description="Use a modifier plus one key. F7 has no native default binding in the verified source. The Atlas button remains available on the native map."})
add("Controls","controls.search","Focus search","Ctrl+F","string",{maxBytes=32})
add("Controls","controls.recenter","Recenter guidance","Ctrl+R","string",{maxBytes=32})
add("Controls","controls.stop","Pause guidance","Ctrl+P","string",{maxBytes=32})
add("Controls","controls.mark","Add waypoint","Ctrl+W","string",{maxBytes=32})
enum("Controls","controls.controller","Controller behavior","native",{"native","atlas"})
add("Controls","controls.shapeDrag","Enable explicit route-shaping mode",false,"boolean",{description="Ordinary map dragging still pans. Road edits always preview before Apply."})
add("Privacy","privacy.redactExport","Redact profile identity on export",true,"boolean")
add("Privacy","privacy.observationLog","Retain local observation journal",true,"boolean")
add("Privacy","privacy.learning","Retain private learning",true,"boolean")
add("Privacy","privacy.includePrivateNames","Include private names in export",false,"boolean",{advanced=true})
add("Privacy","privacy.profile","Atlas profile name","default","string",{maxBytes=128,description="Separate private histories when server world identity or reset is uncertain. Changing profile reloads Atlas state."})

Settings.byKey = {}
for _,row in ipairs(Settings.schema) do
    assert(not Settings.byKey[row.key], "Duplicate setting " .. row.key)
    Settings.byKey[row.key] = row
end

function Settings.defaults()
    local result = {}
    for _,row in ipairs(Settings.schema) do result[row.key] = row.default end
    return result
end

function Settings.validate(key,value)
    local row = Settings.byKey[key]
    if not row then return false,"Unknown setting" end
    if row.type == "boolean" then
        if type(value) ~= "boolean" then return false,"Choose on or off" end
    elseif row.type == "number" then
        if type(value) ~= "number" or value ~= value or value < row.min or value > row.max then
            return false,"Enter a number between " .. row.min .. " and " .. row.max
        end
        if row.integer and value%1~=0 then return false,"Enter a whole number" end
    elseif row.type == "enum" then
        local found = false
        for _,option in ipairs(row.options) do if option == value then found=true end end
        if not found then return false,"Choose a listed option" end
    elseif type(value) ~= "string" or #value > (row.maxBytes or 256) or value:find("[%z\1-\8\11\12\14-\31]") then
        return false,"Enter plain text within " .. (row.maxBytes or 256) .. " bytes"
    end
    return true
end

function Settings.resolve(global,world,session)
    local values,origins,errors = Settings.defaults(),{},{}
    for _,row in ipairs(Settings.schema) do origins[row.key]="default" end
    for _,layer in ipairs({{name="global",values=global},{name="world",values=world},{name="session",values=session}}) do
        for key,value in pairs(layer.values or {}) do
            local valid,err = Settings.validate(key,value)
            if valid then values[key]=value; origins[key]=layer.name
            else errors[#errors+1]={key=key,scope=layer.name,error=err} end
        end
    end
    return values,origins,errors
end

return Settings
