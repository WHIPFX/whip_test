-- ============================================
-- Rope lift — a Cargobob lifting a Caracara on four ropes, a second player at its gun (two players, the real game)
-- ============================================
--
-- One card on /test (shared/sections.lua): Rope lift (/test ropelift). Needs a second player in the game.
--
-- The tester flies a Cargobob 5; the second player rides at the Caracara's gun; four ropes run from the chopper's
-- belly to the truck's four corners, the chopper held over the truck while it is all set up. FLY says how it is flown:
--   'manual' (now)  the TESTER FLIES IT: a countdown on their screen, then it is let go as GTA flies it (its engine
--                   running, its own weight) and MANUAL_S are recorded. The run only watches.
--   'force'         along a fixed path (hover, climb 30 m with the truck, 20 m/s, a hard stop, hover), pushed toward
--                   it every frame with no more than a heavy-lift chopper has to spare (1 g up), so the ropes' pull on
--                   it acts as in real flight.
--   'rails'         along the path, its speed set every frame (the first version: it undid the ropes' pull on it).
-- Run in each of whip_rope's engines (Classic, Verlet and XPBD), or once on a whip_rope with one (main), so the branches can be
-- put side by side.
--
-- BOTH games record every frame what they see (client/rope_lift_kit.lua): the chopper and the truck, which game owns
-- each, how close the truck comes to the chopper's belly and how fast it rises toward it, how far the chopper was
-- dragged off its path, the force the truck felt (from its change of speed: on main too), what each weighs, each
-- rope's stretch and pull where whip_rope says (its GetRopeState: not on main), and what whip_rope's server told each
-- game meanwhile (which cars to keep, the lag of a rope two games move). Every number of every run goes into
-- rope_lift_results.json in this resource's folder, merged with the runs before it (main's and the branch's kept
-- side by side), and a summary into the server console.
--
-- The checks: the truck is carried; it never flies up into the chopper (its middle never within NEAR_BELLY of the
-- belly, never above it), as the game that moves the truck sees it; and the ropes never drag the chopper more than
-- SINK_MOST under its path.

local HELI, TRUCK = 'cargobob5', 'caracara'
local ROPE_LENGTH = 8.0
local RESULTS_FILE = 'rope_lift_results.json'

