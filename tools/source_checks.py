"""Source checks of tools/verify.py that cover the whole mod (client and shared Lua, and the one translation file). Each
`*_problems` function returns a list of sentences (empty when the tree is clean) so a unit test can plant a violation in a
scratch tree; `run` turns one into the check record verify.py reports. By hand, from the repository root:

    python3 tools/source_checks.py [syntax|created|reads|requires|text|game ...] [--game DIR]

  syntax    every Lua file compiles with luac5.1, is ASCII, and uses no next(, coroutine, goto; and the Map folder draws no
            random number itself (ZombRand and math.random belong to Map/Random.lua; the core's own use is the core's)
  created   the only globals the Lua creates are the mod's own
  reads     the only globals it reads are Lua's, the game's, the mod's own, and the named optional ones of other mods
  requires  every require of SecondNature/... resolves to a file; a feature requires only the core, the core no feature
  text      every text key the code uses is defined in Translate/EN/UI.json and every key defined is used
  game      with --game: every game name on the read list exists in the game (its Lua, or javap of its Java)
"""
import json
from pathlib import Path
import re
import subprocess
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
import lua_source as src
from lua_source import ROOT

FEATURES = ("Autopilot", "Logistics", "Defense", "Map")


def run(evidence: Path, name: str, problems: list[str]) -> dict:
    """The record verify.py keeps of one source check: the problems are its log."""
    started = time.monotonic()
    log = evidence / f"{name}.log"
    log.write_text("\n".join(problems or ["no problem found"]) + "\n", encoding="utf-8")
    print(f"{name}: {'PASS' if not problems else 'FAIL'}", flush=True)
    return {"name": name, "passed": not problems, "exitCode": 1 if problems else 0,
            "elapsedSeconds": round(time.monotonic() - started, 3), "log": str(log)}


# ---------------------------------------------------------------------------------------------------------------------
# Syntax

# The Map folder has its own random numbers (Map/Random.lua: ZombRand and math.random draw from streams the game and other
# modules share, so a draw here would change what they get next). The core's Owner and others use ZombRand on their own
# account, so the rule is scoped to the Map folder.
RANDOM = re.compile(r"\bZombRand\w*\s*\(|\bmath\.random(seed)?\b")
RANDOM_OWNER = "SecondNature/Map/Random"


# Files that were already not ASCII when this check was written, each with where it stands: the Autopilot slice owns them
# (a bullet character inside a pattern in WellnessInfo.lua, curly quotes in a comment in Controller.lua). Nothing new joins this list.
NON_ASCII_KNOWN = {"SecondNature/Autopilot/Controller", "SecondNature/Autopilot/WellnessInfo"}


# The one use of coroutines: Defense's planner is put down between its stages and taken up a frame later, the only way to
# hold the 200-zombie plans of issue 264 under a frame budget (a plan is deep recursive code; a step function would be a
# rewrite). Its resume guards against the game's behaviour (an error leaves `resume` itself): Tactics.planStep, Tactics.sliced.
COROUTINE_FILES = {"SecondNature/Defense/Budget", "SecondNature/Defense/Fight", "SecondNature/Defense/Tactics"}


def syntax_problems(files=None, root: Path = ROOT) -> list[str]:
    out = []
    for path in files if files is not None else src.lua_files():
        name = src.rel(path, root)
        text = path.read_text(encoding="utf-8", errors="replace")
        result = subprocess.run(["luac5.1", "-p", str(path)], capture_output=True, text=True)
        if result.returncode:
            out.append(f"{name}: {result.stderr.strip()}")
        if not path.read_bytes().isascii() and src.module_name(path) not in NON_ASCII_KNOWN:
            out.append(f"{name}: Kahlua corrupts non-ASCII source text")
        in_map = "/SecondNature/Map/" in path.as_posix() and src.module_name(path) != RANDOM_OWNER
        for number, line in enumerate(src.strip(text).splitlines(), 1):
            if re.search(r"(?<![\w.:])next\s*\(", line):
                out.append(f"{name}:{number}: Kahlua has no next()")
            if re.search(r"\bcoroutine\b", line) and src.module_name(path) not in COROUTINE_FILES:
                out.append(f"{name}:{number}: a Java error inside a coroutine corrupts pcall")
            if re.search(r"\bgoto\b", line):
                out.append(f"{name}:{number}: goto is not Lua 5.1")
            if in_map and RANDOM.search(line):
                out.append(f"{name}:{number}: draws from a random stream the game and other mods share; use SecondNature/Map/Random")
    return out


