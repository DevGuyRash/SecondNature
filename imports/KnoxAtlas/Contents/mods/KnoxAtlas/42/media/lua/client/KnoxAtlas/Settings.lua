local Settings = {schema = {}, groups = {"Map", "Search", "Navigation", "Route", "Route library", "Vehicle", "Memory", "Respawn", "Providers", "Storage", "Performance", "Controls", "Privacy"}}

local descriptions={
    ["map.labels"]="Draw names beside individual Atlas markers. Turn off to keep the map less crowded.",
    ["map.floor"]="Native and player modes follow the published player floor. Selected mode filters Atlas geometry to Atlas selected floor. Unknown road levels remain unknown.",
    ["map.clustering"]="Combine nearby unselected markers into a count. Selected markers remain separate.",
    ["map.contrast"]="Choose standard colors, high contrast, or a colorblind palette. Marker shapes continue to identify evidence classes.",
    ["map.opacity"]="Set the transparency of Atlas markers and route lines. Native map elements keep their own opacity.",
    ["map.panelWidth"]="Set the preferred results width. Atlas caps it to fit the current window.",
    ["map.inspectorWidth"]="Set the preferred evidence and route drawer width. Narrow drawers wrap their actions.",
    ["map.minimapMarkers"]="Draw permitted Atlas markers on an available native minimap. Native minimap permissions still apply.",
    ["map.minimapRoute"]="Draw the selected route and edit preview on an available native minimap.",
    ["search.debounceMs"]="Wait this long after typing before starting a search. Longer delays reduce repeated work.",
    ["search.fuzzy"]="Allow bounded spelling matches for names and aliases. Exact IDs remain searchable and matches explain their evidence.",
    ["search.aliases"]="Include indexed alternate names in text search. Disabling this retains canonical IDs and primary names.",
    ["search.scope"]="Choose the output entity or location group for new searches. A building match does not confirm one container holds every item.",
    ["search.combine"]="Choose ALL, ANY, or a negated condition when adding a filter to the current query.",
    ["search.rememberFilters"]="Restore the last query in this profile after loading. Disabling this starts a fresh query next time.",
    ["search.pageSize"]="Limit rows on each results page. Select this page and select all matching remain separate actions.",
    ["search.markerCap"]="Limit candidate markers sent to the overlay. Lower caps reduce map drawing work without changing selected records.",
    ["search.maxRegexBytes"]="Reject longer regular expressions before execution. Raising the limit permits more complex input and more work.",
    ["search.maxFieldBytes"]="Bound each searchable text field. Oversized fields produce partial coverage rather than a fabricated negative.",
    ["navigation.follow"]="Follow tracks the player during guidance. Browse preserves manual panning until recenter or an enabled delay.",
    ["navigation.maneuverSize"]="Set instruction font size in both map and compact guidance. Panel geometry follows the native font metrics.",
    ["navigation.arrivalRadius"]="Mark arrival when the player reaches this distance from the selected stop. Arrival does not confirm its objective.",
    ["navigation.rerouteDistance"]="Require this off-route distance before treating movement as a deviation. Larger values tolerate nearby roads.",
    ["navigation.rerouteDelay"]="Wait this long after a sustained deviation before requesting another route calculation.",
    ["navigation.drivingFirst"]="Open Navigate when Atlas opens while the player is in a vehicle. Other views remain available.",
    ["navigation.compact"]="Keep maneuver and trip controls visible outside the full map while a trip is active or paused.",
    ["route.highways"]="Off adds no highway penalty. Prefer avoid is a soft penalty. Exclude prohibits highway edges and may prevent a route.",
    ["route.surface"]="Any accepts available surfaces. Prefer paved is soft. Paved only rejects known unpaved edges and unknown surface coverage.",
    ["route.enforceRegions"]="Apply authored region exclusions as hard constraints. Required road choices cannot silently override them.",
    ["route.turnPenalty"]="Add this nonnegative objective cost at a turn. Zero leaves ordinary turns unpenalized.",
    ["route.uTurnPenalty"]="Add this objective cost when a permitted route reverses direction. Allow U-turns remains a separate hard rule.",
    ["route.allowUTurns"]="Permit feasible reverse-direction transitions. Disabling this can leave a destination unreachable.",
    ["route.staticRisk"]="Use available static population priors for exposure scoring. Priors do not describe current unseen zombies.",
    ["route.observedRisk"]="Use legitimate personal sightings with age decay. Unknown areas do not become confirmed safe.",
    ["route.riskLifetime"]="Set how long personal sightings influence exposure costs. Older evidence loses weight.",
    ["route.manualBlocks"]="Respect authored road closures in route calculations. A closure is separate from a soft road preference.",
    ["route.order"]="Keep manual stop order or propose a bounded optimization when requested. Optimization previews before Apply.",
    ["route.recalculationScope"]="Choose the initial scope offered by road and leg editors. The preview still declares the actual affected boundary.",
    ["route.roadMode"]="Choose must use, prefer, or avoid for a new selected road interval. Existing choices retain their saved mode.",
    ["route.roadDirection"]="Choose either direction, source forward, or source reverse for a new road interval. Saved directions remain unchanged.",
    ["route.maxStops"]="Reject additions beyond this plan size. Larger plans require more routing and preview work.",
    ["route.optimizeSweeps"]="Bound the stop-order improvement passes. More passes may improve a heuristic result but do not prove optimality.",
    ["route.distanceWeight"]="Weight native tile distance in the balanced objective. Zero removes its contribution.",
    ["route.timeWeight"]="Weight usable active-travel-time estimates in the balanced objective. Missing model coverage stays unavailable.",
    ["route.fuelWeight"]="Weight usable fuel estimates in the balanced objective. Missing vehicle or model coverage stays unavailable.",
    ["route.riskWeight"]="Weight supported exposure evidence in the balanced objective. This is a relative cost, not a safety probability.",
    ["library.autosave"]="Persist recovery copies of unfinished working plans. Named route templates change only through Save.",
    ["library.autosaveSeconds"]="Delay a recovery save after draft edits so rapid edits can coalesce. Named saves remain explicit.",
    ["library.loadSettings"]="Offer the saved route profile, current preferences, or an explicit choice during load preview. Loading does not start a trip.",
    ["library.startMode"]="Choose which trip action appears first. New trip resets execution; Resume retains compatible progress.",
    ["library.confirmDelete"]="Require a confirmation before deleting a named route template.",
    ["library.confirmReplace"]="Offer Save, Discard, and Cancel before replacing a dirty working route.",
    ["library.exportProgress"]="Initially include eligible execution progress in route export review. Cross-world imports do not inherit progress.",
    ["vehicle.autoDetect"]="Read legitimately available current vehicle state. Missing dimensions, fuel, or towing state remain unknown.",
    ["vehicle.manualProfile"]="Use this explicit vehicle-profile identifier when a compatible manual profile exists. It does not invent a measured model.",
    ["vehicle.trailer"]="Detect towing state, explicitly assume none, or use a supplied manual trailer profile. Feasibility still requires usable dimensions.",
    ["vehicle.fuelReserve"]="Subtract this percentage of usable tank capacity when comparing available fuel with a route estimate.",
    ["vehicle.learnTime"]="Retain compatible active travel intervals for future time estimates. Paused or invalid intervals do not train the model.",
    ["vehicle.learnFuel"]="Retain validated fuel deltas with compatible vehicle and trip context. Refueling and uncertain intervals are excluded.",
    ["memory.dwellSeconds"]="Require this deliberate visible inspection time before accepting a stable container snapshot.",
    ["memory.vehicles"]="Record contents of vehicles deliberately inspected through ordinary gameplay. Proximity alone records nothing.",
    ["memory.corpses"]="Record deliberately inspected corpse contents. Mobile or uncertain identity remains qualified.",
    ["memory.bags"]="Record a bag only when its own contents become legitimately visible. Atlas does not scan nested inventories remotely.",
    ["memory.itemDetail"]="Retain canonical item counts from accepted inspections. Turning off discards item detail while keeping permitted aggregate history.",
    ["memory.excludeOwnStorage"]="Keep own storage observations out of refill inference. Authored annotations and visible history can remain.",
    ["memory.labels"]="Show memory-specific labels beside permitted map markers. Other Atlas labels use their separate setting.",
    ["memory.reminders"]="Display authored revisit reminders. A due reminder does not establish current stock or natural restock.",
    ["memory.settleMs"]="Wait for visible contents and confirmed transfers to stabilize before accepting a post-action baseline.",
    ["respawn.directProperties"]="Use only verified exposed session rules before inference. Hidden or unverified properties remain unknown.",
    ["respawn.inference"]="Learn detectable-change outcomes from compatible ordinary visits. Uncertain natural restock cause remains separate.",
    ["respawn.contamination"]="Strict requires stronger identity and synchronization evidence. Balanced admits qualified observations while retaining contamination warnings.",
    ["respawn.notificationHours"]="Separate revisit reminders by this many game hours to limit repeated notices.",
    ["respawn.maxHypotheses"]="Bound retained mechanics hypotheses. Reaching the bound preserves unknown support rather than asserting a unique rule.",
    ["providers.refreshPolicy"]="Check installed snapshot manifests manually, at load, on the configured interval, or at both load and interval. Steam owns downloads.",
    ["providers.intervalHours"]="Wait this many elapsed hours between enabled installed-pack checks. This does not schedule network requests.",
    ["providers.stalePolicy"]="Label old snapshot evidence or hide it from publication. The last valid source remains subject to applicability checks.",
    ["providers.precedence"]="Prefer local values or allow compatible supplementary enrichment. Conflicting claims keep their separate provenance.",
    ["storage.cacheMiB"]="Bound disposable public snapshot cache. Eviction does not remove private plans, notes, or observations.",
    ["storage.ramMiB"]="Bound metadata working state and publication work. Incomplete coverage stays visible when the budget is reached.",
    ["storage.observationMiB"]="Bound retained private observation detail. Expiry preserves authored notes and conservative not-retained labels.",
    ["storage.aggregateMiB"]="Bound private aggregate and model state. Old disposable model generations can expire before authored records.",
    ["storage.retentionDays"]="Expire observation detail older than this game-time age. Expired detail does not become a confirmed empty observation.",
    ["storage.aggregateDays"]="Expire aggregate and model history after this game-time age while retaining authored routes and annotations.",
    ["performance.preset"]="Choose the normal work allowance or lower background overhead. Explicit per-frame limits remain bounded.",
    ["performance.batchMs"]="Limit background work time per update. Lower values spread publication work across more frames.",
    ["performance.maxOps"]="Limit scheduler operations per update in addition to the time budget. Large jobs remain resumable.",
    ["performance.overlayCap"]="Limit Atlas line segments drawn per map frame. Lower caps reduce rendering work and may show incomplete geometry.",
    ["performance.diagnostics"]="Show background job counts and expose coverage diagnostics. Diagnostic displays do not imply full coverage.",
    ["controls.open"]="Toggle Atlas with a modifier and one unused native key. Movement, combat, native bindings, and other Atlas shortcuts cannot share the chord.",
    ["controls.search"]="Focus universal search with a modifier and an unused key. Global shortcuts pause while any text field owns focus.",
    ["controls.recenter"]="Restore follow mode with a modifier and an unused key. This does not change the route's constraints.",
    ["controls.stop"]="Pause guidance with a modifier and an unused key. Keep the plan and compatible trip progress.",
    ["controls.mark"]="Open a private waypoint form with a modifier and an unused key. Nothing is created until the form is saved.",
    ["controls.controller"]="Preserve native map controller focus or opt into Atlas focus when it opens. Native tools remain reachable.",
    ["privacy.redactExport"]="Initially remove profile and server identity in export review. Destination coordinates still require review.",
    ["privacy.observationLog"]="Retain a private journal of legitimate observations and net changes. Atlas uploads no journal data.",
    ["privacy.learning"]="Persist private travel and revisit models. Disabling retention removes learned state, not authored routes.",
    ["privacy.includePrivateNames"]="Initially include private waypoint names and notes during export review. Review the resulting JSON before sharing."
}

