-- UI/Hud: the frame every HUD piece lives in. The game's ISUI classes are the doubles that keep the game's own rules
-- (core/ui/doubles.lua: setX keeps a top-level element on the screen, the UI manager, the context menu, the pointer). Expected
-- numbers are worked by hand from the contract in UI/Hud: a 16-high line and a 7-wide character (the doubles' Small font), so a
-- titled frame's bar is 16 + 7 = 23 high; fractions are the share of the survivor's screen kept with six decimals.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local game = S.game()
local D = S.load("core/ui/doubles.lua")
local eq, check = S.eq, S.check
local clock = S.clock(500000)
local events = S.events({ "OnCreatePlayer", "OnPlayerDeath", "OnGameStart", "OnTick" })
S.fresh "SecondNature/Core/Runtime/Log"
S.fresh "SecondNature/Core/Runtime/Clock"
S.fresh "SecondNature/Core/Runtime/Work"
S.fresh "SecondNature/Core/Runtime/Hooks"
S.fresh "SecondNature/Core/UI/Theme"
S.fresh "SecondNature/Core/UI/Menu"
S.fresh "SecondNature/Core/Body/Body"

local function survivor(num)
    local p = { num = num, dead = false, aiming = false }
    function p:getPlayerNum() return self.num end
    function p:isLocalPlayer() return true end
    function p:isDead() return self.dead end
    function p:isAiming() return self.aiming end
    return p
end
local players
function getSpecificPlayer(num) return players[num] end

-- Whether the engine was told a frame consumes the mouse.
local consumed = {}
function UIElement:setConsumeMouseEvents(value) consumed[self] = value end

local Hud
local saves, loads
local passed = 0
local function persistence(initial)
    saves, loads = {}, {}
    -- The caller's file: what was last saved is what is loaded next.
    local files = {}
    for num, values in pairs(initial or {}) do files[num] = values end
    Hud.configure({
        load = function(num) loads[#loads + 1] = num; return files[num] end,
        save = function(num, values)
            local copy = {}
            for k, v in pairs(values) do copy[k] = v end
            saves[#saves + 1] = { num = num, values = copy }
            files[num] = copy
        end,
    })
end
local function lastSave() return saves[#saves] and saves[#saves].values end

local function fresh()
    D.reset_all()
    clock.ms = clock.ms + 100000
    D.mouse.down = {}
    consumed = {}
    players = { [0] = survivor(0) }
    -- The whole screen for one survivor.
    function getPlayerScreenLeft() return 0 end
    function getPlayerScreenTop() return 0 end
    function getPlayerScreenWidth() return D.screen.width end
    function getPlayerScreenHeight() return D.screen.height end
    package.loaded["SecondNature/Core/UI/Hud"] = nil
    Hud = require "SecondNature/Core/UI/Hud"
    persistence()
end
local function test(name, run) fresh(); run(); passed = passed + 1; S.pass(name) end

-- Pieces as modules register them: a vitals-like panel with a title, a grip and a click; a docking figure beside it.
local clicks = {}
local function vitals(extra)
    local def = { title = "Vitals", size = { 200, 80 }, home = { 10, 20 }, dock = true, resize = { min = { 100, 40 }, max = { 400, 300 } },
        draw = function(frame, character, x, y, w, h) frame.drawnWith = { character, x, y, w, h } end,
        click = function(frame, character, x, y) clicks[#clicks + 1] = { frame, character, x, y } end }
    for k, v in pairs(extra or {}) do def[k] = v end
    return def
end
local function figure(extra)
    local def = { title = "Body", size = { 150, 60 }, home = { 300, 20 }, dock = true }
    for k, v in pairs(extra or {}) do def[k] = v end
    return def
end

-- Where a frame is, to a hundredth of a pixel (a place is kept as a share of the screen, to six decimals).
local function at(frame, x, y) return math.abs(frame.x - x) < 0.01 and (y == nil or math.abs(frame.y - y) < 0.01) end

-- The menu the player gets: pressed and let go with the right button on the frame.
local function rightClick(frame)
    D.pointAt(frame, 5, 5)
    frame:onRightMouseDown(5, 5)
    frame:onRightMouseUp(5, 5)
    return getPlayerContextMenu(frame.num)
end

-- Driving the mouse like the game: press at a point inside the frame, hold, move, let go.
local function press(frame, x, y)
    D.pointAt(frame, x, y)
    D.mouse.down[0] = true
    return frame:onMouseDown(x, y)
end
local function moveBy(frame, dx, dy)
    D.mouse.x, D.mouse.y = D.mouse.x + dx, D.mouse.y + dy
    D.tick()
end
local function hold(ms) clock.ms = clock.ms + ms; D.tick() end
local function release(frame)
    D.mouse.down[0] = false
    return frame:onMouseUp(D.mouse.x - frame:getAbsoluteX(), D.mouse.y - frame:getAbsoluteY())
end
-- A whole drag: press, hold the 400 ms, move, let go.
local function drag(frame, fromX, fromY, dx, dy)
    press(frame, fromX, fromY)
    hold(400)
    moveBy(frame, dx, dy)
    release(frame)
end

test("nothing is made at load, and a piece makes frames only for local players it is wanted for", function()
    eq(#D.ui, 0, "the module puts nothing in the UI manager at load")
    local survivor0 = players[0]
    players = {}
    check(Hud.piece("mod", "vitals", vitals()), "registered")
    eq(#D.ui, 0, "no survivor yet, no frame")
    players[0] = survivor0
    Hud.sync(players[0])
    eq(#D.ui, 1, "a frame for the survivor")
    local frame = Hud.frame(0, "mod.vitals")
    check(frame and frame.player == players[0] and frame.num == 0, "it is that survivor's")
    Hud.sync(players[0])
    eq(#D.ui, 1, "syncing again makes no second frame")
    check(Hud.unpiece("mod", "vitals"), "taken away")
    eq(#D.ui, 0, "its frame is gone from the UI manager")
    check(not Hud.unpiece("mod", "vitals"), "twice says so")
end)

test("a frame is placed by the piece's home, in the survivor's own part of the screen", function()
    Hud.piece("mod", "a", vitals())
    Hud.piece("mod", "right", vitals({ home = { -10, -20 }, dock = false }))
    Hud.piece("mod", "centre", vitals({ home = function(num, screen, w, h)
        eq(num, 0, "the home function gets the player number")
        return screen.left + (screen.width - w) / 2, screen.top + 48
    end, dock = false }))
    Hud.sync(players[0])
    D.tick()
    local a, right, centre = Hud.frame(0, "mod.a"), Hud.frame(0, "mod.right"), Hud.frame(0, "mod.centre")
    check(a.x == 10 and a.y == 20, "offsets from the top left")
    eq(a.width, 200, "the content's width")
    eq(a.height, 103, "the content's height and the 23-high title bar")
    eq(right.x, 1920 - 200 - 10, "a negative offset counts from the right edge")
    eq(right.y, 1036 - 103 - 20, "and from the bottom edge, the whole frame inside")
    eq(centre.x, 860, "a function places it: centred (1920 - 200) / 2")
    eq(centre.y, 48, "48 from the top")
end)

test("each local player has frames of their own, in their own part of a split screen, with settings of their own", function()
    players[1] = survivor(1)
    function getPlayerScreenLeft(num) return num == 1 and 960 or 0 end
    function getPlayerScreenWidth() return 960 end
    Hud.piece("mod", "a", vitals())
    Hud.syncAll()
    local one, two = Hud.frame(0, "mod.a"), Hud.frame(1, "mod.a")
    check(one and two and one ~= two, "a frame each")
    D.tick()
    eq(one.x, 10, "player 0 at its home in the left half")
    eq(two.x, 970, "player 1 at its home in the right half")
    Hud.set(1, "lock", true)
    eq(Hud.get(0, "lock"), false, "player 0's lock is its own")
    eq(Hud.get(1, "lock"), true, "player 1 locked theirs")
    -- Moved in the right half, kept as a share of that half.
    Hud.set(1, "lock", false)
    drag(two, 50, 50, 100, 0)
    local values = lastSave()
    eq(saves[#saves].num, 1, "saved for player 1")
    eq(values["mod.a.x"], 0.114583, "(1070 - 960) / 960, six decimals")
    eq(values["mod.a.y"], 0.019305, "20 / 1036")
    eq(Hud.get(0, "mod.a.x"), nil, "nothing kept for player 0")
    -- A survivor who leaves the slot takes their frames with them.
    players[1] = survivor(1)
    D.tick()
    check(Hud.frame(1, "mod.a") == nil and Hud.frame(0, "mod.a") ~= nil, "only player 1's went")
end)

test("hold and drag moves a frame and remembers where it was left; a quick click never moves it and is handed to the piece", function()
    Hud.piece("mod", "vitals", vitals())
    Hud.sync(players[0])
    local frame = Hud.frame(0, "mod.vitals")
    D.tick()
    -- A click: pressed and let go inside 100 ms.
    press(frame, 50, 50)
    hold(100)
    release(frame)
    eq(#clicks, 1, "the piece hears the click")
    check(clicks[1][1] == frame and clicks[1][2] == players[0], "with the frame and the survivor")
    check(clicks[1][3] == 50 and clicks[1][4] == 27, "where, in the content's own coordinates (50, 50 - 23)")
    check(frame.x == 10 and frame.y == 20 and #saves == 0, "nothing moved, nothing saved")
    -- Moved too early: a wandering press is never a hold.
    press(frame, 50, 50)
    moveBy(frame, 20, 0)
    hold(500)
    moveBy(frame, 30, 0)
    release(frame)
    check(frame.x == 10 and #saves == 0, "wandered before the hold was up: it stays")
    -- Hold 400 ms, then drag.
    press(frame, 50, 10)
    hold(399)
    check(not frame.moving, "not yet after 399 ms")
    check(frame:holdProgress() ~= nil, "the line along the top is filling")
    hold(1)
    check(frame.moving, "moving at 400 ms")
    moveBy(frame, 100, 50)
    check(frame.x == 110 and frame.y == 70, "follows the mouse")
    release(frame)
    check(not frame.moving, "let go")
    eq(lastSave()["mod.vitals.x"], 0.057292, "110 / 1920 saved")
    eq(lastSave()["mod.vitals.y"], 0.067568, "70 / 1036 saved")
    eq(#clicks, 1, "a drag is not a click")
    -- A new frame (a respawn) comes back where it was left.
    Hud.remove(0)
    Hud.sync(players[0])
    D.tick()
    local again = Hud.frame(0, "mod.vitals")
    check(math.abs(again.x - 110) < 0.1 and math.abs(again.y - 70) < 0.1, "remembered: " .. again.x .. "," .. again.y)
end)

test("a frame is held inside the survivor's screen, and Instant moves it at once", function()
    Hud.piece("mod", "vitals", vitals({ dock = false }))
    Hud.sync(players[0])
    local frame = Hud.frame(0, "mod.vitals")
    D.tick()
    Hud.set(0, "hold", 0)
    press(frame, 50, 10)
    check(frame.moving, "hold 0: moving on the press")
    moveBy(frame, 9000, 9000)
    eq(frame.x, 1920 - 200, "kept inside on the right")
    eq(frame.y, 1036 - 103, "and at the bottom")
    release(frame)
    eq(lastSave()["mod.vitals.x"], 0.895833, "(1920 - 200) / 1920")
end)

test("a locked frame cannot be moved or resized, and unlocking gives both back", function()
    Hud.piece("mod", "vitals", vitals())
    Hud.sync(players[0])
    local frame = Hud.frame(0, "mod.vitals")
    D.tick()
    Hud.set(0, "lock", true)
    drag(frame, 50, 10, 100, 0)
    eq(frame.x, 10, "locked: it stays")
    press(frame, 195, 98)
    check(not frame.resizing, "the grip does nothing while locked")
    release(frame)
    Hud.set(0, "lock", false)
    drag(frame, 50, 10, 100, 0)
    eq(frame.x, 110, "unlocked: it moves")
end)

test("the grip resizes within the piece's limits, saves on release, and a double-click gives the default size back", function()
    Hud.piece("mod", "vitals", vitals({ size = function(frame, character, w, h) return w or 200, h or 80 end }))
    Hud.sync(players[0])
    local frame = Hud.frame(0, "mod.vitals")
    D.tick()
    -- The grip is the 14-pixel corner: the content is 200 x 80 under the 23-high bar.
    press(frame, 195, 98)
    check(frame.resizing, "pressed on the grip")
    moveBy(frame, 50, 30)
    eq(Hud.get(0, "mod.vitals.w"), 250, "200 + 50")
    eq(Hud.get(0, "mod.vitals.h"), 110, "80 + 30")
    D.tick()
    check(frame.width == 250 and frame.height == 110 + 23, "the frame follows: " .. frame.width .. "x" .. frame.height)
    release(frame)
    eq(lastSave()["mod.vitals.w"], 250, "saved on release")
    eq(lastSave()["mod.vitals.h"], 110, "both")
    -- Limits: 100 x 40 at least, 400 x 300 at most.
    clock.ms = clock.ms + 1000
    D.pointAt(frame, frame.width - 5, frame.height - 5)
    press(frame, frame.width - 5, frame.height - 5)
    moveBy(frame, 5000, 5000)
    check(Hud.get(0, "mod.vitals.w") == 400 and Hud.get(0, "mod.vitals.h") == 300, "no larger than the piece's maximum")
    moveBy(frame, -9000, -9000)
    check(Hud.get(0, "mod.vitals.w") == 100 and Hud.get(0, "mod.vitals.h") == 40, "no smaller than its minimum")
    release(frame)
    -- Double-click the grip: back to the default.
    D.tick()
    clock.ms = clock.ms + 1000
    press(frame, frame.width - 5, frame.height - 5)
    release(frame)
    clock.ms = clock.ms + 100
    local took = press(frame, frame.width - 5, frame.height - 5)
    check(took == true and not frame.resizing, "the second click is the reset, not a resize")
    release(frame)
    eq(Hud.get(0, "mod.vitals.w"), nil, "the size is forgotten")
    eq(lastSave()["mod.vitals.w"], nil, "and saved so")
    D.tick()
    eq(frame.width, 200, "the default size again")
    -- A piece with no grip has none.
    Hud.piece("mod", "plain", vitals({ resize = false, home = { 300, 400 }, dock = false }))
    Hud.sync(players[0])
    local plain = Hud.frame(0, "mod.plain")
    D.tick()
    press(plain, plain.width - 5, plain.height - 5)
    check(not plain.resizing, "no grip, no resize")
    release(plain)
end)

test("clicks go through while the survivor aims, and come back when they stop", function()
    Hud.piece("mod", "vitals", vitals())
    Hud.sync(players[0])
    local frame = Hud.frame(0, "mod.vitals")
    D.tick()
    check(consumed[frame.javaObject] ~= false, "the frame takes the mouse (the engine's default)")
    players[0].aiming = true
    D.tick()
    eq(consumed[frame.javaObject], false, "aiming: the engine is told the frame consumes nothing")
    eq(press(frame, 50, 50), nil, "and a press that reaches it is the world's")
    check(not frame.press, "it began nothing")
    D.mouse.down[0] = false
    players[0].aiming = false
    D.tick()
    eq(consumed[frame.javaObject], true, "aim let go: the frame takes the mouse again")
    Hud.set(0, "clickThrough", false)
    players[0].aiming = true
    D.tick()
    eq(consumed[frame.javaObject], true, "unless the player turned click-through off")
end)

test("a status line never takes the mouse and has no hit box, and is drawn at its own place from what the piece says", function()
    local told = {}
    Hud.piece("mod", "status", { passive = true, title = "ignored", background = false,
        size = function() return 300, 20 end,
        home = function(num, screen, w) return screen.left + (screen.width - w) / 2, screen.top + 48 end,
        draw = function(frame, character, x, y, w, h) told[#told + 1] = { x, y, w, h } end })
    Hud.sync(players[0])
    local frame = Hud.frame(0, "mod.status")
    D.tick()
    check(frame.width == 0 and frame.height == 0, "no hit box")
    eq(consumed[frame.javaObject], false, "the engine is told it consumes nothing")
    check(frame.x == 810 and frame.y == 48, "at its place, from its content size: (1920 - 300) / 2")
    eq(frame.titleH, 0, "no title bar")
    eq(press(frame, 0, 0), nil, "a press is not its own")
    frame:prerender()
    frame:render()
    check(#told == 1 and told[1][1] == 0 and told[1][2] == 0 and told[1][3] == 300 and told[1][4] == 20, "drawn with the content box")
    eq(#D.drawn, 0, "and no background of the frame's own")
end)

test("a piece that follows other UI is asked again each frame, until the player puts it somewhere", function()
    local hotbar = 900
    Hud.piece("mod", "strip", vitals({ dock = false, home = function(num, screen, w, h) return 400, hotbar - h end }))
    Hud.sync(players[0])
    local frame = Hud.frame(0, "mod.strip")
    D.tick()
    eq(frame.y, 900 - 103, "above the hotbar")
    hotbar = 700
    D.tick()
    eq(frame.y, 700 - 103, "the hotbar moved: so did it")
    drag(frame, 50, 10, 0, -50)
    local at = frame.y
    hotbar = 500
    D.tick()
    check(math.abs(frame.y - at) < 0.1 and math.abs(frame.y - (597 - 50)) < 0.1, "moved by the player: the place is theirs now: " .. frame.y)
end)

test("two docking pieces dock when dropped beside each other, move as one, and separate on request", function()
    local width = 200
    Hud.piece("mod", "vitals", vitals({ resize = false, size = function() return width, 80 end }))
    Hud.piece("mod", "figure", figure())
    Hud.sync(players[0])
    local a, b = Hud.frame(0, "mod.vitals"), Hud.frame(0, "mod.figure")
    D.tick()
    check(a.x == 10 and b.x == 300, "apart at first")
    -- Dropped far from the side: no dock.
    drag(b, 20, 10, 10, 0)
    eq(Hud.get(0, "mod.figure.dock"), nil, "310 is 100 from the side of the other: not docked")
    -- From 310 to 215: 5 from the other's right side (10 + 200), level with it.
    drag(b, 20, 10, -95, 0)
    eq(Hud.get(0, "mod.figure.dock"), "mod.vitals|right", "docked on its right")
    check(at(b, 214, a.y), "flush: 10 + 200 + the 4-pixel gap, level")
    eq(lastSave()["mod.figure.dock"], "mod.vitals|right", "the dock is saved")
    check(lastSave()["mod.vitals.x"] ~= nil and lastSave()["mod.figure.x"] ~= nil, "and the place of both")
    -- Either one moves both, and the other does not slip back to where it was while the mouse is still down.
    press(b, 20, 10)
    hold(400)
    moveBy(b, 0, 30)
    D.tick()
    D.tick()
    check(at(a, 10, 50) and at(b, 214, 50), "dragging the figure carries the vitals panel through every frame: " .. a.y .. "," .. b.y)
    moveBy(b, 0, -30)
    release(b)
    check(at(a, 10, 20) and at(b, 214, 20), "and back to where they were")
    drag(a, 50, 10, 100, 40)
    check(at(a, 110, 60) and at(b, 314, 60), "moved as one: " .. a.x .. "," .. b.x)
    drag(b, 20, 10, -60, -20)
    check(at(a, 50, 40) and at(b, 254, 40), "moved from the other one too: " .. a.x .. "," .. b.x)
    -- The pair stays on the screen as one box: 200 + 4 + 150 wide.
    drag(a, 50, 10, 9000, 0)
    check(at(a, 1920 - 354) and at(b, 1920 - 150), "the pair's right edge is the screen's")
    -- A piece that grows keeps the one beside it flush.
    width = 260
    D.tick()
    check(at(b, a.x + 260 + 4), "the figure follows its anchor's new width")
    -- Separated from the menu.
    local menu = rightClick(a)
    check(menu and D.option(menu, "Separate the panels"), "the menu offers to separate a docked piece")
    menu:select(D.option(menu, "Separate the panels"))
    eq(Hud.get(0, "mod.figure.dock"), "none", "separated: kept as an explicit \"none\"")
    eq(lastSave()["mod.figure.dock"], "none", "and saved so")
    local y = a.y
    drag(b, 20, 10, 0, 200)
    check(b.y ~= y and at(a, a.x, y), "now they move apart")
    check(D.option(rightClick(a), "Separate the panels") == nil, "nothing to separate any more")
end)

test("a piece dropped beside another's left side docks on the left, flush, whichever frame the game updates first", function()
    -- The figure is registered (and so updated) before the panel it docks to.
    Hud.piece("mod", "figure", figure({ home = { 600, 20 } }))
    Hud.piece("mod", "vitals", vitals({ resize = false }))
    Hud.sync(players[0])
    local a, b = Hud.frame(0, "mod.vitals"), Hud.frame(0, "mod.figure")
    D.tick()
    drag(a, 50, 10, 350, 0)
    check(at(a, 360) and Hud.get(0, "mod.figure.dock") == nil, "the vitals panel moved to 360, 40 from the figure: no dock")
    -- The figure (150 wide) dropped so that its right side is 3 pixels short of the vitals panel's left side.
    drag(b, 20, 10, 207 - 600, 0)
    eq(Hud.get(0, "mod.figure.dock"), "mod.vitals|left", "docked on its left")
    check(at(b, 360 - 150 - 4, a.y), "flush on the left, 4 off")
    -- Dragging the one that is updated first carries the other through every frame, not only the one that ends the pass.
    press(b, 20, 10)
    hold(400)
    moveBy(b, 0, 30)
    D.tick()
    D.tick()
    check(at(a, 360, 50) and at(b, 206, 50), "both at 50: " .. a.y .. "," .. b.y)
    release(b)
    check(at(a, 360, 50) and at(b, 206, 50), "and still there after the drop")
end)

test("a piece that is not wanted has no frame, and the HUD key hides and shows every piece of a survivor", function()
    local flag = false
    Hud.piece("mod", "vitals", vitals({ wanted = function(character) check(character == players[0], "asked about the survivor"); return flag end }))
    Hud.piece("mod", "figure", figure())
    Hud.sync(players[0])
    check(Hud.frame(0, "mod.vitals") == nil and Hud.frame(0, "mod.figure") ~= nil, "only the wanted one")
    flag = true
    Hud.syncAll()
    check(Hud.frame(0, "mod.vitals") ~= nil, "wanted now: its frame")
    eq(#Hud.frames(0), 2, "both, in the order registered")
    eq(Hud.frames(0)[1].key, "mod.vitals", "the first registered first")
    Hud.toggle(players[0])
    eq(#D.ui, 0, "hidden: no frames")
    eq(lastSave().hidden, true, "and kept")
    Hud.toggle(players[0])
    eq(#Hud.frames(0), 2, "shown again")
    eq(lastSave().hidden, nil, "back to the default, kept as nothing")
    players[0].dead = true
    Hud.sync(players[0])
    eq(#D.ui, 0, "a dead survivor has no HUD")
    players[0].dead = false
    -- A piece whose wanted fails is logged and left out; the others stay.
    Hud.piece("mod", "broken", figure({ wanted = function() error("broken piece") end, home = { 700, 700 } }))
    Hud.syncAll()
    check(Hud.frame(0, "mod.broken") == nil and Hud.frame(0, "mod.figure") ~= nil, "a failing piece shows nothing, the rest show")
end)

test("the right-click menu locks, hides, resets and carries the piece's own entries, each with an icon of its own", function()
    local chosen = {}
    Hud.piece("mod", "vitals", vitals({ menu = function(character, frame)
        return { { id = "settings", label = "HUD settings...", icon = "settings", run = function(ctx) chosen[#chosen + 1] = ctx.player end } }
    end }))
    Hud.sync(players[0])
    local frame = Hud.frame(0, "mod.vitals")
    D.tick()
    -- Right-click the way the engine does it: pressed and let go on the frame.
    check(frame:onRightMouseDown(5, 5), "the press is the frame's")
    D.pointAt(frame, 5, 5)
    check(frame:onRightMouseUp(5, 5), "and so is the release")
    local menu = getPlayerContextMenu(0)
    local names = D.optionNames(menu)
    eq(table.concat(names, "|"), "Lock in place|Hide this panel|HUD settings...|Reset position", "what a fresh, undocked, unresized frame offers")
    local seen = {}
    for _, option in ipairs(menu.options) do
        check(option.iconTexture, option.name .. " has an icon")
        local name = option.iconTexture:getName()
        check(not seen[name], option.name .. " has an icon of its own")
        seen[name] = true
    end
    menu:select(D.option(menu, "HUD settings..."))
    eq(chosen[1], players[0], "the piece's entry gets the survivor")
    menu:select(D.option(menu, "Lock in place"))
    eq(Hud.get(0, "lock"), true, "locked")
    eq(lastSave().lock, true, "and kept")
    local again = rightClick(frame)
    check(D.option(again, "Lock in place").checkMark == true, "the lock shows as checked")
    -- Reset size is offered once there is a size to reset.
    Hud.set(0, "lock", false)
    Hud.set(0, "mod.vitals.w", 300)
    check(D.option(rightClick(frame), "Reset size"), "a resized piece offers its default size back")
    -- A right-click that began elsewhere opens nothing.
    getPlayerContextMenu(0):clear()
    check(frame:onRightMouseUp(5, 5) == nil, "no press, no menu")
    -- Hide.
    menu = rightClick(frame)
    menu:select(D.option(menu, "Hide this panel"))
    check(Hud.frame(0, "mod.vitals") == nil, "hidden: its frame is gone")
    eq(lastSave()["mod.vitals.hidden"], true, "and kept")
    -- A piece may say what hiding does (it has a setting of its own).
    local hid
    Hud.piece("mod", "own", figure({ hide = function(character) hid = character end, home = { 700, 700 } }))
    Hud.sync(players[0])
    local own = Hud.frame(0, "mod.own")
    menu = rightClick(own)
    menu:select(D.option(menu, "Hide this panel"))
    eq(hid, players[0], "the piece's own hide is called with the survivor")
    check(Hud.frame(0, "mod.own") ~= nil, "and the frame stays until the piece says so")
end)

test("the frame draws its background at the survivor's opacity, its title, and the right-click hint while pointed at", function()
    Hud.piece("mod", "vitals", vitals())
    Hud.sync(players[0])
    local frame = Hud.frame(0, "mod.vitals")
    D.tick()
    local function background()
        D.reset()
        frame:prerender()
        for _, e in ipairs(D.drawn) do
            if e.kind == "rect" and e.w == 200 and e.h == 103 then return e end
        end
    end
    -- The window colour's own 0.97 alpha times the default opacity 0.72.
    check(math.abs(background().color.a - 0.97 * 0.72) < 1e-9, "default opacity")
    Hud.set(0, "opacity", 0.5)
    check(math.abs(background().color.a - 0.97 * 0.5) < 1e-9, "the player's opacity")
    local title = D.find("Vitals")
    check(title and title.x == 8 and title.y == 3, "the title at 8, 3")
    check(D.find("Right-click") == nil, "no hint until pointed at")
    D.pointAt(frame, 100, 50)
    D.reset()
    frame:prerender()
    -- 200 - 26 - the title's 6 x 7 = 132 left: the full hint (23 x 7 = 161) does not fit, the short one (77) does.
    check(D.find("Right-click") and not D.find("Right-click for options"), "the shorter hint while pointed at, where the long one does not fit")
    Hud.set(0, "mod.vitals.w", 400)
    D.tick()
    D.pointAt(frame, 100, 50)
    D.reset()
    frame:prerender()
    check(D.find("Right-click for options"), "the longer hint where it fits")
    Hud.set(0, "mod.vitals.w", nil)
    D.tick()
    Hud.set(0, "hint", false)
    D.reset()
    frame:prerender()
    check(D.find("Right-click") == nil, "unless turned off")
    Hud.set(0, "title", false)
    D.tick()
    eq(frame.titleH, 0, "no title bar when the player does not want it")
    eq(frame.height, 80, "and the frame is only the content")
    -- The piece's content is drawn in the box under the bar.
    frame:render()
    check(frame.drawnWith[2] == 0 and frame.drawnWith[3] == 0 and frame.drawnWith[4] == 200, "content box without a bar")
    Hud.set(0, "title", true)
    D.tick()
    frame:render()
    check(frame.drawnWith[1] == players[0] and frame.drawnWith[3] == 23 and frame.drawnWith[5] == 80, "content box under the bar")
end)

test("a piece that fails to draw is logged once and drawn blank; the frame lives on", function()
    Hud.piece("mod", "vitals", vitals({ draw = function() error("piece failed") end }))
    Hud.sync(players[0])
    local frame = Hud.frame(0, "mod.vitals")
    D.tick()
    for _ = 1, 3 do frame:prerender(); frame:render() end
    check(Hud.frame(0, "mod.vitals") == frame, "the frame is still there")
    local faults = 0
    for _, line in ipairs(require("SecondNature/Core/Runtime/Log").module("core"):recent(100, "hud.mod.vitals.draw")) do
        if line:find(" guard.fault ", 1, true) then faults = faults + 1 end
    end
    eq(faults, 1, "one fault logged for three failures")
end)

test("settings come through the caller's load once per survivor and go out through its save; junk is dropped", function()
    persistence({ [0] = { lock = true, ["mod.vitals.x"] = 0.25, ["mod.vitals.y"] = 0.5, junk = {}, [7] = "number key", fn = print } })
    Hud.piece("mod", "vitals", vitals({ dock = false }))
    Hud.sync(players[0])
    local frame = Hud.frame(0, "mod.vitals")
    D.tick()
    eq(Hud.get(0, "lock"), true, "a loaded setting")
    eq(Hud.get(0, "junk"), nil, "a table is not a setting")
    eq(Hud.get(0, "fn"), nil, "nor is a function")
    check(frame.x == 480 and frame.y == 518, "placed from the loaded share: 0.25 * 1920, 0.5 * 1036")
    eq(#loads, 1, "loaded once")
    Hud.get(0, "hold")
    Hud.get(0, "lock")
    eq(#loads, 1, "and not again")
    eq(Hud.get(0, "hold"), 400, "an unset setting is its default")
    Hud.set(0, "hold", 250)
    eq(lastSave().hold, 250, "a change is saved with everything else")
    eq(lastSave().lock, true, "the rest as it was")
    Hud.set(0, "hold", 400)
    eq(lastSave().hold, nil, "a setting put back to its default is saved as nothing")
    Hud.set(0, "opacity", 0.72)
    eq(lastSave().opacity, nil, "the default opacity too")
    -- A caller whose callbacks fail costs the HUD nothing.
    Hud.configure({ load = function() error("no file") end, save = function() error("disk full") end })
    Hud.clear()
    Hud.piece("mod", "vitals", vitals({ dock = false }))
    Hud.sync(players[0])
    check(Hud.frame(0, "mod.vitals") ~= nil, "a frame without settings")
    Hud.set(0, "lock", true)
    eq(Hud.get(0, "lock"), true, "the setting holds in memory")
end)

test("several settings saved once, and the caller told when a save holding them has ended well", function()
    local ends = {}
    Hud.configure({ save = function(num, values, done)
        local copy = {}
        for k, v in pairs(values) do copy[k] = v end
        ends[#ends + 1] = { values = copy, done = done }
    end })
    local told = 0
    Hud.setMany(0, { { "lock", true }, { "hold", 400 }, { "mod.vitals.w", 350 } }, function() told = told + 1 end)
    eq(#ends, 1, "one save for all of them")
    eq(ends[1].values.lock, true, "the lock is in it")
    eq(ends[1].values["mod.vitals.w"], 350, "and the width")
    eq(ends[1].values.hold, nil, "a default is saved as nothing")
    -- The caller replaced that save with a newer one (another change): the first ends badly, the newer holds the values too.
    Hud.set(0, "opacity", 0.5)
    ends[1].done(false)
    eq(told, 0, "a save that did not end well tells nothing")
    ends[2].done(true)
    eq(told, 1, "the newer save that ended well does")
    Hud.set(0, "opacity", 0.6)
    eq(ends[3].done, nil, "nothing waits any more")
end)

test("a piece's own look, its background, its status on the title bar and the hint under a frame without one", function()
    Hud.configure({ look = function() return { bg = { r = 0.1, g = 0.2, b = 0.3, a = 0.5 }, accent = { r = 0, g = 1, b = 0 } } end })
    local status = "All well"
    Hud.piece("mod", "vitals", vitals({ look = function(character, frame)
        return { bg = { r = 0.7, g = 0.6, b = 0.5, a = 1 }, shadow = true }
    end, status = function() return status, { r = 1, g = 0, b = 0 } end }))
    Hud.piece("mod", "other", figure({ dock = false, home = { 500, 400 } }))
    Hud.sync(players[0])
    local frame, other = Hud.frame(0, "mod.vitals"), Hud.frame(0, "mod.other")
    D.tick()
    local function background(f, w, h)
        D.reset()
        f:prerender()
        for _, e in ipairs(D.drawn) do if e.kind == "rect" and e.w == w and e.h == h then return e end end
    end
    local box = background(frame, 200, 103)
    check(box.color.r == 0.7 and math.abs(box.color.a - 0.72) < 1e-9, "the piece's own background over the caller's, at the default opacity")
    -- The title in the caller's accent (the piece's look leaves it), with a dark shadow one pixel down and right.
    local title, shadow
    for _, e in ipairs(D.drawn) do
        if e.text == "Vitals" and e.x == 8 then title = e elseif e.text == "Vitals" and e.x == 9 then shadow = e end
    end
    check(title and title.color.g == 1 and shadow and shadow.y == 4 and shadow.color.r == 0, "the title, and its shadow")
    -- The status on the right of the title bar, in the piece's colour, while the frame is not pointed at: right-aligned at 200 - 8.
    local function drawn(text)
        for _, e in ipairs(D.drawn) do if e.kind == "text" and e.text == text and e.color.r + e.color.g + e.color.b > 0 then return e end end
    end
    local said = drawn("All well")
    check(said and said.color.r == 1 and said.x + said.w == 192, "the status at the bar's right")
    D.pointAt(frame, 100, 50)
    D.reset()
    frame:prerender()
    check(D.find("Right-click") and not D.find("All well"), "pointed at: the hint takes its place")
    -- The other piece keeps the caller's background.
    eq(background(other, 150, 83).color.r, 0.1, "another piece: the caller's look")
    -- Opacity of one piece's own: only its background changes.
    Hud.set(0, "mod.vitals.opacity", 0.3)
    check(math.abs(background(frame, 200, 103).color.a - 0.3) < 1e-9, "its own opacity")
    check(math.abs(background(other, 150, 83).color.a - 0.5 * 0.72) < 1e-9, "the other at the survivor's")
    eq(Hud.get(0, "mod.vitals.opacity"), 0.3, "a setting of that piece")
    -- Without its title bar the hint goes just under the frame, right-aligned at its width less 4, while it is pointed at.
    Hud.set(0, "title", false)
    D.tick()
    D.pointAt(frame, 100, 40)
    D.reset()
    frame:render()
    -- (196 pixels of room: the longer wording, 161, fits.)
    local hint = drawn("Right-click for options")
    check(hint and hint.y == frame.height + 2 and hint.x + hint.w == 196, "the hint under the frame")
    D.pointAt(other, 5, 5)
    D.reset()
    frame:render()
    check(D.find("Right-click") == nil, "not while pointed elsewhere")
end)

test("a piece that keeps its size in a setting of its own is told of the grip's press, drag, release and reset", function()
    local size, told = 200, {}
    local resize = {
        begin = function(frame, character) told[#told + 1] = "begin"; return { size = size } end,
        drag = function(frame, character, start, dx, dy) size = start.size + dx; told[#told + 1] = "drag " .. dx .. "," .. dy end,
        done = function(frame, character, start) told[#told + 1] = "done from " .. start.size end,
        reset = function() size = 200; told[#told + 1] = "reset" end,
        changed = function() return size ~= 200 end,
        grip = function() return not told.noGrip end,
    }
    Hud.piece("mod", "vitals", vitals({ resize = resize, size = function() return size, 80 end }))
    Hud.sync(players[0])
    local frame = Hud.frame(0, "mod.vitals")
    D.tick()
    press(frame, 195, 98)
    check(frame.resizing, "pressed on the grip")
    moveBy(frame, 50, 30)
    eq(size, 250, "the piece's setting follows the drag")
    D.tick()
    eq(frame.width, 250, "and the frame its size")
    release(frame)
    eq(table.concat(told, "|"), "begin|drag 50,30|drag 50,30|done from 200", "begin, each move, then done with what it began from")
    eq(Hud.get(0, "mod.vitals.w"), nil, "the frame stores no size of its own")
    check(D.option(rightClick(frame), "Reset size"), "Reset size is offered while the piece says it is changed")
    getPlayerContextMenu(0):select(D.option(getPlayerContextMenu(0), "Reset size"))
    eq(size, 200, "and gives the piece's own default back")
    check(D.option(rightClick(frame), "Reset size") == nil, "not offered once it is the default")
    -- Double-click on the grip: the piece's reset.
    told = {}
    clock.ms = clock.ms + 1000
    press(frame, frame.width - 5, frame.height - 5); release(frame)
    clock.ms = clock.ms + 100
    press(frame, frame.width - 5, frame.height - 5); release(frame)
    check(told[#told] == "reset", "a double-click resets: " .. table.concat(told, "|"))
    -- No grip for now: a press there is an ordinary press.
    told.noGrip = true
    D.tick()
    clock.ms = clock.ms + 1000
    press(frame, frame.width - 5, frame.height - 5)
    check(not frame.resizing and not frame:inGrip(frame.width - 5, frame.height - 5), "no grip, no resize")
    release(frame)
end)

test("a piece answers a right-click with a menu of its own, puts the frame's entries in it, and sees its frame when asked if wanted", function()
    local mine, seen = false, {}
    Hud.piece("mod", "vitals", vitals({
        rightClick = function(frame, character, x, y) seen.at = { x, y }; return mine end,
        wanted = function(character, frame) seen[#seen + 1] = frame or false; return true end,
    }))
    Hud.sync(players[0])
    local frame = Hud.frame(0, "mod.vitals")
    eq(seen[1], false, "asked first with no frame")
    Hud.sync(players[0])
    eq(seen[#seen], frame, "then with the live one")
    D.tick()
    local menu = rightClick(frame)
    check(D.option(menu, "Lock in place"), "the piece said no: the frame's menu")
    check(seen.at[1] == 5 and seen.at[2] == 5 - 23, "asked at the point in the content's coordinates")
    getPlayerContextMenu(0):clear()
    mine = true
    menu = rightClick(frame)
    eq(#menu.options, 0, "the piece's own menu: the frame opens none")
    local ids = {}
    for _, entry in ipairs(Hud.entries(frame)) do ids[#ids + 1] = entry.id end
    eq(table.concat(ids, ","), "lock,hide,separate,position,size", "the frame's entries, for the piece's menu")
end)

test("the caller's look changes the frame's colours, and Hud.refresh makes frames read it again", function()
    local look = { bg = { r = 0.1, g = 0.2, b = 0.3, a = 0.5 } }
    Hud.configure({ look = function() return look end })
    Hud.piece("mod", "vitals", vitals())
    Hud.sync(players[0])
    local frame = Hud.frame(0, "mod.vitals")
    D.tick()
    D.reset()
    frame:prerender()
    local box
    for _, e in ipairs(D.drawn) do if e.kind == "rect" and e.w == 200 and e.h == 103 then box = e end end
    check(box.color.r == 0.1 and math.abs(box.color.a - 0.5 * 0.72) < 1e-9, "the caller's background at the default opacity")
    look.bg = { r = 0.9, g = 0.9, b = 0.9, a = 1 }
    D.tick()
    D.reset()
    frame:prerender()
    for _, e in ipairs(D.drawn) do if e.kind == "rect" and e.w == 200 and e.h == 103 then box = e end end
    eq(box.color.r, 0.1, "read once, until told")
    Hud.refresh()
    D.tick()
    D.reset()
    frame:prerender()
    for _, e in ipairs(D.drawn) do if e.kind == "rect" and e.w == 200 and e.h == 103 then box = e end end
    eq(box.color.r, 0.9, "told: read again")
end)

test("install puts the events in once: frames come with a player, go with their death, and the tick follows the pieces", function()
    check(Hud.install(), "installed")
    check(Hud.install(), "again, harmlessly")
    eq(events.count("OnCreatePlayer"), 1, "one handler per event")
    eq(events.count("OnTick"), 1, "one tick handler")
    local flag = false
    Hud.piece("mod", "vitals", vitals({ wanted = function() return flag end }))
    eq(#D.ui, 0, "no frame yet")
    events.fire("OnCreatePlayer", 0, players[0])
    eq(#D.ui, 0, "the piece is not wanted")
    flag = true
    events.fire("OnTick")
    check(Hud.frame(0, "mod.vitals"), "a tick later it is wanted: its frame")
    flag = false
    events.fire("OnTick")
    check(Hud.frame(0, "mod.vitals"), "not asked again within 250 ms")
    clock.ms = clock.ms + 250
    events.fire("OnTick")
    check(Hud.frame(0, "mod.vitals") == nil, "asked at 250 ms: gone")
    flag = true
    events.fire("OnGameStart")
    check(Hud.frame(0, "mod.vitals"), "a new game: the frames are made")
    events.fire("OnPlayerDeath", players[0])
    eq(#D.ui, 0, "the dead survivor's frames go")
end)

test("Hide this panel can be undone by showing the piece; the HUD key's show-again leaves it hidden", function()
    Hud.piece("mod", "vitals", vitals())
    Hud.piece("mod", "figure", figure())
    Hud.sync(players[0])
    local menu = rightClick(Hud.frame(0, "mod.vitals"))
    menu:select(D.option(menu, "Hide this panel"))
    check(Hud.frame(0, "mod.vitals") == nil and Hud.frame(0, "mod.figure") ~= nil, "hidden from its menu")
    Hud.show(players[0], "mod.vitals")
    check(Hud.frame(0, "mod.vitals") ~= nil, "shown by the module turning the piece on")
    eq(lastSave()["mod.vitals.hidden"], nil, "and the hiding is forgotten")
    -- The HUD key: hide all, show again; a piece hidden from its own menu stays hidden.
    menu = rightClick(Hud.frame(0, "mod.figure"))
    menu:select(D.option(menu, "Hide this panel"))
    Hud.toggle(players[0])
    eq(#D.ui, 0, "the HUD key hides everything")
    Hud.toggle(players[0])
    check(Hud.frame(0, "mod.vitals") ~= nil, "and shows again what it hid")
    check(Hud.frame(0, "mod.figure") == nil, "but not the piece hidden from its own menu")
    eq(lastSave()["mod.figure.hidden"], true, "whose hiding is kept")
    -- A module's own switch for the piece turning it on brings it back and also lifts the HUD key's hiding.
    Hud.toggle(players[0])
    Hud.show(players[0], "mod.figure")
    check(Hud.frame(0, "mod.figure") ~= nil, "a piece shown while the HUD key had hidden all")
end)

test("a piece that declares a dock starts docked, reset restores it, and the player's separation is kept until then", function()
    Hud.piece("mod", "vitals", vitals({ resize = false }))
    Hud.piece("mod", "figure", figure({ dock = "mod.vitals|right" }))
    Hud.sync(players[0])
    local a, b = Hud.frame(0, "mod.vitals"), Hud.frame(0, "mod.figure")
    D.tick()
    check(at(b, 10 + 200 + 4, a.y), "docked from the start, flush on its right")
    local menu = rightClick(a)
    menu:select(D.option(menu, "Separate the panels"))
    eq(Hud.get(0, "mod.figure.dock"), "none", "separated")
    D.tick()
    check(at(b, 300, 20), "the figure is at its own home again")
    Hud.remove(0)
    Hud.sync(players[0])
    D.tick()
    check(at(Hud.frame(0, "mod.figure"), 300), "the separation outlives the frame")
    menu = rightClick(Hud.frame(0, "mod.vitals"))
    menu:select(D.option(menu, "Reset position"))
    D.tick()
    eq(Hud.get(0, "mod.figure.dock"), nil, "reset forgets the separation")
    check(at(Hud.frame(0, "mod.figure"), 214), "and the pair is docked again")
end)

test("each side of a piece takes one docked piece, and the docked group stays inside the screen by its tallest piece", function()
    Hud.piece("mod", "a", vitals({ resize = false }))
    Hud.piece("mod", "b", figure({ dock = "mod.a|right" }))
    Hud.piece("mod", "c", figure({ home = { 600, 20 } }))
    Hud.sync(players[0])
    local a, b, c = Hud.frame(0, "mod.a"), Hud.frame(0, "mod.b"), Hud.frame(0, "mod.c")
    D.tick()
    -- c is dropped beside a's right side too, where b already is.
    drag(c, 20, 10, 214 - 600 - 20 + 20, 0)
    eq(Hud.get(0, "mod.c.dock"), nil, "a's right side is taken: c does not dock there")
    -- A short screen: the taller partner (b is 200 + 23 high) sets how far down the pair may go.
    D.screen.height = 400
    Hud.set(0, "mod.a.x", 0.01)
    Hud.set(0, "mod.a.y", 0.99)
    Hud.remove(0)
    Hud.sync(players[0])
    Hud.piece("mod", "b", figure({ dock = "mod.a|right", size = { 100, 200 } }))
    a, b = Hud.frame(0, "mod.a"), Hud.frame(0, "mod.b")
    D.tick()
    D.tick()
    eq(b.height, 223, "the partner is taller")
    check(a.y + 223 <= 400 and b.y + b.height <= 400 and a.y == b.y, "the whole group is inside the screen: " .. a.y .. "," .. b.y)
end)

test("a piece homed to the bottom right keeps the edge it is held by when resized", function()
    Hud.piece("mod", "strip", vitals({ dock = false, home = { -100, -20 }, size = function(frame, character, w, h) return w or 200, h or 80 end }))
    Hud.sync(players[0])
    local frame = Hud.frame(0, "mod.strip")
    D.tick()
    check(at(frame, 1620), "at its home, 100 from the right edge")
    press(frame, frame.width - 5, frame.height - 5)
    moveBy(frame, 30, 0)
    D.tick()
    check(frame.width == 230 and at(frame, 1620), "wider by 30 to the right of the same left edge: " .. frame.x .. " " .. frame.width)
    release(frame)
end)

test("one piece's failing size, home or title is not hidden by a healthy piece, and it rests on its own", function()
    local Log = require "SecondNature/Core/Runtime/Log"
    Log.module("core")
    Hud.piece("mod", "good", vitals({ dock = false }))
    Hud.piece("mod", "bad", figure({ dock = false, size = function() error("size broke") end, title = function() error("title broke") end }))
    Hud.sync(players[0])
    for _ = 1, 10 do D.tick() end
    check(Log.resting("hud.mod.bad.size"), "the failing piece's size site rests (a shared site would have been reset by the good piece)")
    check(not Log.resting("hud.mod.good.size"), "the good piece is untouched")
    local faults = 0
    for _, line in ipairs(Log.module("core"):recent(200, "hud.mod.bad.size")) do
        if line:find(" guard.fault ", 1, true) then faults = faults + 1 end
    end
    eq(faults, 1, "logged once")
    eq(Hud.frame(0, "mod.good").width, 200, "and the healthy frame goes on")
end)

test("a hover tip is shown by the frame, kept away while it is pressed, and taken out with the frame, with the piece told", function()
    local told = {}
    Hud.piece("mod", "vitals", vitals({ tip = function(frame, character, x, y) return "tip " .. x end,
        close = function(frame, character) told[#told + 1] = character end }))
    Hud.sync(players[0])
    local frame = Hud.frame(0, "mod.vitals")
    D.tick()
    local before = #D.ui
    D.pointAt(frame, 60, 50)
    D.tick()
    check(frame.tip and frame.tip:isVisible(), "a tip is up over the frame")
    eq(frame.tip.description, "tip 60", "from what is under the pointer")
    eq(#D.ui, before + 1, "in the UI manager")
    press(frame, 60, 50)
    D.tick()
    check(not frame.tip:isVisible(), "pressed: no tip")
    release(frame)
    D.pointAt(frame, 60, 50)
    D.tick()
    check(frame.tip:isVisible(), "let go: the tip is back")
    getPlayerContextMenu(0):setVisible(true)
    D.tick()
    check(not frame.tip:isVisible(), "a menu is open: no tip")
    getPlayerContextMenu(0):setVisible(false)
    D.mouse.x, D.mouse.y = 5000, 5000
    D.tick()
    check(not frame.tip:isVisible(), "pointed away: no tip")
    D.pointAt(frame, 60, 50)
    D.tick()
    local tip = frame.tip
    Hud.remove(0)
    eq(#told, 1, "the piece is told its frame is going")
    eq(told[1], players[0], "with the survivor")
    check(frame.tip == nil, "the frame let go of its tip")
    for _, jo in ipairs(D.ui) do check(jo ~= tip.javaObject, "and the tip is not left in the UI manager") end
end)

test("a switched-off module's pieces draw nothing, and come back when it is on", function()
    local Hooks = require "SecondNature/Core/Runtime/Hooks"
    Hud.piece("mod", "vitals", vitals())
    Hud.piece("core", "own", figure())
    Hud.sync(players[0])
    eq(#Hud.frames(0), 2, "both up")
    Hooks.off("mod")
    Hud.syncAll()
    check(Hud.frame(0, "mod.vitals") == nil and Hud.frame(0, "core.own") ~= nil, "the module's piece is gone, another module's stays")
    Hooks.enable("mod")
    Hud.syncAll()
    check(Hud.frame(0, "mod.vitals") ~= nil, "back")
end)

test("a new survivor in the slot, and a new world, read their settings afresh", function()
    persistence({ [0] = { lock = true } })
    Hud.piece("mod", "vitals", vitals())
    Hud.sync(players[0])
    eq(Hud.get(0, "lock"), true, "loaded")
    eq(#loads, 1, "once")
    players[0] = survivor(0)
    Hud.sync(players[0])
    eq(#loads, 2, "another survivor in the slot: loaded again")
    Hud.install()
    events.fire("OnGameStart")
    Hud.get(0, "lock")
    eq(#loads, 3, "a new world: loaded again")
end)

test("the per-frame handlers of Hud and Marker keep running after failures", function()
    local Marker = require "SecondNature/Core/UI/Marker"
    Hud.install()
    Marker.install()
    Hud.piece("mod", "vitals", vitals())
    Hud.remove(0)
    local real = getSpecificPlayer
    function getSpecificPlayer() error("the game is not ready") end
    for _ = 1, 12 do
        clock.ms = clock.ms + 300
        events.fire("OnTick")
    end
    getSpecificPlayer = real
    clock.ms = clock.ms + 300
    events.fire("OnTick")
    check(Hud.frame(0, "mod.vitals") ~= nil, "the next tick after twelve failures still works: the handler never rested")
end)

-- A caller that gave persistence is told so, for a module that gives it only when nobody has (Hud.configured).
S.eq(Hud.configured, true, "configure marks the frame as configured")

S.pass(passed .. " hud cases")