# ---------------------------------------------------------------------------------------------------------------------
# Globals created

# Globals the Lua may create: the mod's table (any file), the shared server-checked actions (SN... classes in shared/: the
# game builds a networked timed action on the server by its global class name), and what is listed with its reason.
CREATED = {}


def created_problems(files=None, root: Path = ROOT, shared_dir: Path = src.SHARED) -> list[str]:
    out = []
    for path in files if files is not None else src.lua_files():
        module = src.module_name(path)
        shared = shared_dir in path.parents
        for name in sorted(src.globals_set(path)):
            if name == "SecondNature" or (shared and re.fullmatch(r"SN[A-Z]\w*", name)) or (module, name) in CREATED:
                continue
            out.append(f"{src.rel(path, root)}: creates global {name}")
    return out


# ---------------------------------------------------------------------------------------------------------------------
# Globals read. Every global the Lua reads is one of these. A name read as a global that is in none is almost always a local
# used before the line that defines it (a later `local function` is not seen by code above it): it reads nil and fails only
# when that line runs. Each group has its reason; sorted, one name once.
LUA_GLOBALS = {
    "_G assert error getfenv getmetatable ipairs math os pairs pcall print rawget rawset require select setfenv setmetatable "
    "string table tonumber tostring type unpack": "Lua 5.1's own (and Kahlua's) globals; next, loadstring, io, debug and coroutine are not Kahlua's",
    "coroutine": "Kahlua has it, and a Java error inside a coroutine corrupts pcall: only Defense's sliced planner reads it (COROUTINE_FILES)",
    "rawequal": "a Lua 5.1 built-in Kahlua has too (Logistics' object menu compares scopes without a metamethod)",
}
# The game's Java globals (functions of LuaManager$GlobalObject), found with javap; `--game` checks each is still there.
GAME_FUNCTIONS = {
    "ZombRand checkSavePlayerExists fileExists getAccessLevel getActivatedMods getButtonCount getCell getClassField "
    "getClassFieldVal getClimateManager getCore getDebug getDebugOptions getEvolvedRecipes getFileReader getFileWriter "
    "getGameFilesInput getGameSpeed getGameTime getItem getItemDisplayName getItemNameFromFullType getJoypadAimingAxisX "
    "getJoypadAimingAxisY getJoypadMovementAxisX getJoypadMovementAxisY getKeyName getLoadedLua getLoadedLuaCount "
    "getLoosingXpTick getLotDirectories getModFileReader getModInfoByID getMouseX getMouseXScaled getMouseY getMouseYScaled "
    "getNumActivePlayers getNumClassFields getOnlinePlayers getPlayer getPlayerScreenHeight getPlayerScreenLeft "
    "getPlayerScreenTop getPlayerScreenWidth getRecipeDisplayName getRenderer getSandboxOptions getScriptManager "
    "getServerFPS getServerIP getServerList getServerOptions getServerPort getSoundManager getSpecificPlayer getText "
    "getTextManager getTextOrNull getTexture getTimestamp getTimestampMs getWorld getWorldMarkers getWorldSoundManager "
    "instanceItem isAdmin isClient isCtrlKeyDown isGamePaused isItemTransactionRejected isJoypadDown isJoypadLBPressed "
    "isJoypadLTPressed isJoypadLeft isJoypadLeftStickButtonPressed isJoypadRBPressed isJoypadRTPressed isJoypadRight "
    "isJoypadRightStickButtonPressed isJoypadUp isKeyDown isMouseButtonDown isQuitCooldown isServer isShiftKeyDown "
    "moduleDotType pauseSoundAndMusic sendClientCommand setGameSpeed setShowPausedMessage transformIntoKahluaTable "
    "wasMouseActiveMoreRecentlyThanJoypad": "functions of the game's Java side (LuaManager$GlobalObject)",
    "addAreaHighlightForPlayer getAllItems getVehicleById isItemTransactionConsistent isKeyPressed screenToIsoX screenToIsoY triggerEvent":
        "Java globals of LuaManager$GlobalObject (found with javap), read by Logistics",
}
# Java classes the game exposes to Lua (zombie.Lua.LuaManager$Exposer), by the name Lua sees.
GAME_CLASSES = {
    "AmmoType ArrayList BehaviorResult BloodBodyPartType BodyDamage BodyPartType CharacterProfessionDefinition CharacterStat "
    "CharacterTrait CharacterTraitDefinition Clipboard Color ComponentType DesignationZoneAnimal FitnessState FixingManager "
    "Fluid FluidCategory FluidContainer FluidType GameKeyboard HaloTextHelper HandcraftLogic "
    "IsoDirections IsoDoor IsoFlagType IsoObjectPicker IsoObjectType IsoZombie ItemBodyLocation ItemContainer ItemPickerJava "
    "ItemTag ItemType JoypadButton Keyboard Metabolics ModData MoodleType PerkFactory Perks RecipeCodeOnTest RecipeManager "
    "Registries ResourceLocation ResourceType SafeHouse ScriptManager Temperature Translator UIFont UIManager "
    "Vector2 Vector3f VehiclePart WeaponCategory WeaponReloadType WorldGenParams":
        "Java classes and enums the game exposes to Lua",
    "CraftRecipeManager FluidUtil InputFlag IsoPlayer ISWorldObjectContextMenuLogic Key KeybindId LuaEventManager":
        "Java classes the game exposes to Lua, read by Logistics",
}
# Globals the game's own Lua defines (media/lua client and shared): its UI classes, timed actions, systems and helpers.
GAME_LUA = {
    "AdjacentFreeTileFinder CCampfireSystem CFarmingSystem CTrapSystem ClothingRecipesDefinitions ConnectToServer Fishing "
    "FitnessExercises ISActivateGenerator ISAddBaitAction ISAddBaitToFishNetAction ISAddFuelAction ISAddItemInRecipe "
    "ISApplyBandage ISBBQAddFuel ISBBQExtinguish ISBBQLightFromKindle ISBBQLightFromLiterature ISBBQLightFromPetrol "
    "ISBBQToggle ISBaseTimedAction ISButton ISCampingMenu ISCharacterInfo ISChat ISCheckFishingNetAction ISCheckTrapAction "
    "ISCleanBurn ISCloseVehicleDoor ISCollapsableWindow ISComfreyCataplasm ISContextMenu ISCraftingUI ISCurePlantAction "
    "ISDeviceMediaAction ISDisinfect ISDrinkFluidAction ISDropVehicleItemAction ISDropWorldItemAction ISEatFoodAction ISEjectMagazine ISEntityUI "
    "ISEquipWeaponAction ISFarmingMenu ISFeedAnimalFromHand ISFitnessAction ISFitnessUI ISFixGenerator ISFluidContainer "
    "ISFluidTransferAction ISGarlicCataplasm ISGiveWaterToAnimal ISGrabItemAction ISHarvestPlantAction ISHealthPanel "
    "ISHutchGrabEgg ISInsertMagazine ISInventoryPage ISInventoryPane ISInventoryPaneContextMenu ISInventoryTransferAction "
    "ISInventoryTransferUtil ISLabel ISLightFromKindle ISLightFromLiterature ISLightFromPetrol ISLoadBulletsInMagazine "
    "ISMicrowaveUI ISMilkAnimal ISMiniMapInner ISMouseDrag ISMoveableSpriteProps ISNewHealthPanel ISOpenCloseDoor "
    "ISOpenVehicleDoor ISOvenUI ISPanel ISPanelJoypad ISPathFindAction ISPetAnimal ISPickAxeGroundCoverItem "
    "ISPlaceFishingNetAction ISPlantainCataplasm ISPutOutCampfireAction ISQueueActionsAction ISRackFirearm ISRadioAction "
    "ISReadABook ISReloadWeaponAction ISRemoveBullet ISRemoveGlass ISRemovePatch ISRepairClothing ISRichTextPanel "
    "ISSearchManager ISSeedActionNew ISServerDisconnectUI ISShearAnimal ISSkillProgressBar ISSplint ISStitch "
    "ISTakeWaterAction ISTextEntryBox ISTimedActionQueue ISToggleStoveAction ISToolTip ISToolTipInv ISTradingUI "
    "ISTransferAction ISUIElement ISUnequipAction ISUnloadBulletsFromFirearm ISUnloadBulletsFromMagazine "
    "ISUnlockVehicleDoor ISVehiclePartMenu ISWaitWhileGettingUp ISWalkToTimedAction ISWashClothing ISWashYourself "
    "ISWaterPlantAction ISWearClothing ISWorldMap ISWorldObjectContextMenu Joypad JoypadState MainOptions MainScreen "
    "OnScreenKeyboard PZAPI ProceduralDistributions SandboxVars ServerWorkshopItemScreen SkillBook SuburbsDistributions "
    "TrapAnimals VehicleDistributions VehicleUtils ZomboidGlobals calcNextTimeFactor farming_vegetableconf "
    "forceDropHeavyItems getCampingFuelMax getJoypadData getPlayerContextMenu getPlayerHotbar getPlayerInfoPanel "
    "getPlayerInventory getPlayerLoot getPlayerMiniMap getPlayerVehicleDashboard isForceDropHeavyItem keyBinding luautils "
    "setJoypadFocus updateJoypadFocus xpSystemText": "globals the game's own Lua defines (media/lua client and shared)",
    "CancelAction ISAddFluidFromItemAction ISAddTakeDispenserBottle ISBuildPanel ISClothingExtraAction ISContextManager ISDisassembleMenu ISEnterVehicle "
    "ISExitVehicle ISFluidContainerMenu ISForageAction ISForageIcon ISHandCraftPanel ISHandcraftAction ISHotbar ISInventoryWindowContainerControls "
    "ISInventoryWindowContainerControls_HandlerList ISInventoryWindowControlHandler ISInventoryWindowControlHandler_TransferSameType "
    "ISLockDoors ISLockVehicleDoor ISLootWindowContainerControls ISLootWindowContainerControls_FloorHandlerList "
    "ISLootWindowContainerControls_HandlerList ISObjectClickHandler ISRecipeTooltip ISSwitchVehicleSeat ISVehicleMenu ISWidgetInput forageData forageSystem getJoypadFocus":
        "defined by the game's own Lua (media/lua), read by Logistics",
}
# Game names Defense reads (its close combat, windows, climbs and ring), by what they are; `--game` checks the functions and
# classes are still there.
DEFENSE_FUNCTIONS = {
    "getCombatConfig getItemTransactionDuration getMPStatus isoToScreenX isoToScreenY":
        "Java globals of LuaManager$GlobalObject read by Defense (the combat configuration, a transfer's granted duration, the "
        "multiplayer status, the ring's iso-to-screen mapping)",
}
DEFENSE_CLASSES = {
    "CombatConfigKey IsoWindow LosUtil WeaponType":
        "Java classes the game exposes to Lua, read by Defense (combat configuration keys, windows, line of sight, weapon types)",
}
DEFENSE_LUA = {
    "ISAddSheetRope ISClimbLadderAction ISClimbSheetRopeAction ISClimbThroughWindow ISLockDoor ISOpenCloseWindow ISRemoveBrokenGlass ISSitOnGround ISSmashWindow":
        "timed actions the game's own Lua defines, which Defense queues as the game's own actions (windows, climbs, doors, sitting)",
}