local function add(group, key, label, default, kind, extra)
    local row = {key=key, group=group, label=label, default=default, type=kind,
        scope="global,world,session", advanced=false, units="", description=descriptions[key]}
    for k,v in pairs(extra or {}) do row[k] = v end
    assert(type(row.description)=="string" and row.description~=label..".","Setting needs an effect description "..key)
    Settings.schema[#Settings.schema+1] = row
end

local function enum(group, key, label, default, options, extra)
    extra = extra or {}; extra.options = options
    add(group, key, label, default, "enum", extra)
end

local function number(group, key, label, default, min, max, units, extra)
    extra = extra or {}; extra.min=min; extra.max=max; extra.units=units
    local integers={rows=true,markers=true,segments=true,operations=true,sweeps=true,hypotheses=true,floor=true,bytes=true,stops=true}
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
add("Map","map.reducedMotion","Reduce animation",true,"boolean",{description="Snap Atlas cluster zoom instead of animating it. Junction zoom and panels are already instant. Native wheel zoom and the game's brief north/isometric perspective transition remain controlled by the game."})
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
enum("Navigation","navigation.units","Distance units","tiles",{"tiles","metric","imperial"},{capability="distanceConversion",unsupported="This game build has no verified horizontal distance conversion. Guidance uses native tiles.",description="Display guidance and route distances in tiles, meters/kilometers, or feet/miles. The verified native horizontal map unit is one meter. Coordinates, routing costs, and explicitly labeled tile controls stay in tiles."})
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
add("Controls","controls.open","Open Atlas","Ctrl+F7","string",{maxBytes=32})
add("Controls","controls.search","Focus search","Ctrl+Shift+F7","string",{maxBytes=32})
add("Controls","controls.recenter","Recenter guidance","Ctrl+F8","string",{maxBytes=32})
add("Controls","controls.stop","Pause guidance","Ctrl+F9","string",{maxBytes=32})
add("Controls","controls.mark","Add waypoint","Ctrl+Shift+F8","string",{maxBytes=32})
enum("Controls","controls.controller","Controller behavior","native",{"native","atlas"})
add("Controls","controls.shapeDrag","Enable explicit route-shaping mode",false,"boolean",{description="Ordinary map dragging still pans. Road edits always preview before Apply."})
add("Privacy","privacy.redactExport","Redact profile identity on export",true,"boolean")
add("Privacy","privacy.observationLog","Retain local observation journal",true,"boolean")
add("Privacy","privacy.learning","Retain private learning",true,"boolean")
add("Privacy","privacy.includePrivateNames","Include private names in export",false,"boolean",{advanced=true})
add("Privacy","privacy.profile","Atlas profile name","default","string",{scope="global",maxBytes=128,description="Separate private histories when server world identity or reset is uncertain. This global choice selects the profile before world settings load. Changing it reloads Atlas state."})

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

Settings.shortcuts={"controls.open","controls.search","controls.recenter","controls.stop","controls.mark"}
local shortcutKeys={}; for _,key in ipairs(Settings.shortcuts) do shortcutKeys[key]=true end
local criticalKeys={W=true,A=true,S=true,D=true,UP=true,DOWN=true,LEFT=true,RIGHT=true,SPACE=true,R=true,C=true,X=true,E=true,ESCAPE=true,TAB=true,RETURN=true}
local portableKeys={BACK=true,DELETE=true,INSERT=true,HOME=true,END=true,PRIOR=true,NEXT=true,MINUS=true,EQUALS=true,LBRACKET=true,RBRACKET=true,SEMICOLON=true,APOSTROPHE=true,GRAVE=true,BACKSLASH=true,COMMA=true,PERIOD=true,SLASH=true}
for code=string.byte("A"),string.byte("Z") do portableKeys[string.char(code)]=true end
for i=0,9 do portableKeys[tostring(i)]=true end
for i=1,24 do portableKeys["F"..i]=true end

function Settings.binding(value)
    if type(value)~="string" or value=="" or value:find("%s") then return nil,"Use a modifier plus one keyboard key, or leave blank to disable." end
    local result={ctrl=false,alt=false,shift=false}; local count=0
    for part in (value.."+"):gmatch("(.-)%+") do
        local modifier=({ctrl="ctrl",alt="alt",shift="shift"})[string.lower(part)]
        if modifier then
            if result[modifier] or result.name then return nil,"List each modifier once before the key." end
            result[modifier]=true
        else
            count=count+1; result.name=string.upper(part)
            if part=="" or count>1 then return nil,"Use exactly one keyboard key." end
        end
    end
    if count~=1 or not (result.ctrl or result.alt or result.shift) then return nil,"Use a modifier plus one keyboard key, or leave blank to disable." end
    result.key=Keyboard and Keyboard["KEY_"..result.name] or result.name
    if Keyboard and Keyboard.KEY_F7 then
        local modifiers={LCONTROL=true,RCONTROL=true,LMENU=true,RMENU=true,LSHIFT=true,RSHIFT=true,LMETA=true,RMETA=true,LWIN=true,RWIN=true}
        if type(result.key)~="number" or result.key<=0 or modifiers[result.name] then return nil,"Choose an existing non-modifier keyboard key." end
    elseif not portableKeys[result.name] then return nil,"Choose an existing keyboard key." end
    result.chord=(result.ctrl and "Ctrl+" or "")..(result.alt and "Alt+" or "")..(result.shift and "Shift+" or "")..result.name
    return result
end

local function nativeConflict(binding)
    if criticalKeys[binding.name] then return "Movement and combat keys remain reserved." end
    local core=getCore and getCore() or nil
    for _,native in ipairs(MainOptions and MainOptions.keys or keyBinding or {}) do
        local key,alt=native.key,native.altCode or native.alt
        if core and core.getKey and native.value and native.value:sub(1,1)~="[" then
            local ok,current=pcall(core.getKey,core,native.value)
            if ok then key=current end
            if core.getAltKey then local got,currentAlt=pcall(core.getAltKey,core,native.value); if got then alt=currentAlt end end
        end
        if binding.key==key or binding.key==alt then
            return "Conflicts with native action "..tostring(native.value)
        end
    end
end

function Settings.allowedScopes(key)
    local scopes={}
    for scope in (Settings.byKey[key] and Settings.byKey[key].scope or ""):gmatch("[^,]+") do scopes[#scopes+1]=scope end
    return scopes
end

function Settings.validate(key,value,effective)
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
    if shortcutKeys[key] and value~="" then
        local binding,err=Settings.binding(value)
        if not binding then return false,err end
        local conflict=nativeConflict(binding)
        if conflict then return false,conflict end
        for _,other in ipairs(Settings.shortcuts) do
            if other~=key then
                local existing=Settings.binding((effective or {})[other] or Settings.byKey[other].default)
                if existing and existing.chord==binding.chord then return false,"Conflicts with Atlas action "..Settings.byKey[other].label end
            end
        end
    end
    return true
end

function Settings.resolve(global,world,session)
    local values,origins,errors=Settings.defaults(),{},{}
    local bindings={}
    for _,row in ipairs(Settings.schema) do
        origins[row.key]="default"
        if shortcutKeys[row.key] then bindings[row.key]={{value=row.default,scope="default"}} end
    end
    for _,layer in ipairs({{name="global",values=global},{name="world",values=world},{name="session",values=session}}) do
        local keys={}; for key in pairs(layer.values or {}) do keys[#keys+1]=key end
        table.sort(keys,function(a,b) return tostring(a)<tostring(b) end)
        for _,key in ipairs(keys) do
            local value=layer.values[key]; local allowed=false
            for _,scope in ipairs(Settings.allowedScopes(key)) do if scope==layer.name then allowed=true end end
            if not allowed then errors[#errors+1]={key=key,scope=layer.name,error="This setting does not support the "..layer.name.." scope"}
            elseif shortcutKeys[key] then
                bindings[key][#bindings[key]+1]={value=value,scope=layer.name}; values[key]=value; origins[key]=layer.name
            else
                local valid,err=Settings.validate(key,value,values)
                if valid then values[key]=value; origins[key]=layer.name
                else errors[#errors+1]={key=key,scope=layer.name,error=err} end
            end
        end
    end
    for _=1,21 do
        local rejected={}
        for _,key in ipairs(Settings.shortcuts) do
            local valid,err=Settings.validate(key,values[key],values)
            if not valid then rejected[#rejected+1]={key=key,error=err} end
        end
        if #rejected==0 then break end
        for _,failure in ipairs(rejected) do
            local key=failure.key; local candidates=bindings[key]
            errors[#errors+1]={key=key,scope=origins[key],error=failure.error}
            table.remove(candidates)
            local fallback=candidates[#candidates]
            values[key]=fallback and fallback.value or ""; origins[key]=fallback and fallback.scope or "disabled"
        end
    end
    return values,origins,errors
end

return Settings
