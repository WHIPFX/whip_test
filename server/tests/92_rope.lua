-- ============================================
-- Rope: Classic vs XPBD — whip_rope's two rope engines on the same pulls, in the real game
-- ============================================
--
-- Every scenario runs twice at the test field, once in each engine (whip_rope's Physics.Solver, changed on its
-- settings page as an admin changes it, and put back after): two cars nose to tail, a rope from the front one's tail
-- to the back one's nose, made with whip_rope's CreateRope; the tester at the wheel of the front one, throttle held,
-- or standing aside. The tester's game reads the rope every frame (whip_rope's GetRopeState) and times whip_rope with
-- whip_core's /whipcost sections (client/rope_kit.lua).
--
-- CLASSIC IS A REFERENCE, NOT THE TRUTH: it is a tuned model, and has faults of its own (a strong car stretches its
-- rope to more than twice its length). The checks ask XPBD to do what Classic does where Classic is right (come to
-- rest, leave a slack rope's car alone, tow a car, stretch under a snag, cost no more than half as much again), and
-- every run with a rope for what real physics rules out (sane): one end pulled harder than the other, a pull past the
-- rope's ceiling, a car thrown back further than Classic throws it, a rope stretched further than Classic's, nodes
-- flying about, a car spun by the rope, a braked truck dragged that Classic cannot move. Every number of every run
-- goes into rope_results.json in this resource's folder, and a table into the server console.
--
-- Needs whip_rope with its GetRopeState export, whip_core's settings page (a permanent admin), and room at the field.

local ENGINES = { 'classic', 'xpbd' }
local WEAK, STRONG, TRUCK = 'asea', 'sultan', 'benson'
local RESULTS_FILE = 'rope_results.json'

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
}
local ORDER = { 'rest', 'still', 'taut', 'slack', 'towcar', 'tow', 'snag', 'strong' }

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

--- Both engines on one scenario: classic, xpbd.
local function both(source, ctx, id)
    return run(source, ctx, id, 'classic'), run(source, ctx, id, 'xpbd')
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
    for _, key in ipairs({ 'none', 'classic', 'xpbd' }) do
        local m = runs[id] and runs[id][key]
        if m then
            print(('[whip_test]   %-7s %s'):format(key, line(m)))
            if key ~= 'none' then print(('[whip_test]           rest: %s'):format(restLine(m))) end
        end
    end
end

--- Everything measured, into rope_results.json (with every run's quarter-second story).
local function save()
    local out = { at = os.date('%Y-%m-%d %H:%M:%S'), order = ORDER, scenarios = {}, runs = runs }
    for id, sc in pairs(SCENARIOS) do
        out.scenarios[id] = { label = sc.label, front = sc.front, back = sc.back, gap = sc.gap, length = sc.length,
                              seconds = sc.seconds, drive = sc.drive == true, snag = sc.freezeBack == true }
    end
    local ok, text = pcall(json.encode, out, { indent = true })
    if not ok then text = json.encode(out) end
    SaveResourceFile(GetCurrentResourceName(), RESULTS_FILE, text, -1)
    print(('[whip_test] rope: every number in %s/%s'):format(GetResourcePath(GetCurrentResourceName()), RESULTS_FILE))
end

-- ============================================
-- The module
-- ============================================

RegisterTestModule({
    order    = 92,
    category = 'Rope: Classic vs XPBD',

    setup = function(source, ctx)
        if GetResourceState('whip_rope') ~= 'started' then skip('whip_rope is not started') end
        local has = DK.ask(source, 'ropeHas', nil, 5000)
        if not (type(has) == 'table' and has.ok) then skip('this whip_rope has no GetRopeState export (the XPBD branch has it)') end
        local item, why = ropeSetting(source, 'Physics.Solver')
        if not item then skip('whip_rope\'s settings cannot be read here: ' .. tostring(why) .. ' (a permanent admin can)') end
        ctx.solver = item
        ctx.temps, ctx.ropes = {}, {}
        runs = {}
        DK.toField(source)
        return ctx
    end,

    teardown = function(ctx, source)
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
        if next(runs) then save() end
        if source then DK.goHome(source) end
    end,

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
            fn = function()
                local sum, count = { classic = 0.0, xpbd = 0.0 }, { classic = 0, xpbd = 0 }
                for _, id in ipairs(ORDER) do
                    for _, e in ipairs(ENGINES) do
                        local m = runs[id] and runs[id][e]
                        if m and type(m.costUs) == 'number' then
                            sum[e], count[e] = sum[e] + m.costUs, count[e] + 1
                        end
                    end
                end
                if count.classic == 0 or count.xpbd == 0 then skip('no run was timed (whip_core\'s /whipcost sections)') end
                local c, x = sum.classic / count.classic, sum.xpbd / count.xpbd
                print(('[whip_test] rope: whip_rope a frame, the mean of every run: classic %.0f us, xpbd %.0f us (%.2f x)'):format(c, x, x / math.max(c, 1)))
                for _, id in ipairs(ORDER) do
                    local cm, xm = runs[id] and runs[id].classic, runs[id] and runs[id].xpbd
                    if cm and xm then
                        print(('[whip_test]   %-7s classic %6s us  xpbd %6s us'):format(id, tostring(round(cm.costUs, 0)), tostring(round(xm.costUs, 0))))
                    end
                end
                assertTrue(x <= c * 1.5 + 20, ('XPBD %.0f us a frame, Classic %.0f us'):format(x, c))
            end,
        },
    },
})