# Game names that the two lists above cannot show: judged by hand against the game's Lua.
GAME_OTHER = {
    "Events": "the table of the game's events, made by LuaManager (every vanilla file reads it)",
    "__classmetatables": "the game's table of every exposed Java class's metatable (vanilla ISUI reads it; Hooks wraps Java classes through it)",
    "getAverageFPS": "a Java global of Core, read by the game's own ISEquippedItem",
    "instanceof": "the Java global the game's Lua uses for every class test (LuaManager$GlobalObject.instanceof, a static of the exposer)",
    "UIWorldMap": "the world map's Java view, exposed by its own setExposed (zombie.worldMap); the game's ISWorldMap calls UIWorldMap.new",
    "WorldMapVisited": "the world map's discovered-squares table, exposed by its own setExposed; the game's ISMapDefinitions calls WorldMapVisited.getInstance()",
    "ISWorldMap_instance": "set by the game's ISWorldMap when the world map is made, and read by its chat and map code",
}
# What other mods define. Each is read only to find out whether that mod is there (behind a nil test) or to call into it.
OTHER_MODS = {
    "AutoAll HiddenSkills InventionsMenu LSGetContextOptions LSInv LSResearchMenu LSProductionMenu LSApplyPerfumeAction LSHygiene LSMoodleManager LSMovObjs LSUtil LuaBuddy PerfumeContextMenu "
    "ToiletContextMenu ToiletGroundContextMenu ZenWellnessContextMenu":
        "globals of the Lifestyle, Auto All and Lua Buddy mods, read for their presence (an absent mod leaves them nil)",
    "InventoryItemFactory":
        "not found in the game's Lua of this build (only a comment); Core/UI/Tooltip/Links reads it behind `InventoryItemFactory and ...`",
    "LITERATURE_HIDDEN UI_BORDER_SPACING":
        "NOT defined by the game or the mods checked: read behind `x and ...` / `x or default` so a nil changes nothing "
        "(UI_BORDER_SPACING is a local of one vanilla file, so the `or 5` always wins); listed in the report for the owner to decide",
    "NeatInventory KeyNamer": "globals of the Neat Inventory and Key Namer mods, read behind a nil test for their presence (Logistics)",
}
# The mod's own globals.
OWN = {
    "SecondNature": "the mod's one table (SecondNature.lua)",
    "SNCloseDoor SNOpenVehicleDoor SNUnlockVehicleDoor": "the shared server-checked actions (shared/SecondNature/Actions.lua)",
}
GAME_FUNCTIONS.update(DEFENSE_FUNCTIONS)
GAME_CLASSES.update(DEFENSE_CLASSES)
GAME_LUA.update(DEFENSE_LUA)
GROUPS = {"Lua": LUA_GLOBALS, "game function": GAME_FUNCTIONS, "game class": GAME_CLASSES, "game Lua": GAME_LUA,
          "game other": GAME_OTHER, "other mod or undefined": OTHER_MODS, "the mod": OWN}