-- The flight: each leg ends at `to` (s), its speed along the field easing to `along` (m/s), climbing at `up` (m/s)
local PATH = {
    { to = 2.0, along = 0.0, up = 0.0 },     -- hover: the ropes hang
    { to = 14.0, along = 0.0, up = 2.5 },    -- climb 30 m: the truck lifted off the ground and carried up
    { to = 16.0, along = 0.0, up = 0.0 },    -- hover
    { to = 21.0, along = 20.0, up = 0.0 },   -- speed up to 20 m/s
    { to = 25.0, along = 20.0, up = 0.0 },   -- cruise
    { to = 29.0, along = 0.0, up = 0.0 },    -- brake to a stop (5 m/s²)
    { to = 34.0, along = 0.0, up = 0.0 },    -- hover: the truck swings on under it
}
local FLIGHT_S = 34.0
local SETTLE_S = 2.0          -- the ropes hang before the chopper moves
local NEAR_BELLY = 3.0        -- m: the truck's middle this close to the chopper's belly is a hit
local UNDER_BELLY = -1.0      -- m: and its middle never higher than this under the belly
local CARRIED = 10.0          -- m: the truck was lifted at least this high (it climbs 30 m with the chopper)
local SINK_MOST = 4.0         -- m: the ropes drag the chopper no further than this under its path (it has 1 g to spare)
-- How the chopper is flown: 'manual' (the tester flies it, MANUAL_S recorded after a countdown; the run only watched),
-- 'force' (pushed along PATH with 1 g to spare), 'rails' (its speed set every frame along PATH, as at first)
local FLY = 'manual'
local MANUAL_S = 15.0
local COUNTDOWN_S = 3.0       -- (client/rope_lift_kit.lua's: before a manual flight, the tester is told this long)

local PAUSE_MS = 200
local AFTER_RUN_MS = 400

-- [key] = a run (this session's); merged into RESULTS_FILE's at the end
local runs = {}

--- A run's key in RESULTS_FILE: the engine ('main' for main's one), and ' manual' when the tester flew it (each flight
--- of their own differs, so kept apart from the scripted ones).
local function keyOf(engine)
    return FLY == 'manual' and (engine .. ' manual') or engine
end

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

--- Change a whip_rope setting as an admin does on the page.
local function setRope(source, change)
    change.owner = 'whip_rope'
    local answered, res = ClientCallback(source, 'whip_core:settings:apply', 12000, { change })
    return answered and res and res[1] ~= false and res[1] ~= nil, res and res[2]
end

--- Another player in the game with a character loaded: the gunner.
local function otherPlayer(source)
    local best = nil
    for key in pairs(exports.whip_core:GetPlayers() or {}) do
        local id = tonumber(key)
        if id and id ~= source and GetPlayerPed(id) ~= 0 and (not best or id < best) then best = id end
    end
    return best
end

--- A temporary vehicle of `model` at `at`, on the server and then on each of `sources`' games: vehicleId, netId.
local function vehicleAt(ctx, model, at, tag, sources)
    ctx.serial = (ctx.serial or 0) + 1
    local vid, err = exports.whip_core:SpawnTempVehicle(model, at, {
        locked = false, keyInIgnition = true, idleDespawn = false, plate = ('WTL%03d%s'):format(ctx.serial % 1000, tag),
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
    for _, src in ipairs(sources) do
        local seen = DK.until_(src, { net = net }, function() return true end, 20000)
        assertTrue(seen ~= nil, ('the %s reached player %d\'s game'):format(model, src))
    end
    return vid, net
end

--- Where a player is put down after a run: aside on the field, facing it.
local function aside(side)
    local at = DK.at(14, side)
    at.heading = (DK.FIELD.heading + 90.0) % 360.0
    return at
end

--- What whip_rope's server told a game during a run, in a line: who was to keep the truck, the lag of the ropes.
local function heardLine(h, truckNet)
    if type(h) ~= 'table' then return 'nothing heard' end
    local keptTruck, lags = false, {}
    for _, e in ipairs(h.list or {}) do
        if e.kind == 'keep' and type(e.data) == 'table' then
            for _, n in ipairs(e.data) do if n == truckNet then keptTruck = true end end
        elseif e.kind == 'lag' and type(e.data) == 'table' then
            for _, s in pairs(e.data) do lags[#lags + 1] = s end
        end
    end
    local lag = #lags > 0 and ('lag told %s s (%d times)'):format(tostring(lags[#lags]), #lags) or 'no lag told (one game moves both)'
    return ('told to keep the truck: %s; %s; far-end views from the other game: %d'):format(keptTruck and 'yes' or 'no', lag,
        tonumber(h.spans) or 0)
end

--- One game's view of a run, in a line.
local function viewLine(v)
    if type(v) ~= 'table' then return 'no answer' end
    if v.error then return 'failed: ' .. tostring(v.error) end
    local ropes = v.stretchMax and v.stretchMax > -1 and ('; ropes: stretch at most %.0f%%, pull at most %d N, pulling %.0f%% of frames'):format(
        v.stretchMax * 100, v.pullMax or 0, (v.pullingShare or 0) * 100) or ''
    -- (felt: only while this game moved the truck, off the ground)
    local felt = v.feltUpMean and (' | the truck felt up to %.1f kN up (%.1f kN on average; it weighs %.1f kN)'):format(
        (v.feltUpMax or 0) / 1000, v.feltUpMean / 1000, (v.weightTruck or 0) / 1000) or ''
    local path = (v.sinkMax and v.sinkMax > 0) and (' | the chopper dragged up to %.2f m under its path, %.2f m off it'):format(
        v.sinkMax, v.offMax or 0) or ''
    -- (the pilot's game: how much of the run the engine ran)
    local engine = v.engineShare and (' | engine ran %.0f%% of it'):format(v.engineShare * 100) or ''
    return ('owns the truck %.0f%% of frames (%d changes), the chopper %.0f%% | closest to the belly %.2f m, its middle at most %.2f m under it, fastest up toward it %.2f m/s | carried %.1f m up (%.1f at the end)%s%s%s%s | %.0f fps%s'):format(
        (v.truckMineShare or 0) * 100, v.truckFlips or 0, (v.heliMineShare or 0) * 100, v.closest or 0, -(v.highest or 0),
        v.fastestUp or 0, v.liftMax or 0, v.liftEnd or 0, felt, path, ropes, engine, v.fps or 0,
        v.hitAt and (' | HIT the chopper at %.1f s'):format(v.hitAt.t) or '')
end

--- What each weighs, in a line: by its handling, and as whip_rope reckons it (the refactor).
local function massLine(v)
    if type(v) ~= 'table' or v.error then return '' end
    local rm = type(v.ropeMass) == 'table' and v.ropeMass or {}
    return ('masses: truck %s kg (whip_rope %s), chopper %s kg (whip_rope %s)'):format(tostring(v.massTruck),
        tostring(rm.truck or '-'), tostring(v.massHeli), tostring(rm.heli or '-'))
end

local function say(m)
    print(('[whip_test] rope lift, %s (whip_rope %s, %s, flown: %s): pings pilot %s ms, gunner %s ms; gunner in seat %s%s; %s'):format(
        m.key, tostring(m.whipRope), m.branch, tostring(m.fly), tostring(m.pings.after.pilot), tostring(m.pings.after.gunner),
        tostring(m.seat.seat), m.seat.turret and ' (the gun)' or ' (no gun seat found)', massLine(m.pilot)))
    print('[whip_test]   pilot\'s game:  ' .. viewLine(m.pilot))
    print('[whip_test]                   ' .. heardLine(m.heard.pilot, m.truckNet))
    print('[whip_test]   gunner\'s game: ' .. viewLine(m.gunner))
    print('[whip_test]                   ' .. heardLine(m.heard.gunner, m.truckNet))
end

--- The runs saved before (RESULTS_FILE), or an empty set.
local function loadSaved()
    local text = LoadResourceFile(GetCurrentResourceName(), RESULTS_FILE)
    if not text or text == '' then return { runs = {} } end
    local ok, data = pcall(json.decode, text)
    if not ok or type(data) ~= 'table' then return { runs = {} } end
    data.runs = type(data.runs) == 'table' and data.runs or {}
    return data
end

--- This session's runs merged into the saved ones (each key replaced by its newest run), saved.
local function save()
    if not next(runs) then return end
    local data = loadSaved()
    for key, m in pairs(runs) do data.runs[key] = m end
    data.at = os.date('%Y-%m-%d %H:%M:%S')
    data.about = 'A Cargobob 5 lifting a Caracara on four ropes, a second player at its gun, flown by the tester '
        .. '(the keys ending "manual") or along a fixed path (the others): what each game saw, every 0.1 s '
        .. '(server/tests/94_rope_lift.lua)'
    data.path = PATH
    local ok, text = pcall(json.encode, data, { indent = true })
    if not ok then text = json.encode(data) end
    SaveResourceFile(GetCurrentResourceName(), RESULTS_FILE, text, -1)
    print(('[whip_test] rope lift: every number in %s/%s'):format(GetResourcePath(GetCurrentResourceName()), RESULTS_FILE))
end

-- ============================================
-- One run
-- ============================================

--- The lift in `engine` (nil: whip_rope's one engine, main), kept as runs[key].
local function run(pilot, ctx, key, engine)
    local gunner = ctx.gunner
    if engine then
        local ok, why = setRope(pilot, { path = 'Physics.Solver', value = engine })
        assertTrue(ok, ('whip_rope set to %s (%s)'):format(engine, tostring(why)))
        Wait(PAUSE_MS)
    end

    local lay, came = DK.ask(pilot, 'ropeLiftLayout', { heli = HELI, truck = TRUCK, at = DK.at(40, 0), length = ROPE_LENGTH }, 20000)
    assertTrue(came and type(lay) == 'table' and not lay.error, 'where things go (' .. tostring(lay and lay.error) .. ')')

    -- The truck where it goes; the chopper on the ground beside it (the pilot's game takes it up to its start)
    local tvid, tnet = vehicleAt(ctx, TRUCK, lay.truck, 'T', { pilot, gunner })
    Wait(PAUSE_MS)
    local pad = DK.at(40, 22)
    pad.z = lay.ground + 1.0
    local hvid, hnet = vehicleAt(ctx, HELI, pad, 'H', { pilot, gunner })
    Wait(PAUSE_MS)

    local seat, seatCame = DK.ask(gunner, 'ropeLiftSeat', { truck = tnet }, 20000)
    assertTrue(seatCame and type(seat) == 'table' and seat.seated, 'the second player sat at the truck\'s gun ('
        .. tostring(seat and (seat.error or ('seat ' .. tostring(seat.seat)))) .. ')')
    local held, heldCame = DK.ask(pilot, 'ropeLiftHold', { heli = hnet, at = lay.heli }, 20000)
    assertTrue(heldCame and type(held) == 'table' and held.seated, 'the tester sat at the chopper\'s controls ('
        .. tostring(held and held.error) .. ')')
    Wait(PAUSE_MS)

    -- Both games listening to whip_rope from before the ropes are made, then the four ropes, belly to corners
    DK.ask(pilot, 'ropeLiftListen', nil, 5000)
    DK.ask(gunner, 'ropeLiftListen', nil, 5000)
    local ids = {}
    for i = 1, 4 do
        local id, why = exports.whip_rope:CreateRope({
            origin = { type = 'vehicle', netId = hnet, offset = lay.hooks[i] },
            tail = { type = 'vehicle', netId = tnet, offset = lay.corners[i] },
            length = ROPE_LENGTH, player = pilot, kind = 'whip_test', locked = true,
        })
        assertOk(id, why, 'CreateRope ' .. i)
        ids[i] = id
        ctx.ropes[#ctx.ropes + 1] = id
    end
    Wait(PAUSE_MS)

    local manual = FLY == 'manual'
    local seconds = manual and MANUAL_S or FLIGHT_S
    local before_s = SETTLE_S + (manual and COUNTDOWN_S or 0.0)   -- from the ropes being there to the flight
    local args = { heli = hnet, truck = tnet, ropes = ids, start = lay.heli, bellyZ = lay.bellyZ, path = PATH,
                   seconds = seconds, settle = SETTLE_S, hasState = ctx.hasState, engine = engine, seat = seat.seat, fly = FLY }
    local before = { pilot = GetPlayerPing(pilot), gunner = GetPlayerPing(gunner) }
    local timeout = math.floor((before_s + seconds + 45) * 1000)
    -- The gunner's game watches (from when the ropes are there, a little longer than the flight); the pilot's flies
    local watch = { done = false }
    CreateThread(function()
        local gargs = {}
        for k, v in pairs(args) do gargs[k] = v end
        gargs.seconds = before_s + seconds + 1.0
        watch.result, watch.came = DK.ask(gunner, 'ropeLiftWatch', gargs, timeout)
        watch.done = true
    end)
    local flown, flownCame = DK.ask(pilot, 'ropeLiftFly', args, timeout)
    waitFor(function() return watch.done end, 20000)
    local after = { pilot = GetPlayerPing(pilot), gunner = GetPlayerPing(gunner) }
    local heardP = DK.ask(pilot, 'ropeLiftHeard', nil, 5000)
    local heardG = DK.ask(gunner, 'ropeLiftHeard', nil, 5000)

    -- Both players down on the field, then the ropes and the vehicles away
    DK.ask(gunner, 'ropeLiftDown', { home = aside(16) }, 12000)
    DK.ask(pilot, 'ropeLiftDown', { home = aside(12) }, 12000)
    for _, id in ipairs(ids) do exports.whip_rope:RemoveRope(id) end
    Wait(PAUSE_MS)
    exports.whip_core:DespawnVehicle(hvid)
    exports.whip_core:DespawnVehicle(tvid)
    Wait(AFTER_RUN_MS)

    local m = {
        key = key, engine = engine or 'main', at = os.date('%Y-%m-%d %H:%M:%S'), fly = FLY,
        whipRope = GetResourceMetadata('whip_rope', 'version', 0) or '?',
        branch = ctx.hasState and 'three engines (the refactor)' or 'one engine (main)',
        heli = HELI, truck = TRUCK, ropeLength = ROPE_LENGTH, truckNet = tnet, heliNet = hnet,
        pings = { before = before, after = after }, seat = seat, layout = lay,
        pilot = flownCame and flown or { error = 'the pilot\'s game never answered' },
        gunner = watch.came and watch.result or { error = 'the gunner\'s game never answered' },
        heard = { pilot = heardP or false, gunner = heardG or false },
    }
    runs[key] = m
    say(m)
    assertTrue(not m.pilot.error, 'the pilot\'s game: ' .. tostring(m.pilot.error))
    assertTrue(not m.gunner.error, 'the gunner\'s game: ' .. tostring(m.gunner.error))
    if engine then assertEqual(m.pilot.engine, engine, 'the ropes ran in ' .. engine) end
    return m
end

--- The checks on a run: the truck carried, never into the chopper, as the game that moved it most saw it; the
--- chopper never dragged far off its path (the pilot's game flies it). Flown by the tester, only the second: how high
--- the truck went and where the chopper went are theirs.
local function check(m)
    local mover, who = m.pilot, 'the pilot\'s game'
    if (m.gunner.truckMineShare or 0) > (m.pilot.truckMineShare or 0) then mover, who = m.gunner, 'the gunner\'s game' end
    if m.fly == 'manual' then
        assertTrue(not mover.hitAt and (mover.closest or 0) >= NEAR_BELLY and (mover.highest or 0) <= UNDER_BELLY,
            ('%s: the truck never flew up into the chopper (as %s saw it, which moved it %.0f%% of the time: closest %.2f m to the belly, its middle at most %.2f m under it, rising toward it at up to %.2f m/s%s; the truck felt up to %.1f kN, it weighs %.1f kN)'):format(
                m.key, who, (mover.truckMineShare or 0) * 100, mover.closest or 0, -(mover.highest or 0), mover.fastestUp or 0,
                mover.hitAt and (', hit at ' .. tostring(mover.hitAt.t) .. ' s') or '', (mover.feltUpMax or 0) / 1000,
                (mover.weightTruck or 0) / 1000))
        return
    end
    -- (the chopper first: dragged down onto the truck, it is what a pilot sees as the truck flying up into it)
    if m.fly == 'force' then
        assertTrue((m.pilot.sinkMax or 0) <= SINK_MOST,
            ('%s: the ropes never dragged the chopper more than %.0f m under its path (%.2f m under, %.2f m off it, at most; the truck felt up to %.1f kN, it weighs %.1f kN)'):format(
                m.key, SINK_MOST, m.pilot.sinkMax or 0, m.pilot.offMax or 0, (mover.feltUpMax or 0) / 1000, (mover.weightTruck or 0) / 1000))
    end
    assertTrue((mover.liftMax or 0) >= CARRIED,
        ('%s: the truck was carried up (%.1f m, as %s saw it)'):format(m.key, mover.liftMax or 0, who))
    assertTrue(not mover.hitAt and (mover.closest or 0) >= NEAR_BELLY and (mover.highest or 0) <= UNDER_BELLY,
        ('%s: the truck never flew up into the chopper (as %s saw it, which moved it %.0f%% of the time: closest %.2f m to the belly, its middle at most %.2f m under it, rising toward it at up to %.2f m/s%s)'):format(
            m.key, who, (mover.truckMineShare or 0) * 100, mover.closest or 0, -(mover.highest or 0), mover.fastestUp or 0,
            mover.hitAt and (', hit at ' .. tostring(mover.hitAt.t) .. ' s') or ''))
end

-- ============================================
-- The module
-- ============================================

RegisterTestModule({
    order    = 94,
    category = 'Rope lift',
    setup    = function(source, ctx)
        if GetResourceState('whip_rope') ~= 'started' then skip('whip_rope is not started') end
        local gunner = otherPlayer(source)
        if not gunner then skip('needs a second player in the game: they ride at the Caracara\'s gun') end
        ctx.gunner = gunner
        local has = DK.ask(source, 'ropeHas', nil, 5000)
        ctx.hasState = type(has) == 'table' and has.ok == true
        if ctx.hasState then
            local item, why = ropeSetting(source, 'Physics.Solver')
            if not item then skip('whip_rope\'s settings cannot be read here: ' .. tostring(why) .. ' (a permanent admin can)') end
            ctx.solver = item
        end
        ctx.temps, ctx.ropes = {}, {}
        runs = {}
        DK.toField(source)
        DK.toField(gunner)
        return ctx
    end,
    teardown = function(ctx, source)
        for _, id in ipairs(ctx.ropes or {}) do pcall(function() exports.whip_rope:RemoveRope(id) end) end
        for _, vid in ipairs(ctx.temps or {}) do
            if exports.whip_core:GetVehicle(vid) then pcall(function() exports.whip_core:DespawnVehicle(vid) end) end
        end
        local item = ctx.solver
        if item and source then
            if item.saved == item.default then
                setRope(source, { path = 'Physics.Solver', reset = true })
            else
                setRope(source, { path = 'Physics.Solver', value = item.saved })
            end
        end
        save()
        if ctx.gunner then pcall(DK.goHome, ctx.gunner) end
        if source then DK.goHome(source) end
    end,

    tests = {
        {
            name = 'Classic: you fly a Cargobob lifting a Caracara on four ropes (15 s, a player at its gun): the truck never flies up into the chopper',
            fn = function(source, ctx)
                if not ctx.hasState then skip('this whip_rope has one engine (main): its own test is below') end
                check(run(source, ctx, keyOf('classic'), 'classic'))
            end,
        },
        {
            name = 'Verlet: you fly a Cargobob lifting a Caracara on four ropes (15 s, a player at its gun): the truck never flies up into the chopper',
            fn = function(source, ctx)
                if not ctx.hasState then skip('this whip_rope has one engine (main): its own test is below') end
                check(run(source, ctx, keyOf('verlet'), 'verlet'))
            end,
        },
        {
            name = 'XPBD: you fly a Cargobob lifting a Caracara on four ropes (15 s, a player at its gun): the truck never flies up into the chopper',
            fn = function(source, ctx)
                if not ctx.hasState then skip('this whip_rope has one engine (main): its own test is below') end
                check(run(source, ctx, keyOf('xpbd'), 'xpbd'))
            end,
        },
        {
            name = 'main (one engine): you fly a Cargobob lifting a Caracara on four ropes (15 s, a player at its gun): the truck never flies up into the chopper',
            fn = function(source, ctx)
                if ctx.hasState then skip('this whip_rope has three engines: Classic, Verlet and XPBD are above') end
                check(run(source, ctx, keyOf('main'), nil))
            end,
        },
        {
            name = 'Every run so far side by side (main\'s and the branch\'s, from rope_lift_results.json), as each player\'s game saw it',
            fn = function()
                local all = loadSaved().runs
                for key, m in pairs(runs) do all[key] = m end
                local any = false
                for _, key in ipairs({ 'main', 'classic', 'verlet', 'xpbd', 'main manual', 'classic manual', 'verlet manual', 'xpbd manual' }) do
                    local m = all[key]
                    if type(m) == 'table' then
                        any = true
                        print(('[whip_test] rope lift, %s, run %s, flown: %s; %s:'):format(key, tostring(m.at),
                            tostring(m.fly or 'rails'), massLine(m.pilot)))
                        print('[whip_test]   pilot\'s game:  ' .. viewLine(m.pilot))
                        print('[whip_test]   gunner\'s game: ' .. viewLine(m.gunner))
                    end
                end
                assertTrue(any, 'a run to show')
            end,
        },
    },
})
