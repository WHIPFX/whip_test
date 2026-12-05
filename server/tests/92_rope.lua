-- ============================================
-- Rope benchmark and Rope logic — whip_rope's three rope engines, Classic, Verlet and XPBD, in the real game
-- ============================================
--
-- Two modules, each its own card on /test (shared/sections.lua):
--   Rope benchmark (/test ropebench)  the cars on the ground below, and what each engine costs: rope_results.json
--   Rope logic     (/test ropelogic)  up in the air (below): a player hanging under a chopper, hovering and flying,
--                                     and a rope between two falling cars caught by another: rope_logic_results.json
--
-- Every scenario runs three times at the test field, once in each engine (whip_rope's Physics.Solver, changed on its
-- settings page as an admin changes it, and put back after): two cars nose to tail, a rope from the front one's tail
-- to the back one's nose, made with whip_rope's CreateRope; the tester at the wheel of the front one, throttle held,
-- or standing aside. The tester's game reads the rope every frame (whip_rope's GetRopeState) and times whip_rope with
-- whip_core's /whipcost sections (client/rope_kit.lua).
--
-- Classic is main's rope (whip_rope 1.0.2's own code); Verlet, the same kind of rope changed since, is measured and
-- shown beside the other two, not checked.
-- CLASSIC IS A REFERENCE, NOT THE TRUTH: it is a tuned model, and has faults of its own (a strong car stretches its
-- rope to more than twice its length). The checks ask XPBD to do what Classic does where Classic is right (come to
-- rest, leave a slack rope's car alone, tow a car, stretch under a snag, cost no more than half as much again), and
-- every run with a rope for what real physics rules out (sane): one end pulled harder than the other, a pull past the
-- rope's ceiling, a car thrown back further than Classic throws it, a rope stretched further than Classic's, nodes
-- flying about, a car spun by the rope, a braked truck dragged that Classic cannot move. Every number of every run
-- goes into rope_results.json in this resource's folder, and a table into the server console.
--
-- UP IN THE AIR, over the field: the tester hanging off a rope under a chopper, hovering and then flying ahead faster
-- and faster (does the ragdoll hold on, and together? the speed it comes apart at, in each engine); and a rope between
-- two cars held up 100 m above the field, dropped across a rope stretched between two points in the air (needs whip_rope's
-- Other ropes and Ropes take each other's weight on: skipped when either is off). The tester is put back on the field
-- after each, whatever happened.
--
-- Needs whip_rope with its GetRopeState export (and HangOnRope for the hangs), whip_core's settings page (a permanent
-- admin), and room at the field.

-- whip_rope's three engines: Classic (main's rope, exactly: the reference), Verlet (the same kind of rope, changed
-- since), XPBD (experimental). The checks hold XPBD to Classic; Verlet is measured and shown beside them.
local ENGINES = { 'classic', 'verlet', 'xpbd' }
local WEAK, STRONG, TRUCK = 'asea', 'sultan', 'benson'
local HELI = 'maverick'
local RESULTS_FILE = 'rope_results.json'           -- the benchmark's numbers
local LOGIC_RESULTS_FILE = 'rope_logic_results.json'   -- the logic's
local HANG_HEIGHT = 120.0     -- m over the field the chopper hovers (nothing at the airport reaches it)
local CATCH_HEIGHT = 100.0    -- m over the field the stretched rope is
local HELI_BELLY = -1.0       -- m: the rope's tie under the chopper, from its middle