def known_globals() -> dict[str, str]:
    """name -> the reason it may be read. A name in two groups is a mistake of this file, so it is refused."""
    known: dict[str, str] = {}
    for kind, group in GROUPS.items():
        for key, why in group.items():
            for name in key.split():
                if name in known:
                    raise ValueError(f"{name} is listed twice in tools/source_checks.py")
                known[name] = f"{kind}: {why}"
    return known


def read_problems(files=None, root: Path = ROOT, known=None) -> list[str]:
    known = known_globals() if known is None else known
    out = []
    for path in files if files is not None else src.lua_files():
        for line, name in src.global_lines(path, "GETGLOBAL"):
            if name not in known:
                out.append(f"{src.rel(path, root)}:{line}: reads global {name}, which is neither Lua's, the game's, nor the mod's "
                           "(a local used before the line that defines it? a name the game does not have?)")
    return out


def game_problems(game: Path) -> list[str]:
    """Each name the lists above credit to the game must still be in the game (its Lua, or javap of its Java)."""
    lua_defined = set()
    head = re.compile(r"^\s*(?:function\s+([A-Za-z_]\w*)|([A-Za-z_]\w*)\s*=(?!=))", re.M)
    for folder in ("client", "shared", "server"):
        for path in (game / "media/lua" / folder).rglob("*.lua"):
            for m in head.finditer(path.read_text(errors="replace")):
                lua_defined.add(m.group(1) or m.group(2))
    jar = game / "projectzomboid.jar"

    def javap(*classes, code=False):
        return subprocess.run(["javap", "-p", *(["-c"] if code else []), "-cp", str(jar), *classes], capture_output=True, text=True).stdout

    functions = set(re.findall(r"\b(\w+)\(", javap("zombie.Lua.LuaManager$GlobalObject")))
    listing = javap("zombie.Lua.LuaManager$Exposer", "zombie.Lua.LuaManager", code=True)
    classes = {m.rsplit("/", 1)[-1].rsplit("$", 1)[-1] for m in re.findall(r"// class ([\w/$]+)", listing)}
    # Enums and a few classes are exposed by a name Lua sees that is not the Java simple name: found in the exposer's strings.
    classes |= set(re.findall(r'// String (\w+)', listing))
    out = []
    for kind, where in (("game function", functions | lua_defined), ("game class", classes | lua_defined), ("game Lua", lua_defined | functions)):
        for names in GROUPS[kind]:
            for name in names.split():
                if name not in where:
                    out.append(f"{kind} {name} is on the read list of tools/source_checks.py but the game at {game} has no such name")
    if not jar.is_file():
        out.append(f"no {jar} to check the game names against")
    return out


