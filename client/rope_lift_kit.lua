-- ============================================
-- Rope lift kit, the games' half — a Cargobob lifting a Caracara on four ropes, a second player at its gun
-- (server/tests/94_rope_lift.lua)
-- ============================================
--
-- Asked of BOTH players' games: the tester flies the chopper along a fixed path (pushed toward it every frame with no
-- more than a heavy-lift chopper has to spare, so the ropes' pull on it acts as in real flight: FLOWN BY FORCE, below),
-- the second player rides at the truck's gun. Each game records, every frame, what it sees: the chopper and the truck,
-- who owns each, how far the chopper was dragged off its path, the force the truck felt (from its change of speed: both
-- branches), each rope's stretch and pull and the masses where whip_rope says (GetRopeState: not on main), and what
-- whip_rope's server told it meanwhile (which cars it is to keep, the lag of a rope two games move, the other game's
-- view of the far end). Every answer is plain data; the server puts both games' records side by side.

local ASK = DirectorKitAsk

local PAUSE_MS = 200      -- a moment for what was just made or done to settle before the next thing
local SAMPLE_S = 0.1      -- a line of the run's story every tenth of a second
local NEAR_BELLY = 3.0    -- m: the truck's middle this close to the chopper's belly is a hit
local COUNTDOWN_S = 3     -- s: flown by the tester, they are told this long before the chopper is let go

--- A line on this player's screen (whip_core's notifications).
local function notify(text, ms)
    pcall(function() exports.whip_core:Notify(text, 'info', ms or 3000) end)
end

--- A yes or no read, as true or false: some natives answer 1 and 0. nil stays nil.
local function yes(v)
    if v == nil then return nil end
    return v == true or v == 1
end

local function entityOfNet(net)
    if not net or not yes(NetworkDoesNetworkIdExist(net)) then return 0 end
    return NetworkGetEntityFromNetworkId(net) or 0
end

--- The entity of `net` once it is on this game, or nil after `ms`.
local function waitEntity(net, ms)
    return waitFor(function()
        local e = entityOfNet(net)
        return e ~= 0 and yes(DoesEntityExist(e)) and e or nil
    end, ms or 15000)
end

