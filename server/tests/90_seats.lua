-- ============================================
-- Seats — the seat engine (whip_core server/seats.lua, client/seat_kit.lua), and the Director tasks and card on it
-- ============================================
--
-- SEAT ENGINE: its exports on real cars, on the tester, one of whip's NPCs and a plain ped, at the test field: put in at
-- once and by the door, moves (beside, to the back, anywhere else), out, a taken seat by each choice (refused, another
-- seat, wait in another and move over, pull them out: by GTA's jack or put out by the server, and not when they are
-- held), two jobs for one seat, a new job in place of the last, holds (taken out and moved refused, the exit held,
-- put back when thrown out, stacked, by a tag, followed to a new seat, `force`), an NPC's hold as its ride, F at a held
-- driver (the server's answer, and the tester ending up beside them), and the refusals in words.
--
-- DIRECTOR: SEATS: Get In with the tester at the wheel, by each "If someone sits there"; Get Out of a moving vehicle,
-- by each "If the vehicle is moving" (the car drives itself with its own Speed Up To); Force Seat Change Vehicle Seat
-- moving the tester; Everyone Out.
--
-- SEAT ENGINE: WHO USES IT: the Vehicles page's Eject everyone (the tester, and an NPC of this resource's: whip_core
-- moving another resource's NPC, which stays out) and Teleport into vehicle, /car, a claimed car's driver put back at
-- the wheel of the saved car, and a no-vehicles zone (a held player kept in). Needs the tester's devtools on.
--
-- Hands off the controls while it runs: a walk in the engine asks of the tester stops when they push away from the car,
-- as GTA's own does. Skipped on a whip_core without the seat engine.

local N = DK.N
local MODEL = 'a_m_y_business_01'

-- ============================================
-- Helpers
-- ============================================

--- A seat job's end, as its onEnd says it: e.done once it is over, e.ok, e.why.
local function ender()
    local e = {}
    e.fn = function(ok, why) e.done, e.ok, e.why = true, ok, why end
    return e
end

--- PutInSeat, its end followed: { started, idOrWhy, done, ok, why }.
local function put(who, car, seat, opts)
    local e = ender()
    opts = opts or {}
    opts.onEnd = e.fn
    e.started, e.idOrWhy = exports.whip_core:PutInSeat(who, { netId = car.net }, seat, opts)
    return e
end

--- TakeOutOfSeat, its end followed.
local function out(who, opts)
    local e = ender()
    opts = opts or {}
    opts.onEnd = e.fn
    e.started, e.idOrWhy = exports.whip_core:TakeOutOfSeat(who, opts)
    return e
end

--- Wait for a job's end: true once it ended.
local function ended(e, ms) return waitFor(function() return e.done end, ms or 15000) and true or false end

--- Where someone sits, as the server sees it (GetSeat), or nil.
local function seatOf(who)
    local s = exports.whip_core:GetSeat(who)
    return type(s) == 'table' and s or nil
end

--- Wait until they sit in `car` (in `seat`, when given): that seat, or nil.
local function waitSeat(who, car, seat, ms)
    return waitFor(function()
        local s = seatOf(who)
        if s and s.netId == car.net and (seat == nil or s.seat == seat) then return s end
        return nil
    end, ms or 10000)
end

--- Wait until they sit in no vehicle.
local function waitOut(who, ms)
    return waitFor(function() return seatOf(who) == nil end, ms or 10000) and true or false
end

--- Who sits in a seat of `car` (GetSeatHolder), or nil.
local function holderOf(car, seat)
    local h = exports.whip_core:GetSeatHolder({ netId = car.net }, seat)
    return type(h) == 'table' and h or nil
end

--- Every seat of `car` empty: everyone out at once, holds let go of (force).
--- A moment for GTA's animations, and for every game to hear of what changed, before the next step: a step on top of
--- one still playing tests the timing, not the seat engine.
local SETTLE_MS = 2000
local function settle() Wait(SETTLE_MS) end

--- A module's tests, each starting with that moment (settle): what the test before it left playing is over first.
local function paced(list)
    for _, t in ipairs(list) do
        local fn = t.fn
        t.fn = function(source, ctx)
            settle()
            return fn(source, ctx)
        end
    end
    return list
end

--- Every seat of `car` empty to start from: every hold a test made let go of, everyone out at once, and a moment for
--- it to settle.
local function clear(ctx, car)
    for _, h in ipairs(ctx.holds) do
        pcall(function() exports.whip_core:ReleaseSeatHold(h.who, h.reason) end)
    end
    for _, who in ipairs({ ctx.source, { npc = ctx.npc.id }, { entity = ctx.ped.ent } }) do
        pcall(function() exports.whip_core:TakeOutOfSeat(who, { how = 'now', force = true }) end)
    end
    assertTrue(waitFor(function()
        for s = -1, 2 do if holderOf(car, s) then return false end end
        return true
    end, 10000) and true or false, 'the car is empty to start with')
    settle()
end

--- A hold the teardown lets go of, whatever happens.
local function hold(ctx, who, reason, opts)
    ctx.holds[#ctx.holds + 1] = { who = who, reason = reason }
    return exports.whip_core:HoldInSeat(who, reason, opts)
end

--- A temporary car on the field, `ahead` metres along it and `side` to its right, out in the world.
local function makeCar(ctx, ahead, side)
    local at = DK.at(ahead, side, DK.FIELD.heading)
    local id, why = exports.whip_core:SpawnTempVehicle('sultan', { x = at.x, y = at.y, z = at.z + 0.5, heading = at.heading },
        { giveKey = false, locked = false, idleDespawn = false, tag = ctx.tag, force = true })
    assertOk(id, why, 'a car for the tests')
    ctx.cars[#ctx.cars + 1] = id
    local net = waitFor(function()
        local v = exports.whip_core:GetVehicle(id)
        return v and v.netId and DK.exists(v.netId) and v.netId or nil
    end, 10000)
    assertNotNil(net, 'the car is out')
    return { id = id, net = net, ent = NetworkGetEntityFromNetworkId(net) }
end

--- Does this whip_core have the seat engine? (An export is only testable as a call.)
local function hasEngine(source)
    local ok = pcall(function() return exports.whip_core:GetSeat(source) end)
    return ok
end

-- ============================================
-- Seat Engine
-- ============================================

RegisterTestModule({
    order    = 90,
    category = 'Seat Engine',
    setup = function(source, ctx)
        local p = exports.whip_core:GetPlayer(source)
        if not (p and p.charId) then skip('the tester is not on a character') end
        if not hasEngine(source) then skip('this whip_core has no seat engine (GetSeat)') end
        DK.toField(source)
        ctx.source, ctx.holds, ctx.cars = source, {}, {}
        ctx.tag = ('whip_test:seats:%d'):format(os.time())
        ctx.car = makeCar(ctx, 6, 0)
        ctx.car2 = makeCar(ctx, 14, 0)
        local npcAt = DK.at(6, 4, DK.FIELD.heading + 180.0)
        local npcId, npcNet = exports.whip_core:SpawnNpc({ model = MODEL, coords = npcAt, behaviour = 'stand',
            conditions = { canMove = true } }, { tag = ctx.tag })
        assertOk(npcId, npcNet, 'one of whip\'s NPCs for the tests')
        ctx.npc = { id = npcId, net = npcNet }
        -- A plain ped, none of whip's: made here, as any resource's own would be.
        local pedAt = DK.at(6, -4, DK.FIELD.heading)
        local ent = CreatePed(4, GetHashKey(MODEL), pedAt.x, pedAt.y, pedAt.z, pedAt.heading, true, true)
        assertTrue(waitFor(function() return DoesEntityExist(ent) and NetworkGetNetworkIdFromEntity(ent) ~= 0 end, 8000)
            and true or false, 'a plain ped for the tests')
        ctx.ped = { ent = ent, net = NetworkGetNetworkIdFromEntity(ent) }
    end,
    teardown = function(ctx, source)
        for _, h in ipairs(ctx.holds or {}) do
            pcall(function() exports.whip_core:ReleaseSeatHold(h.who, h.reason) end)
        end
        if source then pcall(function() exports.whip_core:TakeOutOfSeat(source, { how = 'now', force = true }) end) end
        if ctx.npc then pcall(function() exports.whip_core:DespawnNpc(ctx.npc.id) end) end
        if ctx.ped and DoesEntityExist(ctx.ped.ent) then DeleteEntity(ctx.ped.ent) end
        for _, id in ipairs(ctx.cars or {}) do pcall(function() exports.whip_core:DespawnVehicle(id) end) end
        if ctx.tag then pcall(function() exports.whip_core:ReleaseTag(ctx.tag) end) end
        if source then DK.goHome(source) end
    end,
    tests = paced({
        -- ---- in, across, out ----
        {
            name = 'PutInSeat at once: the tester in the driver\'s seat, done when the server sees them there',
            fn = function(source, ctx)
                clear(ctx, ctx.car)
                local e = put(source, ctx.car, -1, { how = 'warp' })
                assertOk(e.started, e.idOrWhy, 'the job was taken')
                assertTrue(ended(e), 'it ended')
                assertTrue(e.ok, 'done (' .. tostring(e.why) .. ')')
                local s = seatOf(source)
                assertTrue(s ~= nil and s.seat == -1 and s.driver == true and s.netId == ctx.car.net, 'GetSeat: the driver\'s seat of that car')
                assertFalse(s and s.held, 'and nothing holds them')
            end,
        },
        {
            name = 'GetSeatHolder: the tester in the driver\'s seat; an empty seat is nobody',
            fn = function(source, ctx)
                local h = holderOf(ctx.car, -1)
                assertTrue(h ~= nil and h.source == source, 'the driver\'s seat holds the tester')
                local none, why = exports.whip_core:GetSeatHolder({ netId = ctx.car.net }, 2)
                assertFalse(none, 'the back right holds nobody')
                assertEqual(why, 'Nobody sits there', 'in words')
            end,
        },
        {
            name = 'A move to the seat beside (GTA\'s slide), then to a back seat (put there)',
            fn = function(source, ctx)
                local e = put(source, ctx.car, 0)
                assertTrue(ended(e) and e.ok, 'to the front passenger\'s seat (' .. tostring(e.why) .. ')')
                assertNotNil(waitSeat(source, ctx.car, 0, 3000), 'sat there')
                e = put(source, ctx.car, 2)
                assertTrue(ended(e) and e.ok, 'to the back right (' .. tostring(e.why) .. ')')
                assertNotNil(waitSeat(source, ctx.car, 2, 3000), 'sat there')
            end,
        },
        {
            name = 'Any seat, elsewhere: to a free seat other than their own',
            fn = function(source, ctx)
                local e = put(source, ctx.car, 'any', { elsewhere = true })
                assertTrue(ended(e) and e.ok, 'done (' .. tostring(e.why) .. ')')
                local s = seatOf(source)
                assertTrue(s ~= nil and s.seat ~= 2, 'in another seat of it')
            end,
        },
        {
            name = 'Into another car at once, straight from this one',
            fn = function(source, ctx)
                local e = put(source, ctx.car2, -1, { how = 'warp' })
                assertTrue(ended(e) and e.ok, 'done (' .. tostring(e.why) .. ')')
                assertNotNil(waitSeat(source, ctx.car2, -1, 3000), 'at the wheel of the other car')
            end,
        },
        {
            name = 'TakeOutOfSeat at once: out; on foot, done at once and no job',
            fn = function(source, ctx)
                local e = out(source, { how = 'now' })
                assertTrue(ended(e) and e.ok, 'out (' .. tostring(e.why) .. ')')
                assertTrue(waitOut(source, 5000), 'in no vehicle')
                local none, why = exports.whip_core:GetSeat(source)
                assertFalse(none, 'GetSeat on foot')
                assertEqual(why, 'They are not in a vehicle', 'in words')
                e = out(source)
                assertTrue(e.started == true and e.idOrWhy == nil, 'on foot already: true, no job')
                assertTrue(e.done and e.ok, 'and its onEnd told at once')
            end,
        },
        {
            name = 'A walk in: the tester walks to the front passenger\'s door and gets in (hands off the controls)',
            fn = function(source, ctx)
                clear(ctx, ctx.car)
                local e = put(source, ctx.car, 0, { timeoutMs = 25000 })
                assertTrue(ended(e, 30000), 'it ended')
                assertTrue(e.ok, 'in by the door (' .. tostring(e.why) .. ')')
                assertNotNil(waitSeat(source, ctx.car, 0, 3000), 'in the front passenger\'s seat')
            end,
        },
        {
            name = 'One of whip\'s NPCs walks in to a back seat, and out again',
            fn = function(source, ctx)
                local e = put({ npc = ctx.npc.id }, ctx.car, 1, { timeoutMs = 25000 })
                assertOk(e.started, e.idOrWhy, 'the job was taken')
                assertTrue(ended(e, 30000) and e.ok, 'in (' .. tostring(e.why) .. ')')
                assertNotNil(waitSeat({ npc = ctx.npc.id }, ctx.car, 1, 3000), 'in the back left')
                e = out({ npc = ctx.npc.id })
                assertTrue(ended(e, 20000) and e.ok, 'out (' .. tostring(e.why) .. ')')
                assertTrue(waitOut({ npc = ctx.npc.id }, 5000), 'in no vehicle')
            end,
        },
        {
            name = 'A plain ped (none of whip\'s): put in at once; GetSeatHolder gives its entity, no npc',
            fn = function(source, ctx)
                local e = put({ entity = ctx.ped.ent }, ctx.car, 2, { how = 'warp' })
                assertTrue(ended(e) and e.ok, 'in (' .. tostring(e.why) .. ')')
                local h = holderOf(ctx.car, 2)
                assertTrue(h ~= nil and h.entity == ctx.ped.ent and h.npc == nil and h.source == nil, 'its entity, and nothing else')
                e = out({ entity = ctx.ped.ent }, { how = 'now' })
                assertTrue(ended(e) and e.ok, 'out (' .. tostring(e.why) .. ')')
            end,
        },

        -- ---- a taken seat ----
        {
            name = 'A taken seat, refuse (the default): refused at once, in words',
            fn = function(source, ctx)
                clear(ctx, ctx.car)
                local e = put({ npc = ctx.npc.id }, ctx.car, -1, { how = 'warp' })
                assertTrue(ended(e) and e.ok, 'the NPC at the wheel (' .. tostring(e.why) .. ')')
                local ok, why = exports.whip_core:PutInSeat(source, { netId = ctx.car.net }, -1)
                assertFalse(ok, 'refused')
                assertEqual(why, 'That seat is taken', 'in words')
            end,
        },
        {
            name = 'The NPC, the tester at the wheel, wait: in another seat, over to the wheel once the tester gets out',
            fn = function(source, ctx)
                clear(ctx, ctx.car)
                local e = put(source, ctx.car, -1, { how = 'warp' })
                assertTrue(ended(e) and e.ok, 'the tester at the wheel')
                e = put({ npc = ctx.npc.id }, ctx.car, -1, { ifTaken = 'wait', timeoutMs = 60000 })
                assertOk(e.started, e.idOrWhy, 'the job was taken')
                local waiting = waitFor(function()
                    local s = seatOf({ npc = ctx.npc.id })
                    return s and s.netId == ctx.car.net and s.seat ~= -1 and s or nil
                end, 25000)
                assertNotNil(waiting, 'it sits in another seat meanwhile')
                assertFalse(e.done or false, 'and its job is not over')
                local o = out(source, { how = 'now' })
                assertTrue(ended(o) and o.ok, 'the tester out')
                assertTrue(ended(e, 15000), 'its job ended')
                assertTrue(e.ok, 'done (' .. tostring(e.why) .. ')')
                assertNotNil(waitSeat({ npc = ctx.npc.id }, ctx.car, -1, 3000), 'at the wheel now')
            end,
        },
        {
            name = 'The NPC, the tester at the wheel, other: another seat will do',
            fn = function(source, ctx)
                clear(ctx, ctx.car)
                local e = put(source, ctx.car, -1, { how = 'warp' })
                assertTrue(ended(e) and e.ok, 'the tester at the wheel')
                e = put({ npc = ctx.npc.id }, ctx.car, -1, { ifTaken = 'other', timeoutMs = 30000 })
                assertTrue(ended(e, 35000) and e.ok, 'done (' .. tostring(e.why) .. ')')
                local s = seatOf({ npc = ctx.npc.id })
                assertTrue(s ~= nil and s.netId == ctx.car.net and s.seat ~= -1, 'in another seat of it')
                assertNotNil(waitSeat(source, ctx.car, -1, 1000), 'the tester still at the wheel')
            end,
        },
        {
            name = 'The NPC, the tester at the wheel, jack: the tester pulled or put out, the NPC at the wheel',
            fn = function(source, ctx)
                clear(ctx, ctx.car)
                local e = put(source, ctx.car, -1, { how = 'warp' })
                assertTrue(ended(e) and e.ok, 'the tester at the wheel')
                e = put({ npc = ctx.npc.id }, ctx.car, -1, { ifTaken = 'jack', timeoutMs = 60000 })
                assertTrue(ended(e, 65000), 'its job ended')
                assertTrue(e.ok, 'done (' .. tostring(e.why) .. ')')
                assertNotNil(waitSeat({ npc = ctx.npc.id }, ctx.car, -1, 3000), 'the NPC at the wheel')
                local s = seatOf(source)
                assertTrue(s == nil or s.seat ~= -1, 'the tester no longer at it')
            end,
        },
        {
            name = 'The NPC, the tester at the wheel and held, jack: the tester stays, the NPC\'s job runs out',
            fn = function(source, ctx)
                clear(ctx, ctx.car)
                local e = put(source, ctx.car, -1, { how = 'warp' })
                assertTrue(ended(e) and e.ok, 'the tester at the wheel')
                local hok, hwhy = hold(ctx, source, 'seats_jack')
                assertOk(hok, hwhy, 'held')
                e = put({ npc = ctx.npc.id }, ctx.car, -1, { ifTaken = 'jack', jackMs = 3000, timeoutMs = 14000 })
                assertTrue(ended(e, 25000), 'its job ended')
                assertFalse(e.ok, 'not done')
                assertNotNil(waitSeat(source, ctx.car, -1, 1000), 'the tester still at the wheel')
                assertOk(exports.whip_core:ReleaseSeatHold(source, 'seats_jack'), nil, 'let go of')
            end,
        },
        {
            name = 'Two jobs for one seat: the second, refusing, is told someone is already getting in',
            fn = function(source, ctx)
                clear(ctx, ctx.car)
                local first = put({ entity = ctx.ped.ent }, ctx.car, 2, { timeoutMs = 30000 })
                assertOk(first.started, first.idOrWhy, 'the plain ped is walking to the back right')
                local ok, why = exports.whip_core:PutInSeat(source, { netId = ctx.car.net }, 2)
                assertFalse(ok, 'the tester\'s job for that seat: refused')
                assertEqual(why, 'Someone is already getting into that seat', 'in words')
                local again = put({ entity = ctx.ped.ent }, ctx.car, 1, { how = 'warp' })
                assertTrue(first.done and first.ok == false and first.why == 'Asked for something else',
                    'a new job of the ped\'s ended its first: asked for something else')
                assertTrue(ended(again) and again.ok, 'and the new one is done (' .. tostring(again.why) .. ')')
            end,
        },

        -- ---- holds ----
        {
            name = 'Held: not taken out, not put into another car; pressing F / Y does not get them out',
            fn = function(source, ctx)
                clear(ctx, ctx.car)
                local e = put(source, ctx.car, 0, { how = 'warp' })
                assertTrue(ended(e) and e.ok, 'the tester in the front passenger\'s seat')
                -- (Not put back: so a press that did get them out would show.)
                local hok, hwhy = hold(ctx, source, 'seats_a', { putBack = false })
                assertOk(hok, hwhy, 'HoldInSeat')
                local s = seatOf(source)
                assertTrue(s ~= nil and s.held == true, 'GetSeat says held')
                local ok, why = exports.whip_core:TakeOutOfSeat(source)
                assertFalse(ok, 'TakeOutOfSeat refused')
                assertEqual(why, 'They are held in their seat', 'in words')
                ok = exports.whip_core:PutInSeat(source, { netId = ctx.car2.net }, -1, { how = 'warp' })
                assertFalse(ok, 'PutInSeat into another car refused')
                local got = waitFor(function()
                    local x = DK.ask(source, 'exitBlocked')
                    return type(x) == 'table' and x.blocked == true and x or nil
                end, 3000)
                assertNotNil(got, 'F / Y (the vehicle exit) is held off on their game')
            end,
        },
        {
            name = 'Held, put back: out of the seat alive and beside it, back in it',
            fn = function(source, ctx)
                local ok, why = hold(ctx, source, 'seats_pb')
                assertOk(ok, why, 'held, put back on')
                ClientLeaveVehicle(source, 5000)
                local back = waitSeat(source, ctx.car, 0, 8000)
                assertNotNil(back, 'back in the front passenger\'s seat')
            end,
        },
        {
            name = 'Holds stack: one let go of, still held; all, free, and F / Y gets them out again',
            fn = function(source, ctx)
                local ok, why = hold(ctx, source, 'seats_b', { putBack = false })
                assertOk(ok, why, 'a third reason')
                assertOk(exports.whip_core:ReleaseSeatHold(source, 'seats_a'), nil, 'one let go of')
                assertOk(exports.whip_core:ReleaseSeatHold(source, 'seats_pb'), nil, 'another let go of')
                local s = seatOf(source)
                assertTrue(s ~= nil and s.held == true, 'still held by the last')
                assertOk(exports.whip_core:ReleaseSeatHold(source, 'seats_b'), nil, 'the last let go of')
                s = seatOf(source)
                assertTrue(s ~= nil and s.held == false, 'held no more')
                local free = waitFor(function()
                    local x = DK.ask(source, 'exitBlocked')
                    return type(x) == 'table' and x.blocked == false and x or nil
                end, 3000)
                assertNotNil(free, 'the exit is theirs again')
                local got = DK.ask(source, 'pressExit')
                assertTrue(type(got) == 'table' and got.was == true and got.inVehicle == false,
                    'pressing F / Y gets them out now')
            end,
        },
        {
            name = 'A hold under a tag goes with the tag',
            fn = function(source, ctx)
                local e = put(source, ctx.car, 0, { how = 'warp' })
                assertTrue(ended(e) and e.ok, 'the tester back in the front passenger\'s seat')
                local tag = ctx.tag .. ':hold'
                assertOk(exports.whip_core:HoldInSeat(source, 'seats_tagged', { tag = tag }), nil, 'held under a tag')
                assertTrue(seatOf(source).held, 'held')
                exports.whip_core:ReleaseTag(tag)
                assertTrue(waitFor(function() local s = seatOf(source) return s and s.held == false end, 3000) and true or false,
                    'the tag released: held no more')
            end,
        },
        {
            name = 'A move within the car keeps the hold, to the new seat; force takes them out and lets go',
            fn = function(source, ctx)
                local hok, hwhy = hold(ctx, source, 'seats_c')
                assertOk(hok, hwhy, 'held in the front passenger\'s seat')
                local e = put(source, ctx.car, 1)
                assertTrue(ended(e) and e.ok, 'moved to the back left (' .. tostring(e.why) .. ')')
                assertTrue(seatOf(source).held, 'still held')
                ClientLeaveVehicle(source, 5000)
                assertNotNil(waitSeat(source, ctx.car, 1, 6000), 'put back into the back left, the seat the hold followed to')
                e = out(source, { how = 'now', force = true })
                assertTrue(ended(e) and e.ok, 'out with force (' .. tostring(e.why) .. ')')
                assertTrue(waitOut(source, 5000), 'in no vehicle')
                Wait(1500)
                assertNil(seatOf(source), 'and not put back: force let go of the hold')
            end,
        },
        {
            name = 'One of whip\'s NPCs held: its ride; let go of, not held',
            fn = function(source, ctx)
                clear(ctx, ctx.car)
                local e = put({ npc = ctx.npc.id }, ctx.car, 2, { how = 'warp' })
                assertTrue(ended(e) and e.ok, 'the NPC in the back right')
                local hok, hwhy = hold(ctx, { npc = ctx.npc.id }, 'seats_npc')
                assertOk(hok, hwhy, 'HoldInSeat')
                local s = seatOf({ npc = ctx.npc.id })
                assertTrue(s ~= nil and s.held == true, 'held')
                local ok, why = exports.whip_core:TakeOutOfSeat({ npc = ctx.npc.id })
                assertFalse(ok, 'TakeOutOfSeat refused')
                assertEqual(why, 'They are held in their seat', 'in words')
                assertOk(exports.whip_core:ReleaseSeatHold({ npc = ctx.npc.id }, 'seats_npc'), nil, 'let go of')
                -- (GetSeat's held reads its brain's ride too: false now only if the release ended that ride.)
                s = seatOf({ npc = ctx.npc.id })
                assertTrue(s ~= nil and s.held == false, 'held no more: its ride over too')
            end,
        },

        -- ---- F at a car someone drives (the tester goes for the wheel, as F at the driver's door does) ----
        {
            name = 'F at a driver who is not held: GTA\'s own, the tester pulls them out and takes the wheel',
            fn = function(source, ctx)
                clear(ctx, ctx.car)
                local e = put({ entity = ctx.ped.ent }, ctx.car, -1, { how = 'warp' })
                assertTrue(ended(e) and e.ok, 'the plain ped at the wheel')
                local got = DK.ask(source, 'tryWheel', { net = ctx.car.net })
                assertTrue(type(got) == 'table' and got.ok == true, 'the tester goes for the driver\'s door')
                assertNotNil(waitSeat(source, ctx.car, -1, 15000), 'the tester at the wheel')
                local h = holderOf(ctx.car, -1)
                assertTrue(h ~= nil and h.source == source, 'the plain ped pulled out')
            end,
        },
        {
            name = 'F at a held driver: the tester gets in beside them, not at the wheel',
            fn = function(source, ctx)
                clear(ctx, ctx.car)
                local e = put({ entity = ctx.ped.ent }, ctx.car, -1, { how = 'warp' })
                assertTrue(ended(e) and e.ok, 'the plain ped at the wheel')
                local hok, hwhy = hold(ctx, { entity = ctx.ped.ent }, 'seats_driver')
                assertOk(hok, hwhy, 'the plain ped held')
                Wait(2500)   -- (every game is told of a held driver within a second or so)
                local got = DK.ask(source, 'tryWheel', { net = ctx.car.net })
                assertTrue(type(got) == 'table' and got.ok == true, 'the tester goes for the driver\'s door')
                local s = waitFor(function()
                    local x = seatOf(source)
                    return x and x.netId == ctx.car.net and x or nil
                end, 15000)
                assertNotNil(s, 'the tester got in')
                assertNotEqual(s and s.seat, -1, 'beside the driver, not at the wheel')
                local h = holderOf(ctx.car, -1)
                assertTrue(h ~= nil and h.entity == ctx.ped.ent, 'the driver still at it')
                assertOk(exports.whip_core:ReleaseSeatHold({ entity = ctx.ped.ent }, 'seats_driver'), nil, 'let go of')
            end,
        },
        {
            name = 'F at a held driver who fights the tester: not in at all',
            fn = function(source, ctx)
                clear(ctx, ctx.car)
                local e = put({ npc = ctx.npc.id }, ctx.car, -1, { how = 'warp' })
                assertTrue(ended(e) and e.ok, 'the NPC at the wheel')
                local hok, hwhy = hold(ctx, { npc = ctx.npc.id }, 'seats_foe')
                assertOk(hok, hwhy, 'held')
                -- (Hostile only while the tester tries: unarmed and held in its seat, then calm again.)
                assertOk(exports.whip_core:SetNpcState(ctx.npc.id, { hostileTo = { people = { source } } }), nil, 'hostile to the tester')
                local ok, err = pcall(function()
                    Wait(2500)   -- (every game is told whom a held driver fights within a second or so)
                    local got = DK.ask(source, 'tryWheel', { net = ctx.car.net })
                    assertTrue(type(got) == 'table' and got.ok == true, 'the tester goes for the driver\'s door')
                    Wait(5000)
                    local s = seatOf(source)
                    assertTrue(s == nil or s.netId ~= ctx.car.net, 'the tester did not get in')
                end)
                exports.whip_core:SetNpcState(ctx.npc.id, { hostileTo = false })
                if not ok then error(err, 0) end
                assertOk(exports.whip_core:ReleaseSeatHold({ npc = ctx.npc.id }, 'seats_foe'), nil, 'let go of')
            end,
        },

        -- ---- refusals ----
        {
            name = 'Refusals in words: a seat GTA cannot have, no such vehicle, nobody, a hold with no reason',
            fn = function(source, ctx)
                local ok, why = exports.whip_core:PutInSeat(source, { netId = ctx.car.net }, 16)
                assertFalse(ok, 'seat 16')
                assertTrue(type(why) == 'string' and why:find('A seat is', 1, true) == 1, 'says what a seat is: ' .. tostring(why))
                ok, why = exports.whip_core:PutInSeat(source, { netId = 65000 }, 0)
                assertFalse(ok, 'a vehicle that is not there')
                assertEqual(why, 'No such vehicle', 'in words')
                ok, why = exports.whip_core:PutInSeat(4999, { netId = ctx.car.net }, 0)
                assertFalse(ok, 'a player who is not there')
                assertEqual(why, 'No such player or ped', 'in words')
                ok = exports.whip_core:HoldInSeat(source, '')
                assertFalse(ok, 'a hold with no reason')
            end,
        },
    }),
})

-- ============================================
-- Director: Seats
-- ============================================

--- A car and an NPC on the field: the NPC's task list `list`, the car's `carList` (or none). Both made; a wait while
--- the tester is seated (`settle`); Start Tasks on both; a wait after it (`after`), so what they did can be looked at
--- before the run ends; Finished ends it 'finished', Could not 'could not'.
local function seatDoc(list, carList, settle, after)
    local car = DK.car('car', (function() local a = DK.at(6, 0, DK.FIELD.heading) a.z = a.z + 0.5 return a end)())
    local it = DK.npc('it', DK.at(6, 5, DK.FIELD.heading + 180.0))
    it.def.tasks = { list = list, after = 'stop' }
    if carList then car.def.tasks = { list = carList, after = 'stop' } end
    local things = { 'it' }
    if carList then things[2] = 'car' end
    return DK.doc({
        world = { car, it },
        nodes = {
            N('start', 'scenario.started'),
            N('mc', 'vehicle.spawn', { cars = { 'car' }, tasks = false }),
            N('mn', 'npc.spawn', { npcs = { 'it' }, tasks = false }),
            N('settle', 'flow.wait', { seconds = settle or 6 }),
            N('ts', 'tasks.start', { things = things }),
            N('after', 'flow.wait', { seconds = after or 4 }),
            N('win', 'scenario.succeed', { reason = 'finished' }),
            N('lose', 'scenario.fail', { reason = 'could not' }),
        },
        links = { { 'start', 'out', 'mc' }, { 'mc', 'out', 'mn' }, { 'mn', 'out', 'settle' }, { 'settle', 'done', 'ts' },
                  { 'ts', 'done', 'after' }, { 'after', 'done', 'win' }, { 'ts', 'failed', 'lose' } },
        settings = { maxRunSec = 150 },
    })
end

--- The tester sat in the run's car (`seat`), once their game has it: a car just made streams in a moment later.
local function seatTester(source, carNet, seat)
    local got
    local ok = waitFor(function()
        local c = DK.look(source, { net = carNet })
        if not (c and c.exists) then return false end
        got = DK.ask(source, 'enter', { net = carNet, seat = seat })
        return type(got) == 'table' and got.ok == true
    end, 10000)
    assertTrue(ok and true or false, 'the tester sat in the run\'s car (' .. tostring(got and got.why) .. ')')
end

--- Start `doc`, the tester put in the run car's `seat` while it settles: the run, the car's and the NPC's netIds.
local function startSeated(source, ctx, doc, seat)
    local r = DK.start(source, doc)
    ctx.runId = r.runId
    local carNet, itNet = DK.netOf(r.runId, 'car'), DK.netOf(r.runId, 'it')
    assertNotNil(carNet, 'the run made its car (' .. DK.how(DK.result(r.runId)) .. ')')
    assertNotNil(itNet, 'and its NPC')
    if seat then seatTester(source, carNet, seat) end
    return r, carNet, itNet
end

--- Look at the NPC on the tester's game until `fn(probe)`: that probe, or nil.
local function npcUntil(source, net, fn, ms) return (DK.until_(source, { net = net }, fn, ms or 20000)) end

local function finished(r) assertEqual(r and r.reason, 'finished', 'Start Tasks: Finished (' .. DK.how(r) .. ')') end

local function getIn(taken) return { { k = 'i', t = 'getIn', car = 'car', seat = 'driver', taken = taken, giveUp = 60 } } end

RegisterTestModule({
    order    = 91,
    category = 'Director: Seats',
    setup = function(source)
        local p = exports.whip_core:GetPlayer(source)
        if not (p and p.charId) then skip('the tester is not on a character') end
        if not hasEngine(source) then skip('this whip_core has no seat engine (GetSeat)') end
        DK.toField(source)
    end,
    teardown = function(_, source)
        DK.stopAll()
        if source then pcall(function() exports.whip_core:TakeOutOfSeat(source, { how = 'now', force = true }) end) end
        if source then DK.goHome(source) end
    end,
    tests = paced({
        {
            name = 'Get In, the tester at the wheel, it waits in another seat: there meanwhile, at the wheel once they get out',
            fn = function(source, ctx)
                local r, carNet, itNet = startSeated(source, ctx, seatDoc(getIn('it waits in another seat'), nil, 6, 4), -1)
                local o = npcUntil(source, itNet, function(x) return x.inVehicle == carNet and x.seat ~= nil and x.seat ~= -1 end, 25000)
                assertNotNil(o, 'it sat in another seat while the tester had the wheel')
                ClientLeaveVehicle(source, 5000)
                o = npcUntil(source, itNet, function(x) return x.inVehicle == carNet and x.seat == -1 end, 15000)
                assertNotNil(o, 'over to the wheel once the tester got out')
                finished(DK.over(r.runId, 40000))
            end,
        },
        {
            name = 'Get In, the tester at the wheel, it takes another seat: done there, the tester still at the wheel',
            fn = function(source, ctx)
                local r, carNet, itNet = startSeated(source, ctx, seatDoc(getIn('it takes another seat'), nil, 6, 5), -1)
                local o = npcUntil(source, itNet, function(x) return x.inVehicle == carNet and x.seat ~= nil and x.seat ~= -1 end, 25000)
                assertNotNil(o, 'it sat in another seat')
                local s = seatOf(source)
                assertTrue(s ~= nil and s.netId == carNet and s.seat == -1, 'the tester still at the wheel')
                ClientLeaveVehicle(source, 5000)
                finished(DK.over(r.runId, 40000))
            end,
        },
        {
            name = 'Get In, the tester at the wheel, it pulls them out: it ends at the wheel, the tester not',
            fn = function(source, ctx)
                local r, carNet, itNet = startSeated(source, ctx, seatDoc(getIn('it pulls them out'), nil, 6, 4), -1)
                local o = npcUntil(source, itNet, function(x) return x.inVehicle == carNet and x.seat == -1 end, 35000)
                assertNotNil(o, 'it is at the wheel (pulled out by GTA, or put out after 10 s)')
                local s = seatOf(source)
                assertTrue(s == nil or s.seat ~= -1, 'the tester no longer at it')
                finished(DK.over(r.runId, 40000))
            end,
        },
        {
            name = 'Get In, the tester at the wheel, it gives up: never at the wheel, its list goes on',
            fn = function(source, ctx)
                local r, carNet, itNet = startSeated(source, ctx, seatDoc(getIn('it gives up'), nil, 6, 3), -1)
                local over = DK.over(r.runId, 40000)
                finished(over)
                local s = seatOf(source)
                assertTrue(s == nil or s.seat == -1, 'the tester kept the wheel to the end')
                assertNotNil(carNet and itNet, 'the run made both')
                ClientLeaveVehicle(source, 5000)
            end,
        },
        {
            name = 'Get Out of a moving vehicle, it jumps out: out while the car still goes',
            fn = function(source, ctx)
                local list = { { k = 'i', t = 'warpIn', car = 'car', seat = 'front passenger' }, { k = 'w', t = 'wait', sec = 3 },
                               { k = 'o', t = 'getOut', leaving = 'it jumps out', giveUp = 20 } }
                local carList = { { k = 's', t = 'speedTo', speed = 40, sec = 6 } }
                local r, carNet, itNet = startSeated(source, ctx, seatDoc(list, carList, 3, 6), nil)
                local car = DK.until_(source, { net = carNet }, function(x) return (x.speed or 0) > 4.0 end, 10000)
                assertNotNil(car, 'the car got going')
                local o, last = DK.until_(source, { net = itNet }, function(x) return not x.inVehicle end, 10000)
                local c = DK.look(source, { net = carNet })
                assertNotNil(o, ('it got out (it is in %s, seat %s; the car at %.1f m/s)'):format(tostring(last and last.inVehicle),
                    tostring(last and last.seat), c and c.speed or -1))
                assertTrue(c ~= nil and (c.speed or 0) > 1.0, ('while the car still went (%.1f m/s)'):format(c and c.speed or -1))
                finished(DK.over(r.runId, 40000))
            end,
        },
        {
            name = 'Get Out of a moving vehicle, it waits for it to stop: still in while it goes, out once it stops',
            fn = function(source, ctx)
                local list = { { k = 'i', t = 'warpIn', car = 'car', seat = 'front passenger' }, { k = 'w', t = 'wait', sec = 1 },
                               { k = 'o', t = 'getOut', leaving = 'it waits for it to stop', giveUp = 40 } }
                local carList = { { k = 's', t = 'speedTo', speed = 40, sec = 5 }, { k = 'b', t = 'brake', sec = 3 } }
                local r, carNet, itNet = startSeated(source, ctx, seatDoc(list, carList, 3, 4), nil)
                local car = DK.until_(source, { net = carNet }, function(x) return (x.speed or 0) > 4.0 end, 10000)
                assertNotNil(car, 'the car got going')
                Wait(2500)
                local o = DK.look(source, { net = itNet })
                local c = DK.look(source, { net = carNet })
                if c and (c.speed or 0) > 1.0 then
                    assertTrue(o ~= nil and o.inVehicle == carNet, 'still in while the car goes')
                end
                o = npcUntil(source, itNet, function(x) return not x.inVehicle end, 25000)
                assertNotNil(o, 'out once it stopped')
                finished(DK.over(r.runId, 40000))
            end,
        },
        {
            name = 'Everyone Out takes out the tester and the NPC at the wheel, by their doors',
            fn = function(source, ctx)
                local list = { { k = 'i', t = 'warpIn', car = 'car', seat = 'driver' } }
                local carList = { { k = 'w', t = 'wait', sec = 4 }, { k = 'o', t = 'everyoneOut', giveUp = 15 }, { k = 'x', t = 'wait', sec = 2 } }
                local r, carNet, itNet = startSeated(source, ctx, seatDoc(list, carList, 3, 4), 0)
                assertNotNil(npcUntil(source, itNet, function(x) return x.inVehicle == carNet and x.seat == -1 end, 10000),
                    'it sat at the wheel')
                assertTrue(waitSeat(source, { net = carNet }, 0, 5000) ~= nil, 'the tester sat beside it')
                assertTrue(waitOut(source, 20000), 'the tester got out')
                assertNotNil(npcUntil(source, itNet, function(x) return not x.inVehicle end, 10000), 'and so did it')
                finished(DK.over(r.runId, 40000))
            end,
        },
        {
            name = 'Force Player(s) Change Vehicle Seat moves the tester from the wheel to the front right',
            fn = function(source, ctx)
                local car = DK.car('car', (function() local a = DK.at(6, 0, DK.FIELD.heading) a.z = a.z + 0.5 return a end)())
                local doc = DK.doc({
                    world = { car },
                    nodes = {
                        N('start', 'scenario.started'),
                        N('mc', 'vehicle.spawn', { cars = { 'car' }, tasks = false }),
                        N('settle', 'flow.wait', { seconds = 8 }),
                        N('seats', 'vehicle.seats', { car = 'car', moves = { ['-1'] = '0' } }),
                        N('after', 'flow.wait', { seconds = 3 }),
                        N('win', 'scenario.succeed', { reason = 'finished' }),
                        N('lose', 'scenario.fail', { reason = 'could not' }),
                    },
                    links = { { 'start', 'out', 'mc' }, { 'mc', 'out', 'settle' }, { 'settle', 'done', 'seats' },
                              { 'seats', 'out', 'after' }, { 'after', 'done', 'win' }, { 'seats', 'failed', 'lose' } },
                    settings = { maxRunSec = 90 },
                })
                local r = DK.start(source, doc)
                ctx.runId = r.runId
                local carNet = DK.netOf(r.runId, 'car')
                assertNotNil(carNet, 'the run made its car')
                seatTester(source, carNet, -1)
                local s = waitFor(function()
                    local x = seatOf(source)
                    return x and x.netId == carNet and x.seat == 0 and x or nil
                end, 15000)
                assertNotNil(s, 'moved to the front right')
                local over = DK.over(r.runId, 30000)
                assertEqual(over and over.reason, 'finished', 'the card: Done (' .. DK.how(over) .. ')')
            end,
        },
    }),
})

-- ============================================
-- Seat Engine: Who Uses It
-- ============================================

local ZONE_KEY = '_test_seats_no_vehicles'

--- The no-vehicles zone, around `car` (EnsureZone: a saved zone, the only kind with rules).
local function noVehiclesZone(car)
    local c = GetEntityCoords(car.ent)
    local zone, why = exports.whip_core:EnsureZone(ZONE_KEY, {
        type = 'sphere', pos = vector3(c.x, c.y, c.z), radius = 12.0, label = 'whip_test: no vehicles',
        rules = { noVehicles = true },
    })
    assertOk(zone, why, 'the no-vehicles zone was made')
end

local function dropZone() pcall(function() exports.whip_core:DeleteZone(ZONE_KEY) end) end

RegisterTestModule({
    order    = 92,
    category = 'Seat Engine: Who Uses It',
    setup = function(source, ctx)
        local p = exports.whip_core:GetPlayer(source)
        if not (p and p.charId) then skip('the tester is not on a character') end
        if not hasEngine(source) then skip('this whip_core has no seat engine (GetSeat)') end
        dropZone()   -- (one an earlier run left)
        DK.toField(source)
        ctx.source, ctx.holds, ctx.cars, ctx.charId = source, {}, {}, p.charId
        ctx.tag = ('whip_test:seatusers:%d'):format(os.time())
        ctx.car = makeCar(ctx, 6, 0)
        local npcAt = DK.at(6, 4, DK.FIELD.heading + 180.0)
        local npcId, npcNet = exports.whip_core:SpawnNpc({ model = MODEL, coords = npcAt, behaviour = 'stand',
            conditions = { canMove = true } }, { tag = ctx.tag })
        assertOk(npcId, npcNet, 'one of whip\'s NPCs, this resource\'s own')
        ctx.npc = { id = npcId, net = npcNet }
        ctx.ped = { ent = 0 }   -- (clear's plain ped: none here)
    end,
    teardown = function(ctx, source)
        dropZone()
        for _, h in ipairs(ctx.holds or {}) do
            pcall(function() exports.whip_core:ReleaseSeatHold(h.who, h.reason) end)
        end
        if source then pcall(function() exports.whip_core:TakeOutOfSeat(source, { how = 'now', force = true }) end) end
        if ctx.npc then pcall(function() exports.whip_core:DespawnNpc(ctx.npc.id) end) end
        for _, id in ipairs(ctx.cars or {}) do pcall(function() exports.whip_core:DespawnVehicle(id) end) end
        -- The claimed car is a saved one: its key taken back, then deleted the way the Vehicles page deletes one.
        if ctx.owned and source then
            pcall(function() exports.whip_core:RemoveVehicleKey(source, ctx.owned) end)
            pcall(ClientExecWait, source, 'whip_core:server:vmAction', 5000, ctx.owned, 'delete')
        end
        if ctx.tag then pcall(function() exports.whip_core:ReleaseTag(ctx.tag) end) end
        if source then DK.goHome(source) end
    end,
    tests = paced({
        {
            name = 'Eject everyone (the Vehicles page): the tester and an NPC of another resource out, and it stays out',
            fn = function(source, ctx)
                clear(ctx, ctx.car)
                local a = put(source, ctx.car, 0, { how = 'warp' })
                local b = put({ npc = ctx.npc.id }, ctx.car, -1, { how = 'warp' })
                assertTrue(ended(a) and a.ok, 'the tester sat in (' .. tostring(a.why) .. ')')
                assertTrue(ended(b) and b.ok, 'the NPC sat at the wheel (' .. tostring(b.why) .. ')')
                settle()
                assertTrue(ClientExecWait(source, 'whip_core:server:vmAction', 5000, ctx.car.id, 'ejectAll'), 'the server answered')
                assertLastReject('whip_core:server:vmAction', nil, 'Eject everyone')
                assertTrue(waitOut(source, 10000), 'the tester is out')
                assertTrue(waitOut({ npc = ctx.npc.id }, 10000), 'the NPC is out (whip_core moved another resource\'s NPC)')
                Wait(3000)
                assertTrue(seatOf({ npc = ctx.npc.id }) == nil, 'and its brain did not seat it again')
            end,
        },
        {
            name = 'Teleport into vehicle (the Vehicles page): into its first free seat, the wheel, then beside an NPC there',
            fn = function(source, ctx)
                clear(ctx, ctx.car)
                assertTrue(ClientExecWait(source, 'whip_core:server:vmActOn', 5000, ctx.car.id, 'warpIn', ctx.charId),
                    'the server answered')
                assertLastReject('whip_core:server:vmActOn', nil, 'Teleport into vehicle')
                assertNotNil(waitSeat(source, ctx.car, -1, 12000), 'the tester at its wheel')
                clear(ctx, ctx.car)
                local b = put({ npc = ctx.npc.id }, ctx.car, -1, { how = 'warp' })
                assertTrue(ended(b) and b.ok, 'the NPC sat at the wheel (' .. tostring(b.why) .. ')')
                settle()
                assertTrue(ClientExecWait(source, 'whip_core:server:vmActOn', 5000, ctx.car.id, 'warpIn', ctx.charId),
                    'the server answered')
                assertNotNil(waitSeat(source, ctx.car, 0, 12000), 'the tester beside it')
            end,
        },
        {
            name = '/car: the tester at the wheel of the new car',
            fn = function(source, ctx)
                clear(ctx, ctx.car)
                -- (Open ground: /car makes the car where they stand, and a car within a few metres takes the spot.)
                DK.ask(source, 'teleport', DK.at(0, -12, DK.FIELD.heading))
                local asked = DK.ask(source, 'command', { line = 'car sultan' })
                assertTrue(type(asked) == 'table' and asked.ok == true, 'the tester typed /car sultan')
                local s = waitFor(function()
                    local x = seatOf(source)
                    return x and x.netId ~= ctx.car.net and x.seat == -1 and x or nil
                end, 15000)
                local ps = exports.whip_core:GetPlayerSeat(source)
                if type(ps) == 'table' and ps.vehicleId then ctx.cars[#ctx.cars + 1] = ps.vehicleId end   -- (gone in the teardown)
                assertNotNil(s, 'at the wheel of a new car (/car needs the tester\'s devtools on)')
            end,
        },
        {
            name = 'A claimed car: the tester put back at the wheel of the saved car that took its place',
            fn = function(source, ctx)
                clear(ctx, ctx.car)
                local tmp = makeCar(ctx, 16, 0)
                local a = put(source, tmp, -1, { how = 'warp' })
                assertTrue(ended(a) and a.ok, 'the tester at its wheel (' .. tostring(a.why) .. ')')
                settle()
                local newId, why = exports.whip_core:ClaimVehicle(tmp.id, source)
                assertOk(newId, why, 'claimed')
                ctx.owned = newId
                local s = waitFor(function()
                    local x = exports.whip_core:GetPlayerSeat(source)
                    return type(x) == 'table' and x.vehicleId == newId and x.seat == -1 and x or nil
                end, 15000)
                assertNotNil(s, 'at the wheel of the claimed car')
                exports.whip_core:TakeOutOfSeat(source, { how = 'now', force = true })
                assertTrue(waitOut(source, 10000), 'out of it again')
                -- Its key first (the claim gave the tester one): a delete leaves the key where it is.
                local kok, kwhy = exports.whip_core:RemoveVehicleKey(source, newId)
                assertOk(kok, kwhy, 'its key taken back')
                assertTrue(ClientExecWait(source, 'whip_core:server:vmAction', 5000, newId, 'delete'), 'the server answered the delete')
                assertLastReject('whip_core:server:vmAction', nil, 'the claimed car deleted (a saved car of the tester\'s)')
                ctx.owned = nil
            end,
        },
        {
            name = 'A no-vehicles zone: the tester taken out of the car; held in their seat, kept in it',
            fn = function(source, ctx)
                clear(ctx, ctx.car)
                local a = put(source, ctx.car, -1, { how = 'warp' })
                assertTrue(ended(a) and a.ok, 'the tester at its wheel (' .. tostring(a.why) .. ')')
                settle()
                noVehiclesZone(ctx.car)
                assertTrue(waitOut(source, 15000), 'taken out by the zone')
                dropZone()
                settle()
                a = put(source, ctx.car, -1, { how = 'warp' })
                assertTrue(ended(a) and a.ok, 'back at its wheel (' .. tostring(a.why) .. ')')
                local hok, hwhy = hold(ctx, source, 'seats_zone')
                assertOk(hok, hwhy, 'held')
                settle()
                noVehiclesZone(ctx.car)
                Wait(5000)
                local s = seatOf(source)
                assertTrue(s ~= nil and s.netId == ctx.car.net, 'still in it while held')
                exports.whip_core:ReleaseSeatHold(source, 'seats_zone')
                assertTrue(waitOut(source, 15000), 'let go of: taken out')
                dropZone()
            end,
        },
    }),
})