# ---------------------------------------------------------------------------------------------------------------------
# Requires

def requires(text: str) -> list[tuple[int, str]]:
    """(line, name) of every require "name" / require("name") of the source, comments skipped."""
    code, out = src.strip(text), []
    for m in re.finditer(r"\brequire\s*\(?\s*([\"'])", code):
        end = text.find(m.group(1), m.end())
        if code[end + 1:end + 8].lstrip().startswith(".."):
            continue  # a name built at run time: only its start is written
        out.append((text.count("\n", 0, m.start()) + 1, text[m.end():end]))
    return out


def folder_of(module: str) -> str | None:
    """'Map' for SecondNature/Map/X, 'Core' for SecondNature/Core/..., None for any other path."""
    parts = module.split("/")
    return parts[1] if len(parts) > 2 and parts[0] == "SecondNature" else None


TOP_REQUIRE = re.compile(r"^local\s+(\w+)\s*=\s*require\s*\(?\s*[\"']([^\"']+)[\"']\s*\)?\s*$", re.M)


def require_problems(files=None, root: Path = ROOT, client: Path = src.CLIENT, shared: Path = src.SHARED) -> list[str]:
    out = []
    for path in files if files is not None else src.lua_files():
        mine = folder_of(src.module_name(path))
        text = path.read_text(encoding="utf-8", errors="replace")
        # A top-level local that requires a module the file already holds in a top-level local of the same name is a copy.
        held = {}
        for m in TOP_REQUIRE.finditer(src.strip(text)):
            name = text[m.start(2):m.end(2)]  # (strings are blanked in the stripped code, at the same places)
            key = (m.group(1), name)
            line = text.count("\n", 0, m.start()) + 1
            if key in held:
                out.append(f"{src.rel(path, root)}:{line}: requires {name} into {m.group(1)} again (line {held[key]})")
            else:
                held[key] = line
        for line, name in requires(text):
            where = f"{src.rel(path, root)}:{line}"
            if name.startswith("SecondNature/") and not ((client / (name + ".lua")).is_file() or (shared / (name + ".lua")).is_file()):
                out.append(f"{where}: requires {name}, which is no file")
            theirs = folder_of(name)
            if mine in FEATURES and theirs in FEATURES and theirs != mine:
                out.append(f"{where}: {mine} requires {name}, a file of another feature (features depend only on the core)")
            if mine == "Core" and theirs in FEATURES:
                out.append(f"{where}: the core requires {name}, a feature (the core never names a feature)")
    return out