-- Each step waits for what it made to be there (on the server, then on the tester's game: a car the server has just
-- made reaches the tester's game a moment later; one asked for straight away is not there yet), then 200 ms more. The
-- waits end as soon as the thing is there, so a run is never slower than the game.
local PAUSE_MS = 200          -- after a step, before the next
local SETTLE_CARS_MS = 200    -- new cars on the tester's game: onto their wheels before the rope is tied
local AFTER_RUN_MS = 200      -- the rope and cars taken away: gone everywhere before the next run

--- The scenarios, in the order run. gap: from the front car's tail to the back car's nose (m); length: the rope's.
local SCENARIOS = {
    -- (Watched once settled: a rope laid out slides into place along the ground for about 10 s, then lies still)
    rest = { label = 'Two parked cars, a slack rope', front = WEAK, back = WEAK, gap = 4.0, length = 6.0,
             settle = 12, seconds = 6 },
    still = { label = 'Two frozen cars, a slack rope (the rope alone)', front = WEAK, back = WEAK, gap = 4.0,
              length = 6.0, settle = 12, seconds = 6, freezeFront = true, freezeBack = true },
    taut = { label = 'Two parked cars, the rope 15% past its length', front = WEAK, back = WEAK, gap = 6.9,
             length = 6.0, settle = 0.5, seconds = 10 },
    slack = { label = 'A weak car driving off with 13 m of slack', front = WEAK, back = WEAK, gap = 1.0, length = 14.0,
              settle = 2, seconds = 2.5, drive = true },
    towcar = { label = 'A weak car towing a parked car', front = WEAK, back = WEAK, gap = 4.0, length = 6.0, settle = 2,
               seconds = 7, drive = true },
    tow = { label = 'A weak car pulling a parked Benson (GTA holds it on its brakes)', front = WEAK, back = TRUCK,
            gap = 4.0, length = 6.0, settle = 2, seconds = 7, drive = true },
    snag = { label = 'A weak car against a snagged Benson', front = WEAK, back = TRUCK, gap = 4.0, length = 6.0,
             settle = 2, seconds = 5, drive = true, freezeBack = true },
    strong = { label = 'A strong AWD car pulling a parked Benson', front = STRONG, back = TRUCK, gap = 4.0, length = 6.0,
               settle = 2, seconds = 7, drive = true },
    -- Up in the air (kind): an 8 m rope under the chopper, the tester hanging two nodes above its end
    hover = { kind = 'hang', label = 'A player hanging under a hovering chopper', heli = HELI, length = 8.0, settle = 2,
              seconds = 6 },
    flying = { kind = 'hang', label = 'A player hanging under a chopper speeding up to 50 m/s', heli = HELI, length = 8.0,
               settle = 2, move = { top = 50.0, ramp = 20.0, hold = 4.0 } },
    -- A 10 m rope between two points 10.4 m apart (4% stretched: straight, a little taut), and across it, 4 m above, a
    -- 10 m rope from one car's nose to the other's, the cars 13 m apart facing each other
    catch = { kind = 'catch', label = 'A rope between two falling cars, caught by a rope stretched 100 m up', car = WEAK,
              span = 10.4, length = 10.0, cross = 10.0, carsApart = 13.0, above = 4.0, settle = 2, seconds = 10, depth = 20.0 },
    -- A car let go in the air and pushed up each frame by what gravity takes from it, each way of pushing in turn
    push = { kind = 'push', label = 'How much of a push a car in the air feels, by way of pushing (100%: it hangs where it is)',
             car = WEAK },
    -- A 5 m rope from a point 100 m up to a car's roof, the car held 0.5 m under where the rope is straight, let go
    hangcar = { kind = 'hangcar', label = 'A car hanging from a rope tied to a point in the air: does it feel the rope\'s pull?',
                car = WEAK, length = 5.0, slack = 0.5, roof = 0.8, settle = 2, seconds = 8 },
}
-- Rope benchmark: the cars on the ground (and what each engine costs). Rope logic: up in the air.
local ORDER = { 'rest', 'still', 'taut', 'slack', 'towcar', 'tow', 'snag', 'strong' }
local LOGIC_ORDER = { 'hover', 'flying', 'push', 'hangcar', 'catch' }

-- A glitch, as the checks read one (sane): XPBD's run of a scenario against Classic's
local MOST_STRETCH = 0.6      -- past its hard stop (35%) a car hitting it fast runs on a little: never this far
                              -- (unless Classic's own goes further: GTA's tyres can out-pull either rope's ceiling)
local MAX_ACCELERATION, BASE_KG = 20.0, 1500.0   -- whip_rope's Xpbd.MaxAcceleration default: the rope's ceiling
local PULL_GAP = 1.0          -- N: both ends pulled as hard (one pull for the rope)
local BACK_MORE = 1.0         -- m: a car thrown back no further than under Classic, give or take this
local NODE_SHARE, NODE_MORE = 1.5, 2.0      -- its fastest node no faster than Classic's this much and this many m/s
local SPIN_MORE = 0.5         -- rad/s: no car turned faster than under Classic by more than this

-- [scenario][engine or 'none'] = what the run measured
local runs = {}

-- ============================================
-- Helpers
-- ============================================

--- A whip_rope setting as the settings panel has it (value, saved, default), or nil.
local function ropeSetting(source, path)
    local answered, res = ClientCallback(source, 'whip_core:settings:panel', 12000)
    local data = answered and res and res[1]
    if type(data) ~= 'table' then return nil, res and res[2] end
    for _, page in ipairs(data.pages or {}) do
        if page.owner == 'whip_rope' then
            for _, g in ipairs(page.groups or {}) do
                for _, it in ipairs(g.settings or {}) do
                    if it.path == path then return it end
                end
            end
        end
    end
    return nil, 'whip_rope has no setting ' .. path
end

--- Change a whip_rope setting as an admin does on the page (one change: { path, value } or { path, reset = true }).
local function setRope(source, change)
    change.owner = 'whip_rope'
    local answered, res = ClientCallback(source, 'whip_core:settings:apply', 12000, { change })
    return answered and res and res[1] ~= false and res[1] ~= nil, res and res[2]
end

--- The tester standing aside, `side` metres right of where the cars go, facing them.
local function standAside(source, side)
    local at = DK.at(14, side or 12)
    at.heading = (DK.FIELD.heading + 90.0) % 360.0
    DK.teleport(source, at)
end

local function round(v, places)
    if type(v) ~= 'number' then return v end
    local k = 10 ^ (places or 2)
    return math.floor(v * k + 0.5) / k
end

--- One run of `id` in `engine` (nil: no rope at all, the cars alone): what the tester's game measured.
local function run(source, ctx, id, engine)
    local sc = SCENARIOS[id]
    if engine then
        local ok, why = setRope(source, { path = 'Physics.Solver', value = engine })
        assertTrue(ok, ('whip_rope set to %s (%s)'):format(engine, tostring(why)))
        Wait(PAUSE_MS)
    end
    standAside(source)
    Wait(PAUSE_MS)

    local lay, came = DK.ask(source, 'ropeLayout', { front = sc.front, back = sc.back, gap = sc.gap, at = DK.at(20, 0) }, 20000)
    assertTrue(came and type(lay) == 'table' and not lay.error, 'the cars laid out (' .. tostring(lay and lay.error) .. ')')

    ctx.serial = (ctx.serial or 0) + 1
    local made = {}
    for _, which in ipairs({ 'front', 'back' }) do
        local vid, err = exports.whip_core:SpawnTempVehicle(sc[which], lay[which], {
            locked = false, keyInIgnition = true, idleDespawn = false, plate = ('WTR%03d%s'):format(ctx.serial % 1000, which == 'front' and 'F' or 'B'),
        })
        assertOk(vid, err, 'SpawnTempVehicle ' .. sc[which])
        ctx.temps[#ctx.temps + 1] = vid
        local net = waitFor(function()
            local v = exports.whip_core:GetVehicle(vid)
            local e = v and v.entity
            if not e or e == 0 then return nil end
            local n = NetworkGetNetworkIdFromEntity(e)
            return n and n ~= 0 and n or nil
        end, 10000)
        assertTrue(net ~= nil, 'the ' .. which .. ' car is in the world')
        made[which] = { id = vid, net = net }
        Wait(PAUSE_MS)
    end

    -- Both cars on the tester's game, then a moment for them to come down onto their wheels
    for _, which in ipairs({ 'front', 'back' }) do
        local seen = DK.until_(source, { net = made[which].net }, function() return true end, 20000)
        assertTrue(seen ~= nil, ('the %s car (%s) reached the tester\'s game'):format(which, sc[which]))
    end
    Wait(SETTLE_CARS_MS)

    local ropeId = nil
    if engine then
        local why
        ropeId, why = exports.whip_rope:CreateRope({
            origin = { type = 'vehicle', netId = made.front.net, edge = 'back' },
            tail = { type = 'vehicle', netId = made.back.net, edge = 'front' },
            length = sc.length, player = source, kind = 'whip_test', locked = true,
        })
        assertOk(ropeId, why, 'CreateRope')
        ctx.ropes[#ctx.ropes + 1] = ropeId
        Wait(PAUSE_MS)
    end

    local m, answered = DK.ask(source, 'ropeRun', {
        rope = ropeId, front = made.front.net, back = made.back.net, engine = engine, drive = sc.drive,
        freezeBack = sc.freezeBack, freezeFront = sc.freezeFront, settle = sc.settle, seconds = sc.seconds,
    }, math.floor((sc.settle + sc.seconds + 60) * 1000))

    -- Taken away again, whatever the run said, a step at a time
    Wait(PAUSE_MS)
    if ropeId then
        exports.whip_rope:RemoveRope(ropeId)
        Wait(PAUSE_MS)
    end
    if GetVehiclePedIsIn(GetPlayerPed(source), false) ~= 0 then
        ClientLeaveVehicle(source)
        Wait(PAUSE_MS)
    end
    for _, which in ipairs({ 'front', 'back' }) do exports.whip_core:DespawnVehicle(made[which].id) end
    Wait(AFTER_RUN_MS)

    assertTrue(answered and type(m) == 'table', 'the tester\'s game ran it')
    assertTrue(not m.error, tostring(m.error))
    m.scenario, m.label, m.engineAsked = id, sc.label, engine or 'none'
    runs[id] = runs[id] or {}
    runs[id][engine or 'none'] = m
    if engine then
        assertEqual(m.engine, engine, 'the rope ran in ' .. engine)
        assertTrue(m.owned and m.owned.front and m.owned.back,
            'the tester\'s game owned both cars (whip_rope pulls only what its game moves)')
    end
    if sc.drive then assertTrue(m.engineOn, 'the front car\'s engine ran') end
    return m
end

--- Every engine on one scenario: classic, verlet, xpbd. Answers Classic's and XPBD's (Verlet's is kept in runs and shown).
local function both(source, ctx, id)
    local c = run(source, ctx, id, 'classic')
    run(source, ctx, id, 'verlet')
    return c, run(source, ctx, id, 'xpbd')
end

--- A temporary vehicle of `model` at `at` (x, y, z, heading), on the server and then on the tester's game: its
--- vehicleId and netId.
local function vehicleAt(source, ctx, model, at, tag)
    ctx.serial = (ctx.serial or 0) + 1
    local vid, err = exports.whip_core:SpawnTempVehicle(model, at, {
        locked = false, keyInIgnition = true, idleDespawn = false, plate = ('WTR%03d%s'):format(ctx.serial % 1000, tag),
    })
    assertOk(vid, err, 'SpawnTempVehicle ' .. model)
    ctx.temps[#ctx.temps + 1] = vid
    local net = waitFor(function()
        local v = exports.whip_core:GetVehicle(vid)
        local e = v and v.entity
        if not e or e == 0 then return nil end
        local n = NetworkGetNetworkIdFromEntity(e)
        return n and n ~= 0 and n or nil
    end, 10000)
    assertTrue(net ~= nil, 'the ' .. model .. ' is in the world')
    local seen = DK.until_(source, { net = net }, function() return true end, 20000)
    assertTrue(seen ~= nil, ('the %s reached the tester\'s game'):format(model))
    return vid, net
end

--- Where the tester is put down after a run up in the air: aside on the field, facing it.
local function homeSpot()
    local at = DK.at(14, 12)
    at.heading = (DK.FIELD.heading + 90.0) % 360.0
    return at
end

--- One hang (hover or flying) in `engine`: the chopper over the field, a rope under it, the tester on it.
local function runHang(source, ctx, id, engine)
    local sc = SCENARIOS[id]
    local ok, why = setRope(source, { path = 'Physics.Solver', value = engine })
    assertTrue(ok, ('whip_rope set to %s (%s)'):format(engine, tostring(why)))
    Wait(PAUSE_MS)
    standAside(source)
    Wait(PAUSE_MS)

    local at = DK.at(30, 0)
    at.z = DK.FIELD.z + HANG_HEIGHT
    local vid, net = vehicleAt(source, ctx, sc.heli, at, 'H')
    Wait(PAUSE_MS)
    local ropeId, rwhy = exports.whip_rope:CreateRope({
        origin = { type = 'vehicle', netId = net, offset = { x = 0.0, y = 0.0, z = HELI_BELLY } },
        tail = { type = 'free' },
        length = sc.length, player = source, kind = 'whip_test', take = false,
    })
    assertOk(ropeId, rwhy, 'CreateRope')
    ctx.ropes[#ctx.ropes + 1] = ropeId
    Wait(PAUSE_MS)

    local total = sc.move and (sc.move.ramp + sc.move.hold) or sc.seconds
    local m, answered = DK.ask(source, 'ropeHang', {
        rope = ropeId, heli = net, at = at, engine = engine, settle = sc.settle, seconds = sc.seconds, move = sc.move,
        home = homeSpot(),
    }, math.floor((sc.settle + total + 60) * 1000))

    Wait(PAUSE_MS)
    exports.whip_rope:RemoveRope(ropeId)
    Wait(PAUSE_MS)
    exports.whip_core:DespawnVehicle(vid)
    Wait(AFTER_RUN_MS)

    assertTrue(answered and type(m) == 'table', 'the tester\'s game ran it')
    assertTrue(not m.error, tostring(m.error))
    m.scenario, m.label, m.engineAsked = id, sc.label, engine
    runs[id] = runs[id] or {}
    runs[id][engine] = m
    assertEqual(m.engine, engine, 'the rope ran in ' .. engine)
    return m
end

--- The catch in `engine`: the stretched rope and the two cars 100 m over the field, the cars let go.
local function runCatch(source, ctx, id, engine)
    local sc = SCENARIOS[id]
    local ok, why = setRope(source, { path = 'Physics.Solver', value = engine })
    assertTrue(ok, ('whip_rope set to %s (%s)'):format(engine, tostring(why)))
    Wait(PAUSE_MS)
    standAside(source)
    Wait(PAUSE_MS)

    local h = DK.FIELD.heading
    local r = math.rad(h)
    local fx, fy = -math.sin(r), math.cos(r)   -- along the field: the stretched rope
    local rx, ry = fy, -fx                     -- across it: the cars' rope
    local mid = DK.at(30, 0)
    local z = DK.FIELD.z + CATCH_HEIGHT
    local half, side = sc.span / 2, sc.carsApart / 2
    local p1 = { x = mid.x - fx * half, y = mid.y - fy * half, z = z }
    local p2 = { x = mid.x + fx * half, y = mid.y + fy * half, z = z }
    -- Each car on its side of the stretched rope, facing it (heading - 90 faces across to the right)
    local at1 = { x = mid.x - rx * side, y = mid.y - ry * side, z = z + sc.above, heading = (h - 90.0) % 360.0 }
    local at2 = { x = mid.x + rx * side, y = mid.y + ry * side, z = z + sc.above, heading = (h + 90.0) % 360.0 }
    -- The still camera: 25 m out on the diagonal between the two ropes (both cars and the crossing in sight, neither
    -- car behind the other), a little above, looking down at where the cars hang; the tester held 3 m under it
    local cam = { x = mid.x - (fx + rx) * 18.0, y = mid.y - (fy + ry) * 18.0, z = z + 3.0, tx = mid.x, ty = mid.y,
                  tz = z - 4.0, fov = 50.0 }
    local view = { x = cam.x, y = cam.y, z = cam.z - 3.0, heading = (h - 45.0) % 360.0 }

    local vid1, net1 = vehicleAt(source, ctx, sc.car, at1, 'L')
    Wait(PAUSE_MS)
    local vid2, net2 = vehicleAt(source, ctx, sc.car, at2, 'R')
    Wait(PAUSE_MS)
    -- Both cars held where they go before either rope is made (made in the air, they fall from the moment they are)
    local held, heldCame = DK.ask(source, 'ropeHoldCars', { cars = { net1, net2 }, at = { at1, at2 }, view = view, cam = cam,
        home = homeSpot() }, 40000)
    if not (heldCame and type(held) == 'table' and not held.error) then
        exports.whip_core:DespawnVehicle(vid1)
        exports.whip_core:DespawnVehicle(vid2)
        assertTrue(false, 'the tester\'s game held both cars up (' .. tostring(held and held.error) .. ')')
    end
    local lower, lwhy = exports.whip_rope:CreateRope({
        origin = { type = 'fixed', pos = p1 }, tail = { type = 'fixed', pos = p2 },
        length = sc.length, player = source, kind = 'whip_test', locked = true,
    })
    assertOk(lower, lwhy, 'CreateRope (the stretched one)')
    ctx.ropes[#ctx.ropes + 1] = lower
    Wait(PAUSE_MS)
    local upper, uwhy = exports.whip_rope:CreateRope({
        origin = { type = 'vehicle', netId = net1, edge = 'front' }, tail = { type = 'vehicle', netId = net2, edge = 'front' },
        length = sc.cross, player = source, kind = 'whip_test', locked = true,
    })
    assertOk(upper, uwhy, 'CreateRope (the cars\' one)')
    ctx.ropes[#ctx.ropes + 1] = upper
    Wait(PAUSE_MS)

    local m, answered = DK.ask(source, 'ropeCatch', {
        lower = lower, upper = upper, cars = { net1, net2 }, at = { at1, at2 }, view = view, cam = cam, lowerZ = z,
        engine = engine, settle = sc.settle, seconds = sc.seconds, home = homeSpot(),
    }, math.floor((sc.settle + sc.seconds + 60) * 1000))

    Wait(PAUSE_MS)
    exports.whip_rope:RemoveRope(upper)
    exports.whip_rope:RemoveRope(lower)
    Wait(PAUSE_MS)
    exports.whip_core:DespawnVehicle(vid1)
    exports.whip_core:DespawnVehicle(vid2)
    Wait(AFTER_RUN_MS)

    assertTrue(answered and type(m) == 'table', 'the tester\'s game ran it')
    assertTrue(not m.error, tostring(m.error))
    m.scenario, m.label, m.engineAsked = id, sc.label, engine
    runs[id] = runs[id] or {}
    runs[id][engine] = m
    assertEqual(m.engine, engine, 'the ropes ran in ' .. engine)
    assertTrue(m.owned and m.owned.one and m.owned.two,
        'the tester\'s game owned both cars (whip_rope pulls only what its game moves)')
    return m
end

--- The push test: a car held 100 m over the field, let go and pushed each way in turn (client/rope_kit.lua
--- ropePushTest). No rope: the same in both engines, run once.
local function runPushTest(source, ctx, id)
    local sc = SCENARIOS[id]
    standAside(source)
    Wait(PAUSE_MS)
    local h = DK.FIELD.heading
    local at = DK.at(30, 0)
    at.z, at.heading = DK.FIELD.z + CATCH_HEIGHT, h
    local side = DK.at(30, -15)
    local cam = { x = side.x, y = side.y, z = at.z, tx = at.x, ty = at.y, tz = at.z - 2.0, fov = 50.0 }
    local view = { x = cam.x, y = cam.y, z = cam.z - 3.0, heading = (h - 90.0) % 360.0 }
    local vid, net = vehicleAt(source, ctx, sc.car, at, 'P')
    Wait(PAUSE_MS)
    local m, answered = DK.ask(source, 'ropePushTest', { car = net, at = at, view = view, cam = cam, home = homeSpot() }, 90000)
    Wait(PAUSE_MS)
    exports.whip_core:DespawnVehicle(vid)
    Wait(AFTER_RUN_MS)
    assertTrue(answered and type(m) == 'table', 'the tester\'s game ran it')
    assertTrue(not m.error, tostring(m.error))
    runs[id] = { all = m }
    return m
end

--- The hanging car in `engine`: a rope from a point 100 m over the field to a car held under it, the car let go. Kept
--- as runs[id][key or engine].
local function runHangCar(source, ctx, id, engine, key)
    local sc = SCENARIOS[id]
    local ok, why = setRope(source, { path = 'Physics.Solver', value = engine })
    assertTrue(ok, ('whip_rope set to %s (%s)'):format(engine, tostring(why)))
    Wait(PAUSE_MS)
    standAside(source)
    Wait(PAUSE_MS)

    local h = DK.FIELD.heading
    local top = DK.at(30, 0)
    top.z = DK.FIELD.z + CATCH_HEIGHT
    local at = { x = top.x, y = top.y, z = top.z - sc.length - sc.roof + sc.slack, heading = h }
    -- The camera 15 m off to the side, level with where the car hangs, following it once it is let go
    local side = DK.at(30, -15)
    local cam = { x = side.x, y = side.y, z = at.z, tx = at.x, ty = at.y, tz = at.z, fov = 50.0 }
    local view = { x = cam.x, y = cam.y, z = cam.z - 3.0, heading = (h - 90.0) % 360.0 }

    local vid, net = vehicleAt(source, ctx, sc.car, at, 'C')
    Wait(PAUSE_MS)
    local held, heldCame = DK.ask(source, 'ropeHoldCars', { cars = { net }, at = { at }, view = view, cam = cam,
        home = homeSpot() }, 40000)
    if not (heldCame and type(held) == 'table' and not held.error) then
        exports.whip_core:DespawnVehicle(vid)
        assertTrue(false, 'the tester\'s game held the car up (' .. tostring(held and held.error) .. ')')
    end
    local ropeId, rwhy = exports.whip_rope:CreateRope({
        origin = { type = 'fixed', pos = { x = top.x, y = top.y, z = top.z } },
        tail = { type = 'vehicle', netId = net, offset = { x = 0.0, y = 0.0, z = sc.roof } },
        length = sc.length, player = source, kind = 'whip_test', locked = true,
    })
    assertOk(ropeId, rwhy, 'CreateRope')
    ctx.ropes[#ctx.ropes + 1] = ropeId
    Wait(PAUSE_MS)

    local m, answered = DK.ask(source, 'ropeHangCar', {
        rope = ropeId, car = net, at = at, view = view, cam = cam, topZ = top.z, engine = engine,
        settle = sc.settle, seconds = sc.seconds, home = homeSpot(),
    }, math.floor((sc.settle + sc.seconds + 60) * 1000))

    Wait(PAUSE_MS)
    exports.whip_rope:RemoveRope(ropeId)
    Wait(PAUSE_MS)
    exports.whip_core:DespawnVehicle(vid)
    Wait(AFTER_RUN_MS)

    assertTrue(answered and type(m) == 'table', 'the tester\'s game ran it')
    assertTrue(not m.error, tostring(m.error))
    m.scenario, m.label, m.engineAsked = id, sc.label, engine
    runs[id] = runs[id] or {}
    runs[id][key or engine] = m
    assertEqual(m.engine, engine, 'the rope ran in ' .. engine)
    return m
end

--- Is a whip_rope on/off setting on here? (nil and why when it cannot be read)
local function ropeOn(source, path)
    local item, why = ropeSetting(source, path)
    if not item then return nil, why end
    return item.value == true or item.value == 'true' or item.value == 1
end

--- A whip_rope setting its settings page does not have, as its config.lua sets it, or nil.
local function ropeConfig(path)
    local text = LoadResourceFile('whip_rope', 'config.lua')
    local env = setmetatable({}, { __index = _G })
    local chunk = text and load(text, '@whip_rope/config.lua', 't', env)
    if not chunk or not pcall(chunk) then return nil end
    local t = rawget(env, 'Config')
    for part in path:gmatch('[^%.]+') do
        if type(t) ~= 'table' then return nil end
        t = t[part]
    end
    return t
end

local function line(m)
    if type(m) ~= 'table' then return 'no run' end
    return ('front %5.2f m  back %5.2f m  stretch max %5.1f%%  pull max %7.0f N mean %6.0f N  node %5.2f m/s (max %5.2f)  spin %4.2f rad/s  at rest %3.0f%%  rope %s us/frame'):format(
        m.frontMoved or 0, m.backMoved or 0, (m.stretchMax or 0) * 100, m.pullMax or 0, m.pullMean or 0,
        m.nodeSpeedMean or 0, m.nodeSpeedMax or 0, m.frontSpinMax or 0, (m.restShare or 0) * 100,
        m.costUs and ('%.0f'):format(m.costUs) or '-')
end

--- What every run with a rope is checked for: XPBD (x) against Classic (c) on the same, nothing a glitch shows.
local function sane(c, x)
    assertTrue((x.pullGapMax or 0) <= PULL_GAP,
        ('XPBD pulls both ends as hard: they were %.0f N apart at most'):format(x.pullGapMax or 0))
    local lighter = math.min(x.masses and tonumber(x.masses.origin) or BASE_KG, x.masses and tonumber(x.masses.tail) or BASE_KG)
    local ceiling = MAX_ACCELERATION * math.max(BASE_KG, lighter)
    assertTrue((x.pullMax or 0) <= ceiling + 1.0,
        ('XPBD pulls within the rope\'s ceiling: %.0f N at most, the ceiling %.0f N (Classic %.0f N)'):format(x.pullMax or 0,
            ceiling, c.pullMax or 0))
    assertTrue((x.frontBack or 0) <= (c.frontBack or 0) + BACK_MORE,
        ('the car is never thrown back: pulled back %.2f m at most, Classic %.2f m'):format(x.frontBack or 0, c.frontBack or 0))
    assertTrue(x.stretchMax <= math.max(MOST_STRETCH, c.stretchMax),
        ('XPBD\'s rope stays near its hard stop: stretched %.0f%% at most (Classic %.0f%%)'):format(x.stretchMax * 100, c.stretchMax * 100))
    assertTrue(x.nodeSpeedMax <= c.nodeSpeedMax * NODE_SHARE + NODE_MORE,
        ('XPBD\'s rope no wilder than Classic\'s: its fastest node %.1f m/s, Classic %.1f m/s'):format(x.nodeSpeedMax, c.nodeSpeedMax))
    assertTrue((x.frontSpinMax or 0) <= (c.frontSpinMax or 0) + SPIN_MORE and (x.backSpinMax or 0) <= (c.backSpinMax or 0) + SPIN_MORE,
        ('no car spun by the rope: %.2f / %.2f rad/s, Classic %.2f / %.2f'):format(x.frontSpinMax or 0, x.backSpinMax or 0,
            c.frontSpinMax or 0, c.backSpinMax or 0))
end

--- Why a run's rope was not resting: its reasons by share of the frames, most first, and what last woke it.
local function restLine(m)
    if type(m.restWhy) ~= 'table' then return '' end
    local list = {}
    for why, share in pairs(m.restWhy) do list[#list + 1] = { why, share } end
    table.sort(list, function(a, b) return a[2] > b[2] end)
    local parts = {}
    for i = 1, math.min(3, #list) do parts[i] = ('%s %.0f%%'):format(list[i][1], list[i][2] * 100) end
    local woke = m.wokeWhy and ('; woken %d times, last: %s'):format(m.wokeCount or 0, m.wokeWhy) or ''
    return table.concat(parts, ', ') .. woke
end

local function say(id)
    print(('[whip_test] rope: %s'):format(SCENARIOS[id].label))
    for _, key in ipairs({ 'none', 'classic', 'verlet', 'xpbd' }) do
        local m = runs[id] and runs[id][key]
        if m then
            print(('[whip_test]   %-7s %s'):format(key, line(m)))
            if key ~= 'none' then print(('[whip_test]           rest: %s'):format(restLine(m))) end
        end
    end
end

--- Where a hang's body came apart, or that it never did.
local function messLine(m)
    if type(m.messAt) == 'table' then
        local a = m.messAt
        return ('came apart at %.1f m/s, %.1f s in: %s (hand %.2f m off the rope, pelvis %.2f m and feet %.2f m from the hand)'):format(
            a.speed or 0, a.t or 0, tostring(a.why), a.tie or 0, a.pelvis or 0, a.foot or 0)
    end
    if type(m.letGoAt) == 'table' then
        return ('off the rope at %.1f m/s, %.1f s in'):format(m.letGoAt.speed or 0, m.letGoAt.t or 0)
    end
    -- Brief slips (the hand off and straight back, under a quarter second): said, not a failure
    if (m.slipCount or 0) > 0 and type(m.slips) == 'table' then
        local longest = nil
        for _, s in ipairs(m.slips) do
            if not longest or (s.seconds or 0) > (longest.seconds or 0) then longest = s end
        end
        return ('held together (%d brief slip%s, the longest %.2f s at %.0f m/s: %s)'):format(m.slipCount,
            m.slipCount == 1 and '' or 's', longest and longest.seconds or 0, longest and longest.speed or 0,
            longest and tostring(longest.why) or '?')
    end
    return 'held together'
end

local function sayHang(id)
    print(('[whip_test] rope: %s'):format(SCENARIOS[id].label))
    for _, key in ipairs(ENGINES) do
        local m = runs[id] and runs[id][key]
        if m then
            print(('[whip_test]   %-7s top %4.1f m/s  hand off the rope %4.2f m (mean %4.2f)  hand to pelvis %4.2f m  to feet %4.2f m  body vs chopper %5.1f m/s  ragdoll ended %d, tie broke %d  rope stretch %5.1f%%  node %5.2f m/s  rope %s us/frame'):format(
                key, m.speedMax or 0, m.tieMax or 0, m.tieMean or 0, m.pelvisMax or 0, m.footMax or 0, m.relMax or 0,
                m.rearmed or 0, m.retied or 0, (m.stretchMax or 0) * 100, m.nodeSpeedMax or 0,
                m.costUs and ('%.0f'):format(m.costUs) or '-'))
            print(('[whip_test]           %s%s'):format(messLine(m), m.ownBody and (' (ragdoll, point: ' .. tostring(m.point) .. ')')
                or ' (hanging by the animation: no ragdoll)'))
            -- The flying one, band by band of the chopper's speed: the worst of the hand, the body, its speed
            if SCENARIOS[id].move and type(m.bands) == 'table' then
                local keys = {}
                for k in pairs(m.bands) do keys[#keys + 1] = tonumber(k) end
                table.sort(keys)
                local parts = {}
                for _, k in ipairs(keys) do
                    local b = m.bands[tostring(k)] or m.bands[('%.1f'):format(k)]
                    if b then parts[#parts + 1] = ('%d+: %.2f/%.2f/%.2f m %.0f m/s%s'):format(k, b.tie, b.pelvis, b.foot, b.rel,
                        (b.mess or 0) > 0 and ' MESS' or '') end
                end
                print(('[whip_test]           by speed (hand off rope / to pelvis / to feet, body vs chopper): %s'):format(table.concat(parts, ', ')))
            end
        end
    end
end

local function sayCatch(id)
    print(('[whip_test] rope: %s'):format(SCENARIOS[id].label))
    for _, key in ipairs(ENGINES) do
        local m = runs[id] and runs[id][key]
        if m then
            print(('[whip_test]   %-7s %s: on the rope from %s s%s, falling no more from %s s; cars %.1f / %.1f m under it (lowest %.1f m), %.2f m apart, %.1f m/s at the end; stretch %.0f%% / %.0f%% (stretched / cars\'), pull %.0f N, node %.1f m/s, car spin %.1f rad/s, rope %s us/frame'):format(
                key, m.caught and 'CAUGHT' or 'FELL', tostring(m.onAt), m.offAt and (', off it at ' .. tostring(m.offAt) .. ' s') or '',
                tostring(m.stoppedAt), m.below1 or 0, m.below2 or 0, m.lowestBelow or 0, m.apart or 0, m.speedEnd or 0,
                (m.lowerStretchMax or 0) * 100, (m.upperStretchMax or 0) * 100, m.pullMax or 0, m.nodeSpeedMax or 0,
                m.spinMax or 0, m.costUs and ('%.0f'):format(m.costUs) or '-'))
        end
    end
end

local function sayHangCar(id)
    print(('[whip_test] rope: %s'):format(SCENARIOS[id].label))
    for _, key in ipairs(ENGINES) do
        local m = runs[id] and runs[id][key]
        if m then
            print(('[whip_test]   %-16s hangs %.2f m under the tie (lowest %.2f), %.2f m/s at the end; weighs %s N, the rope says it pulls %s N hanging still (stretch %s): the car feels %s of it; rope %s us/frame'):format(
                key, m.depth or 0, m.lowestDepth or 0, m.speedEnd or 0, m.weight and ('%.0f'):format(m.weight) or '?',
                m.pullRest and ('%.0f'):format(m.pullRest) or '?', m.stretchRest and ('%.0f%%'):format(m.stretchRest * 100) or '?',
                m.share and ('%.0f%%'):format(m.share * 100) or '?', m.costUs and ('%.0f'):format(m.costUs) or '-'))
        end
    end
end

--- The scenarios of `order` measured, into `file` in this resource's folder (with every run's quarter-second story).
local function save(file, order)
    local out = { at = os.date('%Y-%m-%d %H:%M:%S'), order = order, scenarios = {}, runs = {} }
    local any = false
    for _, id in ipairs(order) do
        local sc = SCENARIOS[id]
        if sc.kind then
            out.scenarios[id] = sc
        else
            out.scenarios[id] = { label = sc.label, front = sc.front, back = sc.back, gap = sc.gap, length = sc.length,
                                  seconds = sc.seconds, drive = sc.drive == true, snag = sc.freezeBack == true }
        end
        if runs[id] then out.runs[id], any = runs[id], true end
    end
    if not any then return end
    local ok, text = pcall(json.encode, out, { indent = true })
    if not ok then text = json.encode(out) end
    SaveResourceFile(GetCurrentResourceName(), file, text, -1)
    print(('[whip_test] rope: every number in %s/%s'):format(GetResourcePath(GetCurrentResourceName()), file))
end

-- ============================================
-- The modules: Rope benchmark (the cars on the ground, and what each engine costs) and Rope logic (up in the air)
-- ============================================

--- What each engine cost over `order`'s runs (whip_rope's whole frame, the mean of every run timed), and each run's:
--- XPBD no more than half as much again as Classic.
local function costOf(order, what)
    local sum, count = { classic = 0.0, verlet = 0.0, xpbd = 0.0 }, { classic = 0, verlet = 0, xpbd = 0 }
    for _, id in ipairs(order) do
        for _, e in ipairs(ENGINES) do
            local m = runs[id] and runs[id][e]
            if m and type(m.costUs) == 'number' then sum[e], count[e] = sum[e] + m.costUs, count[e] + 1 end
        end
    end
    if count.classic == 0 or count.xpbd == 0 then skip('no run was timed (whip_core\'s /whipcost sections)') end
    local c, x = sum.classic / count.classic, sum.xpbd / count.xpbd
    local v = count.verlet > 0 and sum.verlet / count.verlet or nil
    print(('[whip_test] rope: whip_rope a frame, the mean of %s: classic %.0f us, verlet %s us, xpbd %.0f us (%.2f x classic)'):format(
        what, c, v and ('%.0f'):format(v) or '-', x, x / math.max(c, 1)))
    for _, id in ipairs(order) do
        local cm, vm, xm = runs[id] and runs[id].classic, runs[id] and runs[id].verlet, runs[id] and runs[id].xpbd
        if cm and xm then
            print(('[whip_test]   %-7s classic %6s us  verlet %6s us  xpbd %6s us'):format(id, tostring(round(cm.costUs, 0)),
                vm and tostring(round(vm.costUs, 0)) or '-', tostring(round(xm.costUs, 0))))
        end
    end
    assertTrue(x <= c * 1.5 + 20, ('XPBD %.0f us a frame, Classic %.0f us'):format(x, c))
end

--- Either module's setup: whip_rope here with its test exports, its settings readable, the tester at the field. Its
--- own scenarios' numbers forgotten (the other module's kept).
local function setupFor(order)
    return function(source, ctx)
        if GetResourceState('whip_rope') ~= 'started' then skip('whip_rope is not started') end
        local has = DK.ask(source, 'ropeHas', nil, 5000)
        if not (type(has) == 'table' and has.ok) then skip('this whip_rope has no GetRopeState export (the XPBD branch has it)') end
        local item, why = ropeSetting(source, 'Physics.Solver')
        if not item then skip('whip_rope\'s settings cannot be read here: ' .. tostring(why) .. ' (a permanent admin can)') end
        ctx.solver = item
        ctx.temps, ctx.ropes = {}, {}
        for _, id in ipairs(order) do runs[id] = nil end
        DK.toField(source)
        return ctx
    end
end

--- Either module's teardown: what it made taken away, the engine as it was, its numbers saved, the tester home.
local function teardownFor(order, file)
    return function(ctx, source)
        for _, id in ipairs(ctx.ropes or {}) do pcall(function() exports.whip_rope:RemoveRope(id) end) end
        for _, vid in ipairs(ctx.temps or {}) do
            if exports.whip_core:GetVehicle(vid) then pcall(function() exports.whip_core:DespawnVehicle(vid) end) end
        end
        -- The engine as it was: its saved value, or no saved value at all
        local item = ctx.solver
        if item and source then
            if item.saved == item.default then
                setRope(source, { path = 'Physics.Solver', reset = true })
            else
                setRope(source, { path = 'Physics.Solver', value = item.saved })
            end
        end
        save(file, order)
        if source then DK.goHome(source) end
    end
end

RegisterTestModule({
    order    = 92,
    category = 'Rope benchmark',
    setup    = setupFor(ORDER),
    teardown = teardownFor(ORDER, RESULTS_FILE),

    tests = {
        {
            name = 'Two parked cars on a slack rope: in both engines the cars stay put and the rope lies quiet',
            fn = function(source, ctx)
                local c, x = both(source, ctx, 'rest')
                say('rest')
                for _, m in ipairs({ c, x }) do
                    assertTrue(m.frontMoved < 0.3 and m.backMoved < 0.3,
                        ('%s: the parked cars stay put (moved %.2f / %.2f m)'):format(m.engine, m.frontMoved, m.backMoved))
                end
                assertTrue(x.nodeSpeedMean <= math.max(c.nodeSpeedMean * 2.0, 0.05),
                    ('XPBD\'s rope as still as Classic\'s: nodes %.3f m/s, Classic %.3f'):format(x.nodeSpeedMean, c.nodeSpeedMean))
                assertTrue(x.nodeSpeedMax <= math.max(c.nodeSpeedMax * NODE_SHARE, 0.5),
                    ('and never jumps: its fastest node %.2f m/s, Classic %.2f'):format(x.nodeSpeedMax, c.nodeSpeedMax))
                assertTrue((x.pullMax or 0) < 1.0, ('a slack rope pulls nothing: %.0f N'):format(x.pullMax or 0))
            end,
        },
        {
            name = 'The rope alone (both cars frozen): XPBD\'s rope settles as Classic\'s does',
            fn = function(source, ctx)
                local c, x = both(source, ctx, 'still')
                say('still')
                assertTrue(x.nodeSpeedMean <= math.max(c.nodeSpeedMean * 2.0, 0.05),
                    ('nodes %.3f m/s, Classic %.3f'):format(x.nodeSpeedMean, c.nodeSpeedMean))
                assertTrue(x.nodeSpeedMax <= math.max(c.nodeSpeedMax * NODE_SHARE, 0.5),
                    ('its fastest node %.2f m/s, Classic %.2f'):format(x.nodeSpeedMax, c.nodeSpeedMax))
            end,
        },
        {
            name = 'Two parked cars, the rope 15% past its length: both engines settle, nothing jumps',
            fn = function(source, ctx)
                local c, x = both(source, ctx, 'taut')
                say('taut')
                for _, m in ipairs({ c, x }) do
                    assertTrue(m.frontSpeedEnd < 0.5 and m.backSpeedEnd < 0.5,
                        ('%s: the cars have stopped by the end (%.2f / %.2f m/s)'):format(m.engine, m.frontSpeedEnd, m.backSpeedEnd))
                end
                sane(c, x)
                assertTrue(x.nodeSpeedMean <= math.max(c.nodeSpeedMean * 2.0, 0.1),
                    ('XPBD\'s rope no busier than Classic\'s: %.3f m/s, Classic %.3f'):format(x.nodeSpeedMean, c.nodeSpeedMean))
                -- A taut rope between parked cars pulls on their brakes and nothing changes: under XPBD it rests
                assertTrue(x.restShare > 0.3,
                    ('XPBD\'s taut rope between parked cars rests (%.0f%% of the run; not: %s)'):format(x.restShare * 100,
                        restLine(x)))
            end,
        },
        {
            name = 'Driving off with 13 m of slack: the rope holds the car back in neither engine',
            fn = function(source, ctx)
                local none = run(source, ctx, 'slack', nil)
                local c, x = both(source, ctx, 'slack')
                say('slack')
                assertGte(none.frontMoved, 2.0, 'the weak car drives off on its own (a baseline)')
                for _, m in ipairs({ c, x }) do
                    assertTrue(m.stretchMax < 0.0,
                        ('%s: the rope stayed slack (it reached %.1f%% of a stretch): the run tests the slack'):format(m.engine, m.stretchMax * 100))
                    assertTrue(m.frontMoved >= none.frontMoved * 0.85,
                        ('%s: the car went %.2f m, alone %.2f m'):format(m.engine, m.frontMoved, none.frontMoved))
                end
                sane(c, x)
            end,
        },
        {
            name = 'A weak car towing a parked car: XPBD tows it as Classic does',
            fn = function(source, ctx)
                local c, x = both(source, ctx, 'towcar')
                say('towcar')
                sane(c, x)
                assertTrue(x.backMoved <= c.backMoved * 1.5 + 1.0,
                    ('the towed car no lighter than under Classic: it went %.2f m, Classic %.2f m'):format(x.backMoved, c.backMoved))
                assertTrue(x.backMoved >= c.backMoved * 0.5 - 0.5,
                    ('and no heavier: it went %.2f m, Classic %.2f m'):format(x.backMoved, c.backMoved))
            end,
        },
        {
            name = 'A weak car pulling a parked Benson: no lighter than under Classic, the car held back, nothing flung',
            fn = function(source, ctx)
                local c, x = both(source, ctx, 'tow')
                say('tow')
                sane(c, x)
                assertTrue(x.backMoved <= c.backMoved + 1.0,
                    ('the braked truck no lighter than Classic finds it: it went %.2f m, Classic %.2f m'):format(x.backMoved, c.backMoved))
                assertTrue(x.frontMoved >= c.frontMoved * 0.5 - 0.3,
                    ('the car held back, not stopped dead: it went %.2f m, Classic %.2f m'):format(x.frontMoved, c.frontMoved))
            end,
        },
        {
            name = 'A weak car against a snagged Benson: XPBD\'s rope stretches and holds it back as Classic\'s',
            fn = function(source, ctx)
                local c, x = both(source, ctx, 'snag')
                say('snag')
                for _, m in ipairs({ c, x }) do
                    assertTrue(m.backMoved < 0.3, ('%s: the snagged truck stayed (%.2f m)'):format(m.engine, m.backMoved))
                end
                sane(c, x)
                assertTrue(x.stretchMax >= c.stretchMax * 0.5,
                    ('XPBD\'s rope stretches against it: %.1f%%, Classic %.1f%%'):format(x.stretchMax * 100, c.stretchMax * 100))
                assertTrue(x.frontMoved >= c.frontMoved * 0.5 - 0.3,
                    ('the car is held back, not stopped dead: it went %.2f m, Classic %.2f m'):format(x.frontMoved, c.frontMoved))
            end,
        },
        {
            name = 'A strong AWD car pulling a parked Benson: no lighter than under Classic, nothing flung or spun',
            fn = function(source, ctx)
                local c, x = both(source, ctx, 'strong')
                say('strong')
                sane(c, x)
                assertTrue(x.backMoved <= c.backMoved + 1.0,
                    ('the braked truck no lighter than Classic finds it: it went %.2f m, Classic %.2f m'):format(x.backMoved, c.backMoved))
            end,
        },
        {
            name = 'What each engine costs (whip_rope\'s whole frame, every run with a rope): XPBD no more than 1.5 x Classic',
            fn = function() costOf(ORDER, 'the cars on the ground') end,
        },
    },
})

RegisterTestModule({
    order    = 93,
    category = 'Rope logic',
    setup    = setupFor(LOGIC_ORDER),
    teardown = teardownFor(LOGIC_ORDER, LOGIC_RESULTS_FILE),

    tests = {
        {
            name = 'A player hanging under a hovering chopper: in both engines the ragdoll holds on, and together',
            fn = function(source, ctx)
                local c = runHang(source, ctx, 'hover', 'classic')
                runHang(source, ctx, 'hover', 'verlet')
                local x = runHang(source, ctx, 'hover', 'xpbd')
                sayHang('hover')
                for _, m in ipairs({ x, c }) do
                    assertTrue(m.tied or not m.ownBody, m.engine .. ': the ragdoll was tied to the rope')
                    assertTrue(not m.messAt and not m.letGoAt, ('%s: the body %s'):format(m.engine, messLine(m)))
                    assertTrue(m.tieMax < 0.5, ('%s: the hand stays on the rope (%.2f m from its node at most)'):format(m.engine, m.tieMax))
                end
                assertTrue(x.nodeSpeedMax <= c.nodeSpeedMax * NODE_SHARE + NODE_MORE,
                    ('XPBD\'s rope no wilder than Classic\'s: its fastest node %.1f m/s, Classic %.1f m/s'):format(x.nodeSpeedMax, c.nodeSpeedMax))
            end,
        },
        {
            name = 'A player hanging under a chopper speeding up to 50 m/s: the ragdoll holds together in both engines',
            fn = function(source, ctx)
                local c = runHang(source, ctx, 'flying', 'classic')
                runHang(source, ctx, 'flying', 'verlet')
                local x = runHang(source, ctx, 'flying', 'xpbd')
                sayHang('flying')
                -- (Known in game, 3 Dec: too fast and the ragdoll turns into a mess. Each line says the speed it starts at.)
                for _, m in ipairs({ x, c }) do
                    assertTrue(m.speedMax >= SCENARIOS.flying.move.top * 0.9,
                        ('%s: the chopper reached %.0f m/s (of %.0f)'):format(m.engine, m.speedMax, SCENARIOS.flying.move.top))
                    assertTrue(not m.messAt and not m.letGoAt, ('%s: the body %s'):format(m.engine, messLine(m)))
                end
            end,
        },
        {
            name = 'How much of a push a car in the air feels: half of an impulse (as whip_rope reckons), XPBD\'s all of it',
            fn = function(source, ctx)
                local m = runPushTest(source, ctx, 'push')
                print(('[whip_test] rope: %s'):format(SCENARIOS.push.label))
                print(('[whip_test]   free fall %s m/s2; GetEntityMatrix: its first vector against the car\'s forward %s, its second %s'):format(
                    tostring(m.freeFall), tostring(m.matrix and m.matrix.firstIsForward), tostring(m.matrix and m.matrix.secondIsForward)))
                local by = {}
                for _, w in ipairs(m.ways or {}) do
                    print(('[whip_test]   %-52s falls %7s m/s2: %s of the push felt'):format(w.label, tostring(w.accel),
                        w.share and ('%.0f%%'):format(w.share * 100) or '?'))
                    by[w.id] = w
                end
                local function pct(w) return w and w.share and ('%.0f%%'):format(w.share * 100) or '?' end
                assertTrue(m.freeFall and m.freeFall < -5.0, ('the car fell when not pushed (%s m/s2)'):format(tostring(m.freeFall)))
                -- whip_rope reckons a car feels half of an impulse (Rope.Phys.IMPULSE_FELT): still so in this game?
                local imp = by.whip_rope and by.whip_rope.share
                assertTrue(imp and imp > 0.45 and imp < 0.55,
                    ('an impulse is felt half, as whip_rope reckons (%s): if not, its IMPULSE_FELT wants changing'):format(pct(by.whip_rope)))
                assertTrue(by.xpbd and by.xpbd.share and by.xpbd.share > 0.9 and by.xpbd.share < 1.1,
                    ('XPBD\'s push, twice the impulse, is felt whole (%s)'):format(pct(by.xpbd)))
            end,
        },
        {
            name = 'A car hanging from a rope tied to a point in the air: it hangs, and feels the pull the rope says it gives',
            fn = function(source, ctx)
                local c = runHangCar(source, ctx, 'hangcar', 'classic')
                runHangCar(source, ctx, 'hangcar', 'verlet')
                local x = runHangCar(source, ctx, 'hangcar', 'xpbd')
                sayHangCar('hangcar')
                local L = SCENARIOS.hangcar.length
                -- (XPBD first: a check that fails ends the test, and Classic's would hide XPBD's)
                for _, m in ipairs({ x, c }) do
                    assertTrue(m.depth < L * 3 and (m.speedEnd or 9) < 1.0,
                        ('%s: the car hangs from the rope (%.1f m under the tie, %.2f m/s at the end)'):format(m.engine, m.depth, m.speedEnd or 0))
                    -- Hanging still, the rope holds up the car's weight: the pull it says it gives, give or take a quarter
                    assertTrue(m.share and m.share > 0.75 and m.share < 1.33,
                        ('%s: the car feels the rope\'s pull: it weighs %s N, the rope says %s N (%s)'):format(m.engine,
                            m.weight and ('%.0f'):format(m.weight) or '?', m.pullRest and ('%.0f'):format(m.pullRest) or '?',
                            m.share and ('%.0f%% of it reaches the car'):format(m.share * 100) or 'never hung still'))
                end
            end,
        },
        {
            name = 'A rope between two falling cars, caught by a rope stretched 100 m up: both engines catch it, the cars hang level',
            fn = function(source, ctx)
                local on, why = ropeOn(source, 'RopeContact.Enabled')
                if on == nil then skip('whip_rope\'s Other ropes setting cannot be read: ' .. tostring(why)) end
                if not on then skip('Other ropes is off in whip_rope\'s settings: ropes pass through each other') end
                -- (on the settings page before whip_rope 1.1.0; in its config.lua since)
                local carry = ropeOn(source, 'RopeContact.Carry')
                if carry == nil then carry = ropeConfig('RopeContact.Carry') == true end
                if not carry then
                    skip('Ropes take each other\'s weight is off (whip_rope\'s RopeContact.Carry): no rope catches another in either engine')
                end
                local c = runCatch(source, ctx, 'catch', 'classic')
                runCatch(source, ctx, 'catch', 'verlet')
                local x = runCatch(source, ctx, 'catch', 'xpbd')
                sayCatch('catch')
                for _, m in ipairs({ x, c }) do
                    assertTrue(m.released, ('%s: the cars were let go and fell (they hung where they were held: %.1f / %.1f m over the rope)'):format(
                        m.engine, -(m.below1 or 0), -(m.below2 or 0)))
                    assertTrue(m.caught, ('%s: the stretched rope catches the falling one and holds both cars (%.1f / %.1f m under it at the end%s)'):format(
                        m.engine, m.below1 or 0, m.below2 or 0, m.offAt and (', off it at ' .. tostring(m.offAt) .. ' s') or ''))
                    if m.caught then
                        assertTrue(m.apart < 2.0, ('%s: the two cars, as heavy as each other, hang level (%.2f m apart)'):format(m.engine, m.apart))
                        -- A 10 m rope over one stretched between two points: a few metres of sag and stretch, never 30
                        assertTrue(m.depth <= SCENARIOS.catch.depth,
                            ('%s: the cars hang where the two ropes put them (%.1f m under the stretched one, at most %.0f)'):format(
                                m.engine, m.depth, SCENARIOS.catch.depth))
                    end
                end
                assertTrue(x.nodeSpeedMax <= c.nodeSpeedMax * NODE_SHARE + NODE_MORE,
                    ('XPBD\'s ropes no wilder than Classic\'s: the fastest node %.1f m/s, Classic %.1f m/s'):format(x.nodeSpeedMax, c.nodeSpeedMax))
                assertTrue(x.upperStretchMax <= math.max(c.upperStretchMax * 1.25, MOST_STRETCH),
                    ('the cars\' rope stretched no further than Classic\'s: %.0f%%, Classic %.0f%%'):format(x.upperStretchMax * 100,
                        c.upperStretchMax * 100))
            end,
        },
        {
            name = 'What each engine costs up in the air (whip_rope\'s whole frame, every run): XPBD no more than 1.5 x Classic',
            fn = function() costOf(LOGIC_ORDER, 'the runs up in the air') end,
        },
    },
})