--- A model loaded (whip_core's LoadModel: it waits): its hash, or nil.
local function loadModel(name)
    local ok, hash = pcall(function() return exports.whip_core:LoadModel(name, 10000) end)
    return ok and hash or nil
end

local function r2(v) return math.floor(v * 100 + 0.5) / 100 end
local function r3(v) return math.floor(v * 1000 + 0.5) / 1000 end
local function v3(v) return { r2(v.x), r2(v.y), r2(v.z) } end

--- whip_rope's state of a rope on this game, or nil (main has no GetRopeState).
local function ropeState(id)
    local ok, s = pcall(function() return exports.whip_rope:GetRopeState(id) end)
    if ok and type(s) == 'table' then return s end
    return nil
end

--- This game's to move: control asked for until it has it (6 s at most).
local function own(e)
    local deadline = GetGameTimer() + 6000
    while NetworkGetEntityOwner(e) ~= PlayerId() and GetGameTimer() < deadline do
        NetworkRequestControlOfEntity(e)
        Wait(50)
    end
    return NetworkGetEntityOwner(e) == PlayerId()
end

-- ============================================
-- What whip_rope's server tells this game during a run
-- ============================================

local heard = nil   -- the run's record of them, from ropeLiftListen (before the ropes are made) to ropeLiftHeard

--- Start listening (before the server makes the ropes: whip_rope says who keeps what as they are made).
ASK.ropeLiftListen = function()
    heard = { t0 = GetGameTimer(), list = {}, spans = 0 }
    return { ok = true }
end

--- What was heard since ropeLiftListen (t: seconds after it), and stop listening.
ASK.ropeLiftHeard = function()
    local h = heard
    heard = nil
    if not h then return { list = {}, spans = 0 } end
    return { list = h.list, spans = h.spans }
end

local function hear(kind, data)
    if not heard then return end
    if #heard.list < 200 then
        heard.list[#heard.list + 1] = { t = r2((GetGameTimer() - heard.t0) / 1000.0), kind = kind, data = data }
    end
end

-- Which cars and props this game is to take and keep (server/keep.lua): netIds
RegisterNetEvent('whip_rope:keep', function(list)
    local out = {}
    for _, n in ipairs(type(list) == 'table' and list or {}) do out[#out + 1] = tonumber(n) or 0 end
    hear('keep', out)
end)

-- How late this game sees the other end of each rope two games move (s): only such a rope is in it
RegisterNetEvent('whip_rope:lag', function(map)
    local out = {}
    for id, s in pairs(type(map) == 'table' and map or {}) do out[tostring(id)] = r3(tonumber(s) or 0) end
    hear('lag', out)
end)

-- The other game's view of the far end of such a rope: frequent, so counted
RegisterNetEvent('whip_rope:theirSpan', function(list)
    if not heard then return end
    heard.spans = heard.spans + 1
    if heard.spans == 1 then hear('theirSpan (first)', type(list) == 'table' and #list or 0) end
end)

-- The server: a car this game keeps has a driver who cannot get control of it
RegisterNetEvent('whip_rope:letGo', function(netId) hear('letGo', tonumber(netId) or 0) end)

-- ============================================
-- The setup
-- ============================================

--- Where things go (the tester's game: it knows the models' sizes). a = { heli, truck (models), at (the truck's spot:
--- x, y, z, heading), length (m) }. The truck on the ground at `at`; the chopper over it, its belly high enough that
--- the four ropes, belly to corners, hang a little slack (90% of their length at the longest); the four tie points.
ASK.ropeLiftLayout = function(a)
    local heli, truck = loadModel(a.heli), loadModel(a.truck)
    if not heli then return { error = 'this game has no ' .. tostring(a.heli) } end
    if not truck then return { error = 'this game has no ' .. tostring(a.truck) } end
    local hmin, hmax = GetModelDimensions(heli)
    local tmin, tmax = GetModelDimensions(truck)
    SetModelAsNoLongerNeeded(heli)
    SetModelAsNoLongerNeeded(truck)
    local at, L = a.at, tonumber(a.length) or 8.0
    local found, gz = GetGroundZFor_3dCoord(at.x + 0.0, at.y + 0.0, at.z + 50.0, false)
    local ground = found and gz or at.z
    -- The truck's corners: its bumpers' outer edges, a third of the way up its body
    local cx, cz = tmax.x - 0.15, tmin.z + (tmax.z - tmin.z) * 0.4
    local corners = {
        { x = -cx, y = tmax.y - 0.5, z = cz }, { x = cx, y = tmax.y - 0.5, z = cz },
        { x = -cx, y = tmin.y + 0.4, z = cz }, { x = cx, y = tmin.y + 0.4, z = cz },
    }
    -- The chopper's four ties: under its belly, close round its middle
    local bz = hmin.z + 0.2
    local hooks = { { x = -0.5, y = 0.5, z = bz }, { x = 0.5, y = 0.5, z = bz }, { x = -0.5, y = -0.5, z = bz }, { x = 0.5, y = -0.5, z = bz } }
    local wide = 0.0
    for i = 1, 4 do
        local dx, dy = corners[i].x - hooks[i].x, corners[i].y - hooks[i].y
        wide = math.max(wide, math.sqrt(dx * dx + dy * dy))
    end
    local drop = math.sqrt(math.max(1.0, (0.9 * L) ^ 2 - wide * wide))
    local truckZ = ground - tmin.z + 0.05
    local tieZ = truckZ + cz
    local heliZ = tieZ + drop - bz
    return {
        ground = ground,
        truck = { x = at.x, y = at.y, z = truckZ, heading = at.heading },
        heli = { x = at.x, y = at.y, z = heliZ, heading = at.heading },
        corners = corners, hooks = hooks, bellyZ = bz, drop = r2(drop),
    }
end

--- The second player into the truck's gun seat (the first turret seat; the last seat if it has none). a = { truck }.
ASK.ropeLiftSeat = function(a)
    local truck = waitEntity(a.truck, 20000)
    if not truck then return { error = 'the truck never reached this game' } end
    local seats = GetVehicleModelNumberOfSeats(GetEntityModel(truck))
    local seat, turret = nil, false
    for s = 0, seats - 2 do
        if yes(IsTurretSeat(truck, s)) then seat, turret = s, true break end
    end
    if not seat then seat = seats - 2 end
    local ped = PlayerPedId()
    ClearPedTasksImmediately(ped)
    FreezeEntityPosition(ped, false)
    TaskWarpPedIntoVehicle(ped, truck, seat)
    local sat = waitFor(function() return GetPedInVehicleSeat(truck, seat) == ped or nil end, 6000)
    return { seat = seat, turret = turret, seated = sat == true, seats = seats }
end

--- The tester into the chopper's seat, the chopper held still at its start (frozen), engine on, blades at speed.
--- a = { heli, at }.
ASK.ropeLiftHold = function(a)
    local heli = waitEntity(a.heli, 20000)
    if not heli then return { error = 'the chopper never reached this game' } end
    -- The engine running BEFORE the tester sits in: whip_core takes a vehicle's engine as it finds it when its driver
    -- gets in, and puts that back every half second (client/vehicles.lua's ignition). Started after they sat in, it
    -- was turned off again under them (the first flights by hand, 5 Dec).
    own(heli)
    SetVehicleEngineOn(heli, true, true, false)
    local running = waitFor(function() return yes(GetIsVehicleEngineRunning(heli)) or nil end, 3000) == true
    local ped = PlayerPedId()
    ClearPedTasksImmediately(ped)
    FreezeEntityPosition(ped, false)
    TaskWarpPedIntoVehicle(ped, heli, -1)
    local sat = waitFor(function() return GetPedInVehicleSeat(heli, -1) == ped or nil end, 6000)
    local owned = own(heli)
    local at = a.at
    FreezeEntityPosition(heli, true)
    SetEntityCoordsNoOffset(heli, at.x + 0.0, at.y + 0.0, at.z + 0.0, false, false, false)
    SetEntityHeading(heli, (tonumber(at.heading) or 0.0) + 0.0)
    SetEntityVelocity(heli, 0.0, 0.0, 0.0)
    SetVehicleEngineOn(heli, true, true, false)
    if SetHeliBladesFullSpeed then SetHeliBladesFullSpeed(heli) end
    return { seated = sat == true, owned = owned, engineRunning = running }
end

--- A player out of whatever they sit in and on the ground at a.home (x, y, z, heading).
ASK.ropeLiftDown = function(a)
    local ped = PlayerPedId()
    ClearPedTasksImmediately(ped)
    local at = a.home
    local x, y, z = at.x + 0.0, at.y + 0.0, at.z + 0.0
    FreezeEntityPosition(ped, true)
    RequestCollisionAtCoord(x, y, z)
    SetEntityCoordsNoOffset(ped, x, y, z + 1.0, false, false, false)
    SetEntityHeading(ped, (tonumber(at.heading) or 0.0) + 0.0)
    Wait(PAUSE_MS)
    local found, gz = GetGroundZFor_3dCoord(x, y, z + 50.0, false)
    if found then SetEntityCoordsNoOffset(ped, x, y, gz + 1.0, false, false, false) end
    Wait(PAUSE_MS)
    FreezeEntityPosition(ped, false)
    return { ok = true }
end

--- The chopper let go to be flown by hand (/ropelift: server/rope_lift_setup.lua): a countdown on this player's
--- screen, then its engine running, its own weight. a = { heli, countdown (s) }.
ASK.ropeLiftRelease = function(a)
    local heli = waitEntity(a.heli, 10000)
    if not heli then return { error = 'the chopper is not on this game' } end
    for left = math.floor(tonumber(a.countdown) or COUNTDOWN_S), 1, -1 do
        notify(('Rope lift: take the controls. The chopper is let go in %d'):format(left), 1000)
        Wait(1000)
    end
    own(heli)
    SetVehicleEngineOn(heli, true, true, false)
    if SetHeliBladesFullSpeed then SetHeliBladesFullSpeed(heli) end
    if SetVehicleGravity then SetVehicleGravity(heli, true) end
    if SetEntityHasGravity then SetEntityHasGravity(heli, true) end
    FreezeEntityPosition(heli, false)
    notify('Fly it. /ropelift clear takes it all away', 4000)
    return { ok = true, engineRunning = yes(GetIsVehicleEngineRunning(heli)) }
end

-- ============================================
-- The run, recorded on each game
-- ============================================

--- A recorder of what this game sees. a = { heli, truck (entities), ropes (ids), start (the chopper's start: x, y, z),
--- bellyZ, seat (the gun seat, on the rider's game) }.
local function recorder(a, heli, truck)
    local start = vector3(a.start.x + 0.0, a.start.y + 0.0, a.start.z + 0.0)
    local me = PlayerId()
    local rec = {
        frames = 0, seconds = 0.0,
        closest = 1e9, highest = -1e9, fastestUp = -1e9, fastestApart = 0.0, fastest = 0.0,
        truckMine = 0, heliMine = 0, truckFlips = 0, truckFlipAt = {}, seatedFrames = 0,
        stretchMax = -1.0, pullMax = 0.0, tensionMax = 0.0, pullingFrames = 0, hitAt = false, engine = false,
        liftMax = 0.0, liftEnd = 0.0, engineFrames = 0,
        series = {},
    }
    local lastMine = nil
    local nextSample = 0.0
    local liftZ = nil   -- the truck's height at the start: how high it was carried

    -- What each weighs, as its handling says (both branches), and as whip_rope reckons it (GetRopeState: the refactor)
    local mT = GetVehicleHandlingFloat(truck, 'CHandlingData', 'fMass') or 0.0
    local mH = GetVehicleHandlingFloat(heli, 'CHandlingData', 'fMass') or 0.0
    rec.massTruck, rec.massHeli, rec.ropeMass = mT, mH, false
    -- WHAT EACH FELT, over each sample's window (SAMPLE_S): the truck's force from its change of speed, m (a + g) (the
    -- rope's pull and the air: all that holds it up); the chopper's change of speed beside what the flying asked of it
    -- (the difference is the ropes, and GTA's own rotor)
    local win = nil
    rec.sinkMax, rec.offMax = 0.0, 0.0
    rec.feltMax, rec.feltSum, rec.feltN = 0.0, 0.0, 0

    function rec.step(t, fdt, fly)
        rec.frames, rec.seconds = rec.frames + 1, rec.seconds + fdt
        local hp, hv = GetEntityCoords(heli), GetEntityVelocity(heli)
        local tp, tv = GetEntityCoords(truck), GetEntityVelocity(truck)
        liftZ = liftZ or tp.z
        local lift = tp.z - liftZ
        if lift > rec.liftMax then rec.liftMax = lift end
        rec.liftEnd = lift
        local belly = GetOffsetFromEntityInWorldCoords(heli, 0.0, 0.0, a.bellyZ + 0.0)
        local d = #(tp - belly)
        local up = tp.z - belly.z          -- the truck's middle over the belly (negative: under it, as it should be)
        local relUp = tv.z - hv.z          -- how fast it rises toward the chopper
        local apart = #(tv - hv)
        local mineT = NetworkGetEntityOwner(truck) == me
        local mineH = NetworkGetEntityOwner(heli) == me
        if d < rec.closest then rec.closest = d end
        if up > rec.highest then rec.highest = up end
        if relUp > rec.fastestUp then rec.fastestUp = relUp end
        if apart > rec.fastestApart then rec.fastestApart = apart end
        if #tv > rec.fastest then rec.fastest = #tv end
        if mineT then rec.truckMine = rec.truckMine + 1 end
        if mineH then rec.heliMine = rec.heliMine + 1 end
        if lastMine ~= nil and lastMine ~= mineT then
            rec.truckFlips = rec.truckFlips + 1
            if #rec.truckFlipAt < 30 then rec.truckFlipAt[#rec.truckFlipAt + 1] = { t = r2(t), mine = mineT } end
        end
        lastMine = mineT
        if a.seat and GetPedInVehicleSeat(truck, a.seat) == PlayerPedId() then rec.seatedFrames = rec.seatedFrames + 1 end
        if a.pilot and yes(GetIsVehicleEngineRunning(heli)) then rec.engineFrames = rec.engineFrames + 1 end
        if not rec.hitAt and d < NEAR_BELLY then rec.hitAt = { t = r2(t), d = r2(d), up = r2(up), relUp = r2(relUp) } end

        -- The ropes, as whip_rope has them on this game (refactor: GetRopeState; false where it says nothing). Each:
        -- { stretch, pull on the chopper (N), pull on the truck (N), tension (N), resting (1) }
        local ropes = false
        local pulling = false
        for i, id in ipairs(a.ropes) do
            local s = ropeState(id)
            local row = false
            if s then
                rec.engine = s.engine or rec.engine
                if not rec.ropeMass then rec.ropeMass = { heli = s.originMass or false, truck = s.tailMass or false } end
                if s.stretch > rec.stretchMax then rec.stretchMax = s.stretch end
                local p = math.max(s.originPull or 0.0, s.tailPull or 0.0)
                if p > rec.pullMax then rec.pullMax = p end
                if p > 0.0 then pulling = true end
                if (s.tension or 0.0) > rec.tensionMax then rec.tensionMax = s.tension end
                row = { r3(s.stretch), math.floor((s.originPull or 0.0) + 0.5), math.floor((s.tailPull or 0.0) + 0.5),
                        math.floor((s.tension or 0.0) + 0.5), s.resting and 1 or 0 }
            end
            if row or ropes then
                if not ropes then
                    ropes = {}
                    for j = 1, i - 1 do ropes[j] = false end
                end
                ropes[i] = row
            end
        end
        if pulling then rec.pullingFrames = rec.pullingFrames + 1 end

        -- The chopper against its path (the pilot's game, flying it): how far under it and off it the ropes dragged it
        local sink, off = false, false
        if fly and fly.want then
            sink = fly.want.z - hp.z
            local ox, oy = fly.want.x - hp.x, fly.want.y - hp.y
            off = math.sqrt(ox * ox + oy * oy)
            if sink > rec.sinkMax then rec.sinkMax = sink end
            if off > rec.offMax then rec.offMax = off end
        end
        if win and fly and fly.cmd then
            win.cmd, win.cmdT = win.cmd + fly.cmd * fdt, win.cmdT + fdt
        end

        if t >= nextSample then
            nextSample = nextSample + SAMPLE_S
            -- What each felt over the window just ended
            local felt, ah, cmd = false, false, false
            if win and t - win.t > 1e-3 then
                local dtw = t - win.t
                local aT = (tv - win.tv) / dtw
                local aH = (hv - win.hv) / dtw
                local upForce = mT * (aT.z + 9.81)
                felt = { math.floor(mT * aT.x + 0.5), math.floor(mT * aT.y + 0.5), math.floor(upForce + 0.5) }
                ah = v3(aH)
                if win.cmdT > 0 then cmd = v3(win.cmd / win.cmdT) end
                -- (only what this game moves is the truck's own motion; a copy of another game's is smoothed)
                if mineT and lift > 2.0 then
                    if upForce > rec.feltMax then rec.feltMax = upForce end
                    rec.feltSum, rec.feltN = rec.feltSum + upForce, rec.feltN + 1
                end
            end
            win = { t = t, tv = tv, hv = hv, cmd = vector3(0.0, 0.0, 0.0), cmdT = 0.0 }
            -- The pilot's hands on the chopper (the pilot's game): throttle, pitch, roll, yaw (-1..1)
            local ctl = false
            if a.pilot and GetHeliThrottleControl then
                ctl = { r2(GetHeliThrottleControl(heli)), r2(GetHeliPitchControl(heli)), r2(GetHeliRollControl(heli)),
                        r2(GetHeliYawControl(heli)) }
            end
            local rot = GetEntityRotation(truck, 2)
            rec.series[#rec.series + 1] = {
                t = r2(t), nt = GetNetworkTimeAccurate(),
                hp = v3(hp - start), hv = v3(hv), tp = v3(tp - start), tv = v3(tv), rot = { r2(rot.x), r2(rot.y) },
                d = r2(d), up = r2(up), own = mineT and 1 or 0, hown = mineH and 1 or 0, lift = r2(lift),
                fps = fdt > 0 and math.floor(1.0 / fdt + 0.5) or 0, ropes = ropes,
                felt = felt, ah = ah, cmd = cmd, sink = sink and r2(sink) or false, off = off and r2(off) or false, ctl = ctl,
            }
        end
    end

    function rec.done()
        local n = math.max(1, rec.frames)
        return {
            engine = rec.engine, frames = rec.frames, seconds = r2(rec.seconds), fps = rec.seconds > 0 and r2(rec.frames / rec.seconds) or 0,
            closest = r2(rec.closest), highest = r2(rec.highest), fastestUp = r2(rec.fastestUp), fastestApart = r2(rec.fastestApart),
            fastest = r2(rec.fastest), truckMineShare = r3(rec.truckMine / n), heliMineShare = r3(rec.heliMine / n),
            truckFlips = rec.truckFlips, truckFlipAt = rec.truckFlipAt, seatedShare = r3(rec.seatedFrames / n),
            stretchMax = r3(rec.stretchMax), pullMax = math.floor(rec.pullMax + 0.5), tensionMax = math.floor(rec.tensionMax + 0.5),
            pullingShare = r3(rec.pullingFrames / n), hitAt = rec.hitAt, liftMax = r2(rec.liftMax), liftEnd = r2(rec.liftEnd),
            massTruck = r2(rec.massTruck), massHeli = r2(rec.massHeli), ropeMass = rec.ropeMass,
            weightTruck = math.floor(rec.massTruck * 9.81 + 0.5),
            feltUpMax = math.floor(rec.feltMax + 0.5), feltUpMean = rec.feltN > 0 and math.floor(rec.feltSum / rec.feltN + 0.5) or false,
            sinkMax = r2(rec.sinkMax), offMax = r2(rec.offMax),
            -- (the pilot's game: the share of the run the chopper's engine ran; a run with it off is no flight)
            engineShare = a.pilot and r3(rec.engineFrames / n) or false,
            series = rec.series,
        }
    end
    return rec
end

--- The ropes on this game (whip_rope builds them a moment after the server makes them): waits for all of them where
--- GetRopeState says, else (main) a fixed moment.
local function ropesHere(a)
    if not a.hasState then Wait(1500) return true end
    return waitFor(function()
        for _, id in ipairs(a.ropes) do
            local s = ropeState(id)
            if not s or (a.engine and s.engine ~= a.engine) then return nil end
        end
        return true
    end, 15000) == true
end

--- How fast the path has the chopper go `t` seconds into the flight: along its heading and up (m/s), and how fast
--- it speeds up along it (m/s²). path = { { to = s (the leg ends), along = m/s at its end, up = m/s }, ... }: each
--- leg's speed along eases linearly from the last leg's to its own.
local function legSpeeds(path, t)
    local from, prevAlong = 0.0, 0.0
    for _, leg in ipairs(path) do
        if t < leg.to then
            local span = math.max(1e-3, leg.to - from)
            local k = (t - from) / span
            return prevAlong + (leg.along - prevAlong) * k, leg.up, (leg.along - prevAlong) / span
        end
        from, prevAlong = leg.to, leg.along
    end
    return prevAlong, 0.0, 0.0
end

-- FLOWN BY FORCE (a.fly == 'force'): the chopper pushed toward the path as a pilot flies it, with no more than a
-- heavy-lift chopper has to spare (its weight left out: gravity off, so these are what it has beyond hovering). The
-- pushes are impulses (ApplyForceToEntity, as whip_rope pushes), so the ropes' pull on it acts as in real flight: pulled
-- harder than it can push back, it is dragged off its path, and the record shows how far. (Flown on rails, its speed set
-- every frame, the first version of this test undid the ropes' pull on it every frame.)
local LIFT_SPARE = 9.81       -- m/s²: up, beyond hovering (1 g to spare)
local DROP_MOST = 9.81        -- m/s²: down
local SIDE_MOST = 8.0         -- m/s²: along and across
local TAU = 0.5               -- s: how quickly it closes on the speed it wants
local KP, KI = 0.8, 0.15      -- 1/s, 1/s²: back onto the path (where it should be, and what it has been off by)
local I_MOST = 5.0            -- m·s: the most the "off by" is kept
local IMPULSE_FELT = 0.5      -- (whip_rope's reckoning: a vehicle feels half of an impulse; the pull back onto the path
                              -- makes up any error in it)

--- The tester's game: the run. a = { heli, truck (netIds), ropes, start, bellyZ, path, seconds, settle, hasState,
--- engine, fly }. fly = 'manual': the tester flies it (a countdown, then it is let go with its engine running and its
--- own weight; the run only watched). 'force': pushed along the path with what a heavy-lift chopper has to spare.
--- 'rails': its speed set every frame along the path. The truck is always left to the ropes.
ASK.ropeLiftFly = function(a)
    local heli, truck = waitEntity(a.heli), waitEntity(a.truck)
    if not heli or not truck then return { error = 'the chopper or the truck is not on this game' } end
    if not ropesHere(a) then return { error = 'whip_rope never built the four ropes on this game' .. (a.engine and (' in ' .. a.engine) or '') } end
    Wait(math.floor((tonumber(a.settle) or 2.0) * 1000))
    own(heli)
    local heading = (tonumber(a.start.heading) or 0.0) + 0.0
    local r = math.rad(heading)
    local fx, fy = -math.sin(r), math.cos(r)
    local at = vector3(a.start.x + 0.0, a.start.y + 0.0, a.start.z + 0.0)
    local seconds = tonumber(a.seconds) or 30.0
    local manual = a.fly == 'manual'
    local byForce = a.fly == 'force'
    if manual then
        -- FLOWN BY THE TESTER: a countdown, then the chopper let go as GTA flies it (its engine running, its own
        -- weight), and the run only watched
        for left = COUNTDOWN_S, 1, -1 do
            notify(('Rope lift: take the controls. The chopper is let go in %d'):format(left), 1000)
            Wait(1000)
        end
        notify(('Fly it: recording %d s'):format(math.floor(seconds + 0.5)), 3000)
        SetVehicleEngineOn(heli, true, true, false)
        if SetHeliBladesFullSpeed then SetHeliBladesFullSpeed(heli) end
        if SetVehicleGravity then SetVehicleGravity(heli, true) end
        if SetEntityHasGravity then SetEntityHasGravity(heli, true) end
        FreezeEntityPosition(heli, false)
    else
        FreezeEntityPosition(heli, false)
        if SetVehicleGravity then SetVehicleGravity(heli, false) end
        if SetEntityHasGravity then SetEntityHasGravity(heli, false) end
    end
    local rec = recorder({ heli = a.heli, ropes = a.ropes, start = a.start, bellyZ = a.bellyZ, pilot = true }, heli, truck)
    -- (Flown by force, the engine is off: GTA's rotor lifts a chopper by itself every frame, and with its weight left out
    -- that lift would be on top of what it has to spare. Off, only the flying and the ropes push it; the blades stand.)
    if byForce then SetVehicleEngineOn(heli, false, true, true) end
    local t0 = GetGameTimer()
    local along, rise = 0.0, 0.0
    local ix, iy, iz = 0.0, 0.0, 0.0   -- what it has been off the path by, over time (m·s)
    local function clampI(v) return math.max(-I_MOST, math.min(I_MOST, v)) end
    local ok, err = pcall(function()
        while true do
            local t = (GetGameTimer() - t0) / 1000.0
            if t >= seconds then break end
            local fdt = GetFrameTime()
            if manual then
                rec.step(t, fdt, nil)
                Wait(0)
                goto continue
            end
            local va, vu, aa = legSpeeds(a.path, t)
            along, rise = along + va * fdt, rise + vu * fdt
            local want = at + vector3(fx * along, fy * along, rise)
            local p = GetEntityCoords(heli)
            local cmd = nil
            if byForce then
                local v = GetEntityVelocity(heli)
                local ex, ey, ez = want.x - p.x, want.y - p.y, want.z - p.z
                ix, iy, iz = clampI(ix + ex * fdt), clampI(iy + ey * fdt), clampI(iz + ez * fdt)
                -- the speed it wants (the path's, and back onto it), closed on over TAU, plus the path's own speeding up
                local wx = fx * va + ex * KP + ix * KI
                local wy = fy * va + ey * KP + iy * KI
                local wz = vu + ez * KP + iz * KI
                local cx = (wx - v.x) / TAU + fx * aa
                local cy = (wy - v.y) / TAU + fy * aa
                local cz = (wz - v.z) / TAU
                local side = math.sqrt(cx * cx + cy * cy)
                if side > SIDE_MOST then cx, cy = cx * SIDE_MOST / side, cy * SIDE_MOST / side end
                cz = math.max(-DROP_MOST, math.min(LIFT_SPARE, cz))
                local k = fdt / IMPULSE_FELT
                ApplyForceToEntity(heli, 1, cx * k, cy * k, cz * k, 0.0, 0.0, 0.0, 0, false, true, true, false, true)
                cmd = vector3(cx, cy, cz)
            else
                local k = 1.5   -- (1/s: back onto the path)
                SetEntityVelocity(heli, fx * va + (want.x - p.x) * k, fy * va + (want.y - p.y) * k, vu + (want.z - p.z) * k)
            end
            SetEntityRotation(heli, 0.0, 0.0, heading, 2, true)
            rec.step(t, fdt, { want = want, cmd = cmd })
            Wait(0)
            ::continue::
        end
    end)
    -- Held where it is now, whatever happened, so both players can be put down safely
    if yes(DoesEntityExist(heli)) then
        SetEntityVelocity(heli, 0.0, 0.0, 0.0)
        FreezeEntityPosition(heli, true)
    end
    if manual then notify('Rope lift: recorded. Putting you both back on the field', 3000) end
    local out = rec.done()
    -- (when the flight began, in the seconds of what was heard: ropeLiftListen)
    out.startedAt = heard and r2((t0 - heard.t0) / 1000.0) or false
    if not ok then out.error = 'the flight failed: ' .. tostring(err) end
    return out
end

--- The second player's game: the same run, watched from the truck's gun. a = { heli, truck, ropes, start, bellyZ,
--- seconds (to watch, from when the ropes are here), seat, hasState, engine }.
ASK.ropeLiftWatch = function(a)
    local heli, truck = waitEntity(a.heli), waitEntity(a.truck)
    if not heli or not truck then return { error = 'the chopper or the truck is not on this game' } end
    if not ropesHere(a) then return { error = 'whip_rope never built the four ropes on this game' .. (a.engine and (' in ' .. a.engine) or '') } end
    local rec = recorder({ heli = a.heli, ropes = a.ropes, start = a.start, bellyZ = a.bellyZ, seat = a.seat }, heli, truck)
    local seconds = tonumber(a.seconds) or 30.0
    local t0 = GetGameTimer()
    local ok, err = pcall(function()
        while true do
            local t = (GetGameTimer() - t0) / 1000.0
            if t >= seconds then break end
            rec.step(t, GetFrameTime())
            Wait(0)
        end
    end)
    local out = rec.done()
    out.startedAt = heard and r2((t0 - heard.t0) / 1000.0) or false
    if not ok then out.error = 'the watch failed: ' .. tostring(err) end
    return out
end