# ---------------------------------------------------------------------------------------------------------------------
# Text keys

UI_JSON = src.SHARED / "Translate/EN/UI.json"
PREFIX = "UI_SecondNature_"
# Keys are "UI_SecondNature_<module>_<id>". The text of a module is checked both ways once the file holds any key of it
# (a module whose text is not written yet is checked for nothing: it cannot lack a key from a file that has none of its text).
MODULE_FOLDERS = {"map": "Map", "autopilot": "Autopilot", "logistics": "Logistics", "defense": "Defense"}
# In a Map file a string given to one of these is an id of Map's text: Words.t(id) is the core's Theme.t("map_" .. id), and
# the files keep `local t = Words.t`; `say` is what the pure modules are handed; Game.tell, Game.told, Game.telld say it aloud.
MAP_CALLS = re.compile(r"(?:(?<![\w.])t|(?<![\w.])words|Words\.t|(?<![\w.])say|Game\.tel{1,2}d?|Game\.told)\s*\(\s*$")
THEME_CALL = re.compile(r"Theme\.t\s*\(\s*$")

# Keys assembled at run time, each by its start: prefix (after UI_SecondNature_) -> why no code names the whole key. A key
# built with `..` whose start is not here fails, so a new dynamic key is a decision made here; every start listed here must
# begin at least one defined key, and a key defined with it counts as used.
DYNAMIC = {
    "map_cat_": "a search category's name, per id in the category table",
    "map_chance": "how likely a find is, per word of Loot.word (chanceRare, chanceCommon ...)",
    "map_color_": "a marker colour's name, per colour id",
    "map_ev_": "the evidence behind a result, per kind (and the short form)",
    "map_facet_access_": "a facet value of the search filter (open, closed ...), per value",
    "map_facet_detour_": "a facet value of the search filter, per value",
    "map_facet_evidence_": "a facet value of the search filter, per value",
    "map_facet_fresh_": "a facet value of the search filter, per value",
    "map_facet_state_": "a facet value of the search filter, per value",
    "map_flt_allOfChip_": "the 'all of' chip of a filter, per scope",
    "map_flt_allOf_": "the 'all of' filter entry, per scope",
    "map_flt_known_": "a filter on a field whose value is known, per field",
    "map_flt_unknown_": "a filter on a field whose value is unknown, per field",
    "map_found_": "where else a thing was found, per kind of place",
    "map_icon_": "a place icon's name, per icon (Places.icons)",
    "map_kind_": "a result's kind, per kind",
    "map_layer_": "a map layer's name, per layer id",
    "map_lootTag_": "a loot zone's tag, per zone tag Why names",
    "map_obj_": "an object type's name, per id",
    "map_profile": "what a settings profile did or refused, per scope and per reason",
    "map_progress_": "how far a search has got, per state",
    "map_recipe_": "a recipe filter's all/none entries, per prefix",
    "map_restock_": "what is known of a container's refill, per verdict and reason",
    "map_revisit_": "whether a revisit is likely, per verdict",
    "map_road": "a road's use and class, per id (road_use ..., roadClass_ ...)",
    "map_settingNotHere_": "why a setting cannot be changed here, per reason",
    "map_source_": "where a result's data comes from, per state and field",
    "map_stop_": "which stop of a route, per place",
    "map_turn": "a route turn's wording, per kind (turn_, turnShort_)",
    "map_way_": "the state of a way in, per Why.WAYS code",
    "map_why": "why a route or result is as it is, per code (why_, whyTurns ... whyArea)",
}


def built_or_whole(code: str, text: str, path_folder: str) -> tuple[list, list]:
    """(whole, built): the keys the file uses by their whole name, and the starts of those it builds with `..`, each as
    (line, key without UI_SecondNature_)."""
    whole, built = [], []
    for line, value, start, end in src.string_spans(text):
        before = code[:start].rstrip() if False else text[max(0, start - 40):start]
        after = code[end:end + 6].lstrip()
        joined = after.startswith("..")
        key = None
        if value.startswith(PREFIX):
            key = value[len(PREFIX):]
        elif THEME_CALL.search(before):
            key = value
        elif path_folder == "Defense" and re.fullmatch(r"kills[A-Z]\w*", value):
            # KillHud passes its keys through say(), including table-driven and conditional labels.
            key = "defense_" + value
        elif path_folder == "Map" and MAP_CALLS.search(before):
            key = "map_" + value
        if key is not None:
            (built if joined else whole).append((line, key))
    return whole, built


def json_keys(text: str):
    """The table of a JSON file and the keys it gives twice."""
    twice = []

    def pairs(items):
        seen = {}
        for key, value in items:
            if key in seen:
                twice.append(key)
            seen[key] = value
        return seen

    return json.loads(text, object_pairs_hook=pairs), twice


def theme_defaults() -> set[str]:
    path = src.MOD_DIR / "Core/UI/Theme.lua"
    found = re.search(r"Theme\.defaults = \{(.*?)\n\}", path.read_text(encoding="utf-8"), re.S) if path.is_file() else None
    return set(re.findall(r"(\w+)\s*=\s*\"", found.group(1))) if found else set()


# Keys said through a helper that takes the key after the player (`Game.onWatched` hands "watchedHere" to Game's `say(body, told, key, ...)`),
# which the call patterns above cannot see: each with where it is said.
INDIRECT = {"map_watchedHere": "Map/Game.lua, Watch.onWatched through say(body, true, key, ...)",
            "map_on": "Map/Options.lua, Options.text: Words.t(value and \"on\" or \"off\")",
            "map_off": "Map/Options.lua, Options.text: Words.t(value and \"on\" or \"off\")"}


def text_problems(files=None, root: Path = ROOT, table_path: Path = UI_JSON, dynamic=None, defaults=None) -> list[str]:
    dynamic = DYNAMIC if dynamic is None else dynamic
    defaults = theme_defaults() if defaults is None else defaults
    name = src.rel(table_path, root)
    try:
        table, twice = json_keys(table_path.read_text(encoding="utf-8"))
    except (ValueError, OSError) as failure:
        return [f"{name}: not valid JSON ({failure})"]
    out = [f"{name}: key {key} is given twice" for key in sorted(set(twice))]
    ids = {key[len(PREFIX):] for key in table if key.startswith(PREFIX)}
    out += [f"{name}: key {key} does not start with {PREFIX}" for key in table if not key.startswith(PREFIX)]
    modules = {key.split("_")[0] for key in ids} & set(MODULE_FOLDERS)
    used: dict[str, str] = {}
    for path in files if files is not None else src.lua_files():
        text = path.read_text(encoding="utf-8", errors="replace")
        where = src.rel(path, root)
        parts = path.as_posix().split("/SecondNature/")
        folder = parts[-1].split("/")[0] if len(parts) > 1 else ""
        whole, built = built_or_whole(src.strip(text), text, folder)
        for line, key in whole:
            module = key.split("_")[0]
            if module in MODULE_FOLDERS and module not in modules:
                continue  # text of a module that has none written yet
            used.setdefault(key, f"{where}:{line}")
            if key not in ids and key not in defaults and not any(key.startswith(p) for p in dynamic):
                out.append(f"{where}:{line}: text {PREFIX}{key} is used but not defined in {name}")
        for line, key in built:
            if key.split("_")[0] in MODULE_FOLDERS and key.split("_")[0] not in modules:
                continue
            if key == "" or key.rstrip("_") in MODULE_FOLDERS:
                continue  # the bare namespace, or a module's: a helper that is handed ids, whose callers are checked
            if not any(key.startswith(prefix) for prefix in dynamic):
                out.append(f"{where}:{line}: text {PREFIX}{key}... is built at run time and its start is not in DYNAMIC (tools/source_checks.py)")
        if folder == "Map":
            for key in INDIRECT:
                used.setdefault(key, INDIRECT[key])
            # What is said of exactly one (`n == 1 and "xOne" or "x"`) is used with the text for any other number.
            for one, many in re.findall(r'== 1 and "(\w+)" or "(\w+)"', text):
                used.setdefault("map_" + one, where)
                used.setdefault("map_" + many, where)
            for one in re.findall(r'"(\w+One)"', text):
                if "map_" + one in ids:
                    used.setdefault("map_" + one, where)
                    used.setdefault("map_" + one[:-3], where)
    for prefix in dynamic:
        if not any(key.startswith(prefix) for key in ids) and prefix.split("_")[0] in modules:
            out.append(f"tools/source_checks.py: DYNAMIC lists {prefix}, which no defined key begins with")
    for key in sorted(ids):
        if key.split("_")[0] in modules and key not in used and not any(key.startswith(p) for p in dynamic):
            out.append(f"{name}: text {PREFIX}{key} is defined but never used")
    return out


def main(argv):
    game = None
    if "--game" in argv:
        game = Path(argv[argv.index("--game") + 1]).expanduser()
        argv = [a for a in argv if a not in ("--game", str(game), argv[argv.index("--game") + 1])]
    names = argv or ["syntax", "created", "reads", "requires", "text"] + (["game"] if game else [])
    table = {"syntax": syntax_problems, "created": created_problems, "reads": read_problems, "requires": require_problems,
             "text": text_problems, "game": lambda: game_problems(game)}
    found = 0
    for name in names:
        problems = table[name]()
        found += len(problems)
        print(f"{name}: {len(problems)} problem(s)")
        for problem in problems:
            print("  " + problem)
    return 1 if found else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
