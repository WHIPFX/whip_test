-- ============================================
-- Rope kit, the game's half — whip_rope's two engines compared (server/tests/92_rope.lua)
-- ============================================
--
-- What the rope module asks the tester's game: where two cars stand nose to tail with a gap between them, and a run —
-- the tester at the wheel of the front one with the throttle held (or nobody in either), the back one frozen where it
-- is (a snag) when asked — read every frame from whip_rope's own state (its GetRopeState export) and timed by
-- whip_core's /whipcost sections in whip_rope. And up in the air: the tester hanging off a rope under a chopper that
-- hovers or flies (ropeHang: how the ragdoll holds together), and a rope between two cars dropped across a rope
-- stretched between two points (ropeCatch). Every answer is plain data.

local ASK = DirectorKitAsk

local THROTTLE = 71     -- INPUT_VEH_ACCELERATE
local SAMPLE_S = 0.25   -- a line of the run's story every quarter second
local PAUSE_MS = 200    -- a moment for what was just made or done to settle before the next thing

--- A yes or no read, as true or false: some natives answer 1 and 0. nil stays nil.
local function yes(v)
    if v == nil then return nil end
    return v == true or v == 1
end

local function entityOfNet(net)
    if not net or not yes(NetworkDoesNetworkIdExist(net)) then return 0 end
    return NetworkGetEntityFromNetworkId(net) or 0
end

--- A model loaded (whip_core's LoadModel: it waits): its hash, or nil.
local function loadModel(name)
    local ok, hash = pcall(function() return exports.whip_core:LoadModel(name, 10000) end)
    return ok and hash or nil
end

--- whip_rope's state of a rope on this game, or nil.
local function ropeState(id)
    if not id then return nil end
    local ok, s = pcall(function() return exports.whip_rope:GetRopeState(id) end)
    if ok and type(s) == 'table' then return s end
    return nil
end

local function flat(v) return math.sqrt(v.x * v.x + v.y * v.y) end

--- Has this whip_rope the state export the module reads? (Older ones have not.)
ASK.ropeHas = function()
    local ok = pcall(function() return exports.whip_rope:GetRopeState(-1) end)
    return { ok = ok }
end

--- Where two cars stand nose to tail along `at.heading`: the front one's middle at `at`, the back one's nose `gap`
--- metres behind the front one's tail. { front = { x, y, z, heading }, back = { ... } }.
ASK.ropeLayout = function(a)
    local front, back = loadModel(a.front), loadModel(a.back)
    if not front then return { error = 'this game has no ' .. tostring(a.front) } end
    if not back then return { error = 'this game has no ' .. tostring(a.back) } end
    local fmin = GetModelDimensions(front)
    local _, bmax = GetModelDimensions(back)
    SetModelAsNoLongerNeeded(front)
    SetModelAsNoLongerNeeded(back)
    local h = (tonumber(a.at.heading) or 0.0) + 0.0
    local r = math.rad(h)
    local fx, fy = -math.sin(r), math.cos(r)
    local x, y, z = a.at.x + 0.0, a.at.y + 0.0, a.at.z + 0.0
    -- The front car's tail, then the back car's nose `gap` behind it, then its middle
    local tail = fmin.y
    local backMid = tail - (a.gap or 2.0) - bmax.y
    return {
        front = { x = x, y = y, z = z + 0.5, heading = h },
        back = { x = x + fx * backMid, y = y + fy * backMid, z = z + 0.5, heading = h },
    }
end

--- One run (see the top). a = { rope, front, back (netIds), engine, drive, throttle, freezeBack, freezeFront, settle,
--- seconds }. No rope (a baseline): the cars alone.
ASK.ropeRun = function(a)
    -- Each thing waited for until this game has it (ending as soon as it has), then PAUSE_MS more. A server's
    -- new car reaches this game a moment after the server has it.
    local front = waitFor(function() local e = entityOfNet(a.front) return e ~= 0 and yes(DoesEntityExist(e)) and e or nil end, 15000)
    local back = waitFor(function() local e = entityOfNet(a.back) return e ~= 0 and yes(DoesEntityExist(e)) and e or nil end, 15000)
    if not front or not back then
        return { error = ('the %s car never reached this game (netId %s)'):format(front and 'back' or 'front',
            tostring(front and a.back or a.front)) }
    end
    local ped = PlayerPedId()
    local seconds = tonumber(a.seconds) or 5.0
    Wait(PAUSE_MS)

    -- whip_rope's game has built the rope, in the engine asked for (the settings change reaches it a moment later)
    if a.rope then
        local s = waitFor(function()
            local st = ropeState(a.rope)
            return st and (not a.engine or st.engine == a.engine) and st or nil
        end, 15000)
        if not s then
            local st = ropeState(a.rope)
            return { error = st and ('the rope runs ' .. tostring(st.engine) .. ', not ' .. tostring(a.engine))
                or 'whip_rope never built the rope on this game' }
        end
        Wait(PAUSE_MS)
    end

    -- Both cars this game's to move (whip_rope pulls only what its game owns)
    for _, e in ipairs({ front, back }) do
        local deadline = GetGameTimer() + 6000
        while NetworkGetEntityOwner(e) ~= PlayerId() and GetGameTimer() < deadline do
            NetworkRequestControlOfEntity(e)
            Wait(100)
        end
    end
    local owned = { front = NetworkGetEntityOwner(front) == PlayerId(), back = NetworkGetEntityOwner(back) == PlayerId() }

    if a.freezeBack then FreezeEntityPosition(back, true) end
    if a.freezeFront then FreezeEntityPosition(front, true) end
    if a.drive then
        SetPedIntoVehicle(ped, front, -1)
        waitFor(function() return GetVehiclePedIsIn(ped, false) == front end, 5000)
        Wait(PAUSE_MS)
        -- The engine on, as a player turns it on (whip_core's ignition: the key is in it)
        ExecuteCommand('+whip_ignition_on')
        Wait(100)
        ExecuteCommand('-whip_ignition_on')
        waitFor(function() return yes(GetIsVehicleEngineRunning(front)) end, 5000)
        Wait(PAUSE_MS)
    end

    -- Settled: the rope lies where it fell, the cars on their wheels
    Wait(math.floor((tonumber(a.settle) or 2.0) * 1000))

    local engineOn = yes(GetIsVehicleEngineRunning(front)) == true
    local frontAt0, backAt0 = GetEntityCoords(front), GetEntityCoords(back)

    -- whip_rope's /whipcost sections for this run (lib/cost.lua answers the stop with its totals, at once)
    local report = nil
    local handler = AddEventHandler('whip_core:cost:reported', function(r)
        if type(r) == 'table' and r.resource == 'whip_rope' then report = r end
    end)
    TriggerEvent('whip_core:cost:started', { seconds = math.ceil(seconds) + 15 })

    local m = {
        frames = 0, time = 0.0,
        stretchMax = -1.0, stretchSum = 0.0, tensionMax = 0.0, tensionSum = 0.0,   -- (a slack rope's stretch is below 0)
        nodeSpeedSum = 0.0, nodeSpeedMax = 0.0, restFrames = 0, frontSpeedMax = 0.0, backSpeedMax = 0.0,
        frontRock = 0.0, backRock = 0.0, pullMax = 0.0, pullSum = 0.0, frontSpinMax = 0.0, backSpinMax = 0.0,
        pullGapMax = 0.0, frontFarthest = 0.0, frontBack = 0.0,
        restWhy = {},   -- [why it is not resting (whip_rope's own words), or 'resting'] = frames
        moves = {},     -- each time a node kept it from resting by moving: which, its move (mm), its height over ground
    }
    local lastMoveAt = nil
    local series = {}
    local last = nil
    local t0 = GetGameTimer()
    local nextSample = 0.0
    while GetGameTimer() - t0 < seconds * 1000 do
        if a.drive then SetControlNormal(0, THROTTLE, (tonumber(a.throttle) or 1.0) + 0.0) end
        local dt = GetFrameTime()
        local s = ropeState(a.rope)
        local fv, bv = GetEntityVelocity(front), GetEntityVelocity(back)
        local fs, bs = flat(fv), flat(bv)
        m.frames, m.time = m.frames + 1, m.time + dt
        if fs > m.frontSpeedMax then m.frontSpeedMax = fs end
        if bs > m.backSpeedMax then m.backSpeedMax = bs end
        m.frontRock = m.frontRock + (fv.x * fv.x + fv.y * fv.y + fv.z * fv.z)
        m.backRock = m.backRock + (bv.x * bv.x + bv.y * bv.y + bv.z * bv.z)
        -- How far the front car has come, and the most it was pulled back from its farthest (a car thrown back)
        local fdNow = flat(GetEntityCoords(front) - frontAt0)
        if fdNow > m.frontFarthest then m.frontFarthest = fdNow end
        if m.frontFarthest - fdNow > m.frontBack then m.frontBack = m.frontFarthest - fdNow end
        -- How fast each car turns about its upright (a car spun out by the rope)
        local fr, br = GetEntityRotationVelocity(front), GetEntityRotationVelocity(back)
        if math.abs(fr.z) > m.frontSpinMax then m.frontSpinMax = math.abs(fr.z) end
        if math.abs(br.z) > m.backSpinMax then m.backSpinMax = math.abs(br.z) end
        if s then
            last = s
            local pull = math.max(s.origin or 0.0, s.tail or 0.0)
            m.stretchSum = m.stretchSum + s.stretch
            if s.stretch > m.stretchMax then m.stretchMax = s.stretch end
            m.tensionSum = m.tensionSum + pull
            if pull > m.tensionMax then m.tensionMax = pull end
            -- What the cars are really pulled with (both engines' own figure for it)
            local given = math.max(s.originPull or s.origin or 0.0, s.tailPull or s.tail or 0.0)
            m.pullSum = m.pullSum + given
            if given > m.pullMax then m.pullMax = given end
            -- Both ends pulled: how far apart the two pulls are (a rope pulls each end as hard)
            local po, pt = s.originPull or 0.0, s.tailPull or 0.0
            if po > 0.0 and pt > 0.0 and math.abs(po - pt) > m.pullGapMax then m.pullGapMax = math.abs(po - pt) end
            m.nodeSpeedSum = m.nodeSpeedSum + s.nodeSpeed
            if s.nodeSpeed > m.nodeSpeedMax then m.nodeSpeedMax = s.nodeSpeed end
            if s.resting then m.restFrames = m.restFrames + 1 end
            local why = s.restWhy or 'not looked at yet'
            m.restWhy[why] = (m.restWhy[why] or 0) + 1
            local mv = s.restMoved
            if type(mv) == 'table' and mv.at ~= lastMoveAt and #m.moves < 80 then
                lastMoveAt = mv.at
                m.moves[#m.moves + 1] = {
                    t = math.floor((GetGameTimer() - t0) / 10 + 0.5) / 100,
                    node = mv.node, of = mv.of,
                    x = math.floor(mv.x * 10000 + 0.5) / 10, y = math.floor(mv.y * 10000 + 0.5) / 10,
                    z = math.floor(mv.z * 10000 + 0.5) / 10,
                    ground = mv.ground and math.floor(mv.ground * 10000 + 0.5) / 10 or false,
                }
            end
        end
        local t = (GetGameTimer() - t0) / 1000.0
        if t >= nextSample then
            nextSample = nextSample + SAMPLE_S
            local fp, bp = GetEntityCoords(front), GetEntityCoords(back)
            series[#series + 1] = {
                t = math.floor(t * 100 + 0.5) / 100,
                fd = math.floor(flat(fp - frontAt0) * 100 + 0.5) / 100,
                bd = math.floor(flat(bp - backAt0) * 100 + 0.5) / 100,
                fs = math.floor(fs * 100 + 0.5) / 100,
                bs = math.floor(bs * 100 + 0.5) / 100,
                st = s and math.floor(s.stretch * 1000 + 0.5) / 1000 or false,
                n = s and math.floor(math.max(s.origin or 0.0, s.tail or 0.0) + 0.5) or false,
                pull = s and math.floor(math.max(s.originPull or 0.0, s.tailPull or 0.0) + 0.5) or false,
                spin = math.floor(math.abs(GetEntityRotationVelocity(front).z) * 100 + 0.5) / 100,
                ns = s and math.floor(s.nodeSpeed * 100 + 0.5) / 100 or false,
                rest = s and s.resting or false,
            }
        end
        Wait(0)
    end

    TriggerEvent('whip_core:cost:stopped', {})
    RemoveEventHandler(handler)

    local frontAt, backAt = GetEntityCoords(front), GetEntityCoords(back)
    local n = math.max(1, m.frames)
    local out = {
        engine = last and last.engine or false,
        look = last and last.look or false,
        owned = owned,
        engineOn = engineOn,
        frames = m.frames,
        seconds = m.time,
        fps = m.time > 0 and m.frames / m.time or 0.0,
        frontMoved = flat(frontAt - frontAt0),
        backMoved = flat(backAt - backAt0),
        frontSpeedEnd = flat(GetEntityVelocity(front)),
        backSpeedEnd = flat(GetEntityVelocity(back)),
        frontSpeedMax = m.frontSpeedMax,
        backSpeedMax = m.backSpeedMax,
        frontRock = math.sqrt(m.frontRock / n),
        backRock = math.sqrt(m.backRock / n),
        stretchMax = m.stretchMax,
        stretchMean = m.stretchSum / n,
        tensionMax = m.tensionMax,
        tensionMean = m.tensionSum / n,
        pullMax = m.pullMax,
        pullMean = m.pullSum / n,
        frontSpinMax = m.frontSpinMax,
        backSpinMax = m.backSpinMax,
        pullGapMax = m.pullGapMax,
        frontBack = m.frontBack,
        nodeSpeedMean = m.nodeSpeedSum / n,
        nodeSpeedMax = m.nodeSpeedMax,
        restShare = m.restFrames / n,
        -- Why it was not resting, each reason's share of the frames; what last woke it, and how often
        restWhy = (function()
            local out = {}
            for why, frames in pairs(m.restWhy) do out[why] = math.floor(frames / n * 1000 + 0.5) / 1000 end
            return out
        end)(),
        moves = m.moves,
        wokeWhy = last and last.wokeWhy or false,
        wokeCount = last and last.wokeCount or 0,
        masses = last and { origin = last.originMass, tail = last.tailMass } or false,
        series = series,
    }
    -- The cost: microseconds a game frame, each section and all of whip_rope's frame; and what it made for Lua's
    -- collector a second
    if report and type(report.ms) == 'table' then
        local sections = {}
        for name, ms in pairs(report.ms) do
            sections[name] = math.floor(ms * 1000.0 / n * 10 + 0.5) / 10
        end
        out.sections = sections
        out.costUs = sections['rope: frame, everything'] or 0.0
        if type(report.memory) == 'table' and tonumber(report.memory.kb) and (tonumber(report.memory.seconds) or 0) > 0 then
            out.kbPerSecond = report.memory.kb / report.memory.seconds
        end
    else
        out.costUs = false
    end

    -- Out of the car (warped), the snag let go
    if a.drive and GetVehiclePedIsIn(ped, false) == front then
        TaskLeaveVehicle(ped, front, 16)
        waitFor(function() return GetVehiclePedIsIn(ped, false) == 0 end, 5000)
        Wait(PAUSE_MS)
    end
    if a.freezeBack then FreezeEntityPosition(back, false) end
    if a.freezeFront then FreezeEntityPosition(front, false) end
    return out
end

-- ============================================
-- Up in the air: a player hanging under a chopper, and a rope caught by another
-- ============================================

local R_HAND, PELVIS, L_FOOT, R_FOOT = 57005, 11816, 14201, 52301
-- A body that has come apart, as a hang reads one: the hand this far from its node on the rope (torn off it), or the
-- pelvis or a foot this far from the hand (hanging by one hand a person reaches about 1.3 m from hand to pelvis and
-- 2.3 m to a foot: past these the ragdoll is stretched) for MESS_SECONDS in a row. Shorter, from MESS_FRAMES frames
-- in a row, a slip: counted and kept (one of 10 frames at 33 m/s, the hand back on the rope at once, came apart before)
local TORN_TIE, TORN_PELVIS, TORN_FOOT, MESS_FRAMES, MESS_SECONDS = 1.0, 1.6, 2.8, 3, 0.25
local SPEED_BAND = 5.0   -- m/s: a flying hang's numbers kept for each band of the chopper's speed

local function r2(v) return math.floor(v * 100 + 0.5) / 100 end

--- This game's to move (whip_rope pulls only what its game owns, and only the owner moves it where it is asked).
local function own(e)
    local deadline = GetGameTimer() + 6000
    while NetworkGetEntityOwner(e) ~= PlayerId() and GetGameTimer() < deadline do
        NetworkRequestControlOfEntity(e)
        Wait(50)
    end
    return NetworkGetEntityOwner(e) == PlayerId()
end

--- A vehicle held still where it was asked: frozen at `at` (x, y, z, heading).
local function holdAt(e, at)
    FreezeEntityPosition(e, true)
    SetEntityCoordsNoOffset(e, at.x + 0.0, at.y + 0.0, at.z + 0.0, false, false, false)
    SetEntityHeading(e, (tonumber(at.heading) or 0.0) + 0.0)
    SetEntityVelocity(e, 0.0, 0.0, 0.0)
end

--- The tester held in the air at `at` (frozen), facing along its heading.
local function holdTester(at)
    local ped = PlayerPedId()
    FreezeEntityPosition(ped, true)
    SetEntityCoordsNoOffset(ped, at.x + 0.0, at.y + 0.0, at.z + 0.0, false, false, false)
    SetEntityHeading(ped, (tonumber(at.heading) or 0.0) + 0.0)
end

-- A still camera on what is tested up in the air (the catch): made once, aimed once (its angle worked out here, not
-- a look-at the game updates), nothing done for it every frame. Taken down with the tester (putDown).
local stillCam = nil

--- The still camera at `c` (x, y, z), looking at c.tx, c.ty, c.tz, c.fov wide.
local function camOn(c)
    if stillCam or type(c) ~= 'table' then return end
    local dx, dy, dz = c.tx - c.x, c.ty - c.y, c.tz - c.z
    local yaw = math.deg(math.atan(-dx, dy))
    local pitch = math.deg(math.atan(dz, math.sqrt(dx * dx + dy * dy)))
    stillCam = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', c.x + 0.0, c.y + 0.0, c.z + 0.0, pitch, 0.0, yaw,
        (tonumber(c.fov) or 50.0) + 0.0, true, 2)
    RenderScriptCams(true, false, 0, true, true)
end

--- The still camera kept on `entity` from now on, by the game (a car that falls out of sight otherwise): aimed once,
--- nothing done for it every frame.
local function camFollow(entity)
    if stillCam and entity and yes(DoesEntityExist(entity)) then PointCamAtEntity(stillCam, entity, 0.0, 0.0, 0.0, true) end
end

local function camOff()
    if not stillCam then return end
    RenderScriptCams(false, false, 0, true, true)
    DestroyCam(stillCam, false)
    stillCam = nil
end

-- (whip_test stopped mid-run: the game's own camera back)
AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() then camOff() end
end)

--- The tester back on the ground at `at`, on their feet, whatever happened up there (the still camera off).
local function putDown(at)
    camOff()
    local ped = PlayerPedId()
    ClearPedTasksImmediately(ped)
    FreezeEntityPosition(ped, true)
    local x, y, z = at.x + 0.0, at.y + 0.0, at.z + 0.0
    RequestCollisionAtCoord(x, y, z)
    SetEntityCoordsNoOffset(ped, x, y, z + 1.0, false, false, false)
    SetEntityHeading(ped, (tonumber(at.heading) or 0.0) + 0.0)
    Wait(PAUSE_MS)
    local found, gz = GetGroundZFor_3dCoord(x, y, z + 50.0, false)
    if found then SetEntityCoordsNoOffset(ped, x, y, gz + 1.0, false, false, false) end
    Wait(PAUSE_MS)
    FreezeEntityPosition(ped, false)
end

--- whip_rope's /whipcost sections from now (lib/cost.lua answers the stop with its totals, at once).
local function costFrom(seconds)
    local box = {}
    box.handler = AddEventHandler('whip_core:cost:reported', function(r)
        if type(r) == 'table' and r.resource == 'whip_rope' then box.report = r end
    end)
    TriggerEvent('whip_core:cost:started', { seconds = math.ceil(seconds) + 15 })
    return box
end

--- ...to now: whip_rope's whole frame (microseconds a game frame) and each section, or false.
local function costTo(box, frames)
    TriggerEvent('whip_core:cost:stopped', {})
    RemoveEventHandler(box.handler)
    local report = box.report
    if not (report and type(report.ms) == 'table') then return false, nil end
    local sections = {}
    for name, ms in pairs(report.ms) do
        sections[name] = math.floor(ms * 1000.0 / math.max(1, frames) * 10 + 0.5) / 10
    end
    return sections['rope: frame, everything'] or 0.0, sections
end

local function bone(ped, id) return GetPedBoneCoords(ped, id, 0.0, 0.0, 0.0) end

--- How far `p` is from the way from `a` to `b`. (The hand is where the game's last physics step put it, the node where
--- whip_rope has it this frame, maybe a frame on: at 50 m/s and 60 fps that alone is 0.8 m. Measured against the node's
--- way over the last frame, a frame either way is no tear.)
local function offWay(p, a, b)
    local ab = b - a
    local len2 = ab.x * ab.x + ab.y * ab.y + ab.z * ab.z
    if len2 < 1e-8 then return #(p - a) end
    local ap = p - a
    local k = math.max(0.0, math.min(1.0, (ap.x * ab.x + ap.y * ab.y + ap.z * ab.z) / len2))
    return #(p - (a + ab * k))
end

--- The hang, read every frame while the chopper hovers or flies (ASK.ropeHang).
local function measureHang(a, heli, ped)
    local mv = a.move
    local total = mv and ((tonumber(mv.ramp) or 20.0) + (tonumber(mv.hold) or 4.0)) or (tonumber(a.seconds) or 6.0)
    local top = mv and (tonumber(mv.top) or 50.0) or 0.0
    local ramp = mv and math.max(0.1, tonumber(mv.ramp) or 20.0) or 1.0
    local heading = (tonumber(a.at.heading) or 0.0) + 0.0
    local r = math.rad(heading)
    local fx, fy = -math.sin(r), math.cos(r)
    local first = exports.whip_rope:GetHangState() or {}
    local rearmed0, retied0 = first.rearmed or 0, first.retied or 0
    if mv then
        -- Flown as a pilot holds a course: no gravity, its speed set every frame (the rope's pull on it undone)
        FreezeEntityPosition(heli, false)
        if SetVehicleGravity then SetVehicleGravity(heli, false) end
        if SetEntityHasGravity then SetEntityHasGravity(heli, false) end
    end

    local cost = costFrom(total)
    local m = {
        frames = 0, time = 0.0, hanging = 0, tieSum = 0.0, tieMax = 0.0, pelvisMax = 0.0, footMax = 0.0, relMax = 0.0,
        messFrames = 0, messRun = 0, messRunS = 0.0, messFrom = nil, messAt = false, speedMax = 0.0, slips = {},
        slipCount = 0,
        stretchMax = -1.0, nodeSpeedSum = 0.0, nodeSpeedMax = 0.0, letGoAt = false,
    }
    local bands, series = {}, {}
    local offFrames = 0
    local lastNode = nil   -- the hang's node last frame
    local t0 = GetGameTimer()
    local nextSample = 0.0
    while true do
        local t = (GetGameTimer() - t0) / 1000.0
        if t >= total then break end
        if mv then
            local want = top * math.min(1.0, t / ramp)
            SetEntityVelocity(heli, fx * want, fy * want, 0.0)
            SetEntityRotation(heli, 0.0, 0.0, heading, 2, true)
        end
        local fdt = GetFrameTime()
        m.frames, m.time = m.frames + 1, m.time + fdt
        local hv = GetEntityVelocity(heli)
        local speed = #hv
        if speed > m.speedMax then m.speedMax = speed end
        local h = exports.whip_rope:GetHangState()
        local tie, pelvis, foot, rel = nil, nil, nil, nil   -- (none while off the rope)
        if type(h) == 'table' and h.hanging then
            offFrames = 0
            m.hanging = m.hanging + 1
            local body = h.body
            if not (body and body ~= 0 and yes(DoesEntityExist(body))) then body = ped end
            local hand = bone(body, R_HAND)
            local np = h.nodePos and vector3(h.nodePos.x, h.nodePos.y, h.nodePos.z) or hand
            tie = offWay(hand, lastNode or np, np)
            lastNode = np
            pelvis = #(bone(body, PELVIS) - hand)
            foot = math.max(#(bone(body, L_FOOT) - hand), #(bone(body, R_FOOT) - hand))
            rel = #(GetEntityVelocity(body) - hv)
            m.tieSum = m.tieSum + tie
            if tie > m.tieMax then m.tieMax = tie end
            if pelvis > m.pelvisMax then m.pelvisMax = pelvis end
            if foot > m.footMax then m.footMax = foot end
            if rel > m.relMax then m.relMax = rel end
            local why = (tie > TORN_TIE and 'the hand off the rope') or (pelvis > TORN_PELVIS and 'the body stretched (hand to pelvis)')
                or (foot > TORN_FOOT and 'the body stretched (hand to feet)') or nil
            if why then
                m.messFrames, m.messRun, m.messRunS = m.messFrames + 1, m.messRun + 1, m.messRunS + fdt
                if not m.messFrom then
                    m.messFrom = { t = r2(t), speed = r2(speed), why = why, tie = r2(tie), pelvis = r2(pelvis), foot = r2(foot), rel = r2(rel) }
                end
                if m.messRunS >= MESS_SECONDS and not m.messAt then m.messAt = m.messFrom end
            else
                -- A run that ended before it came apart: a slip
                if m.messRun >= MESS_FRAMES and m.messRunS < MESS_SECONDS and m.messFrom then
                    m.slipCount = m.slipCount + 1
                    if #m.slips < 20 then
                        local s = m.messFrom
                        m.slips[#m.slips + 1] = { t = s.t, speed = s.speed, why = s.why, tie = s.tie, seconds = r2(m.messRunS * 1000) / 1000 }
                    end
                end
                m.messRun, m.messRunS, m.messFrom = 0, 0.0, nil
            end
            -- By the chopper's speed (each band of SPEED_BAND m/s): the worst of each
            local key = tostring(math.floor(speed / SPEED_BAND) * SPEED_BAND)
            local b = bands[key]
            if not b then b = { frames = 0, tie = 0.0, pelvis = 0.0, foot = 0.0, rel = 0.0, mess = 0 } bands[key] = b end
            b.frames = b.frames + 1
            if tie > b.tie then b.tie = r2(tie) end
            if pelvis > b.pelvis then b.pelvis = r2(pelvis) end
            if foot > b.foot then b.foot = r2(foot) end
            if rel > b.rel then b.rel = r2(rel) end
            if why then b.mess = b.mess + 1 end
        else
            -- Off the rope (the game let them go): the run ends a moment later
            offFrames = offFrames + 1
            if offFrames >= 30 then m.letGoAt = { t = r2(t), speed = r2(speed) } break end
        end
        local s = ropeState(a.rope)
        if s then
            if s.stretch > m.stretchMax then m.stretchMax = s.stretch end
            m.nodeSpeedSum = m.nodeSpeedSum + s.nodeSpeed
            if s.nodeSpeed > m.nodeSpeedMax then m.nodeSpeedMax = s.nodeSpeed end
        end
        if t >= nextSample then
            nextSample = nextSample + SAMPLE_S
            series[#series + 1] = {
                t = r2(t), v = r2(speed), tie = tie and r2(tie) or false, pelvis = pelvis and r2(pelvis) or false,
                foot = foot and r2(foot) or false, rel = rel and r2(rel) or false,
                st = s and math.floor(s.stretch * 1000 + 0.5) / 1000 or false, ns = s and r2(s.nodeSpeed) or false,
            }
        end
        Wait(0)
    end
    local costUs, sections = costTo(cost, m.frames)

    local last = exports.whip_rope:GetHangState() or {}
    local s = ropeState(a.rope)
    local n = math.max(1, m.frames)
    return {
        engine = s and s.engine or false,
        frames = m.frames, seconds = m.time, fps = m.time > 0 and m.frames / m.time or 0.0,
        ownBody = first.ownBody == true, tied = first.tied == true, point = first.point or false,
        speedMax = m.speedMax,
        hangingShare = m.hanging / n,
        tieMean = m.tieSum / math.max(1, m.hanging), tieMax = m.tieMax,
        pelvisMax = m.pelvisMax, footMax = m.footMax, relMax = m.relMax,
        messAt = m.messAt, messShare = m.messFrames / n, letGoAt = m.letGoAt,
        slipCount = m.slipCount, slips = m.slips,
        rearmed = math.max(0, (last.rearmed or rearmed0) - rearmed0),
        retied = math.max(0, (last.retied or retied0) - retied0),
        stretchMax = m.stretchMax,
        nodeSpeedMean = m.nodeSpeedSum / n, nodeSpeedMax = m.nodeSpeedMax,
        costUs = costUs, sections = sections,
        bands = bands, series = series,
    }
end

--- A player hanging under a chopper (server/tests/92_rope.lua). a = { rope, heli (netId), at (where it hovers: x, y,
--- z, heading), engine, settle (s for the rope to hang straight), seconds (hovering), move = { top (m/s), ramp (s to
--- reach it), hold (s at it) } (flying ahead along its heading), home (where the tester is put down after) }. Hangs the
--- tester off the rope as its Hang prompt does (whip_rope's HangOnRope), a few nodes above its end.
ASK.ropeHang = function(a)
    local ped = PlayerPedId()
    local at = a.at
    -- The tester beside where it hovers, held there while it is set up
    holdTester({ x = at.x + 6.0, y = at.y, z = at.z - 4.0, heading = at.heading })
    local heli = waitFor(function() local e = entityOfNet(a.heli) return e ~= 0 and yes(DoesEntityExist(e)) and e or nil end, 15000)
    if not heli then putDown(a.home) return { error = 'the chopper never reached this game' } end
    local owned = own(heli)
    holdAt(heli, at)
    SetVehicleEngineOn(heli, true, true, false)
    if SetHeliBladesFullSpeed then SetHeliBladesFullSpeed(heli) end

    local s = waitFor(function()
        local st = ropeState(a.rope)
        return st and st.engine == a.engine and st or nil
    end, 15000)
    if not s then putDown(a.home) return { error = 'whip_rope never built the rope on this game in ' .. tostring(a.engine) } end
    -- It hangs straight down under the chopper
    Wait(math.floor((tonumber(a.settle) or 2.0) * 1000))

    local node = math.max(2, s.nodes - 2)
    local np = exports.whip_rope:GetRopeNode(a.rope, node)
    if type(np) ~= 'table' then putDown(a.home) return { error = 'no node ' .. node .. ' on the rope here' } end
    -- The tester at that node (the server checks they are near the rope), then on it
    SetEntityCoordsNoOffset(ped, np.x, np.y, np.z - 0.3, false, false, false)
    Wait(400)
    FreezeEntityPosition(ped, false)
    local ok, why = exports.whip_rope:HangOnRope(a.rope, node)
    if not ok then putDown(a.home) return { error = 'whip_rope would not hang the tester: ' .. tostring(why) } end
    local hs = waitFor(function()
        local h = exports.whip_rope:GetHangState()
        return type(h) == 'table' and h.hanging and (h.tied or not h.ownBody) and h or nil
    end, 8000)
    if not hs then
        pcall(function() exports.whip_rope:LetGoOfRope() end)
        putDown(a.home)
        return { error = 'the tester never hung on the rope (the server refused, or the ragdoll was never tied)' }
    end
    Wait(PAUSE_MS)

    local done, m = pcall(measureHang, a, heli, ped)
    -- Whatever happened: the chopper stopped where it is, the tester off the rope and on the ground
    if yes(DoesEntityExist(heli)) then
        SetEntityVelocity(heli, 0.0, 0.0, 0.0)
        FreezeEntityPosition(heli, true)
    end
    pcall(function() exports.whip_rope:LetGoOfRope() end)
    Wait(0)
    putDown(a.home)
    if not done then return { error = 'the run failed: ' .. tostring(m) } end
    m.owned = owned
    m.node = node
    return m
end

--- The catch, read every frame from the let-go (ASK.ropeCatch).
local function measureCatch(a, cars)
    local seconds = tonumber(a.seconds) or 10.0
    local lowerZ = tonumber(a.lowerZ) or 0.0
    local cost = costFrom(seconds)
    -- Let go as whip_core's noclip lets a car go (client/freecam.lua letGoCar): unfrozen alone a car hangs where it was,
    -- in the air too (the game leaves a frozen car's physics asleep); woken, and a small push down starts the fall
    for i = 1, 2 do
        FreezeEntityPosition(cars[i], false)
        ActivatePhysics(cars[i])
        SetEntityVelocity(cars[i], 0.0, 0.0, -0.01)
    end
    camFollow(cars[1])
    local m = {
        frames = 0, time = 0.0, lowest = math.huge, onFrames = 0, wasOn = false, onAt = false, offAt = false,
        stoppedAt = false, lowerStretchMax = -1.0, upperStretchMax = -1.0, pullMax = 0.0, nodeSpeedMax = 0.0,
        nodeSpeedSum = 0.0, spinMax = 0.0,
    }
    local series = {}
    local t0 = GetGameTimer()
    local nextSample = 0.0
    local on = false
    while true do
        local t = (GetGameTimer() - t0) / 1000.0
        if t >= seconds then break end
        m.frames, m.time = m.frames + 1, m.time + GetFrameTime()
        local p1, p2 = GetEntityCoords(cars[1]), GetEntityCoords(cars[2])
        local v1, v2 = GetEntityVelocity(cars[1]), GetEntityVelocity(cars[2])
        if p1.z < m.lowest then m.lowest = p1.z end
        if p2.z < m.lowest then m.lowest = p2.z end
        -- (Let go at all: falling)
        if not m.fellAt and (v1.z < -1.0 or v2.z < -1.0) then m.fellAt = r2(t) end
        for i = 1, 2 do
            local w = GetEntityRotationVelocity(cars[i])
            local spin = #w
            if spin > m.spinMax then m.spinMax = spin end
        end
        local l, u = ropeState(a.lower), ropeState(a.upper)
        on = u and u.onOtherRope == true or false
        if on then
            m.onFrames = m.onFrames + 1
            if not m.wasOn then m.onAt = r2(t) end
            m.wasOn = true
        elseif m.wasOn and not m.offAt then
            m.offAt = r2(t)
        end
        -- Caught: on the other rope, and neither car falling any more
        if m.wasOn and not m.stoppedAt and v1.z > -1.0 and v2.z > -1.0 then m.stoppedAt = r2(t) end
        if l then
            if l.stretch > m.lowerStretchMax then m.lowerStretchMax = l.stretch end
            if l.nodeSpeedMax > m.nodeSpeedMax then m.nodeSpeedMax = l.nodeSpeedMax end
        end
        if u then
            if u.stretch > m.upperStretchMax then m.upperStretchMax = u.stretch end
            if u.nodeSpeedMax > m.nodeSpeedMax then m.nodeSpeedMax = u.nodeSpeedMax end
            m.nodeSpeedSum = m.nodeSpeedSum + u.nodeSpeed
            local pull = math.max(u.originPull or 0.0, u.tailPull or 0.0)
            if pull > m.pullMax then m.pullMax = pull end
        end
        if t >= nextSample then
            nextSample = nextSample + SAMPLE_S
            series[#series + 1] = {
                t = r2(t), z1 = r2(p1.z - lowerZ), z2 = r2(p2.z - lowerZ), vz1 = r2(v1.z), vz2 = r2(v2.z), on = on,
                lst = l and math.floor(l.stretch * 1000 + 0.5) / 1000 or false,
                ust = u and math.floor(u.stretch * 1000 + 0.5) / 1000 or false,
                pull = u and math.floor(math.max(u.originPull or 0.0, u.tailPull or 0.0) + 0.5) or false,
            }
        end
        Wait(0)
    end
    local costUs, sections = costTo(cost, m.frames)

    local p1, p2 = GetEntityCoords(cars[1]), GetEntityCoords(cars[2])
    local v1, v2 = GetEntityVelocity(cars[1]), GetEntityVelocity(cars[2])
    local l, u = ropeState(a.lower), ropeState(a.upper)
    local n = math.max(1, m.frames)
    return {
        engine = u and u.engine or (l and l.engine) or false,
        frames = m.frames, seconds = m.time, fps = m.time > 0 and m.frames / m.time or 0.0,
        -- Heights below the stretched rope (m): each car's at the end, and the lowest either reached
        below1 = lowerZ - p1.z, below2 = lowerZ - p2.z, lowestBelow = lowerZ - m.lowest,
        apart = math.abs(p1.z - p2.z),
        speedEnd = math.max(#v1, #v2),
        -- How far under the stretched rope the lower car hangs at the end
        depth = lowerZ - math.min(p1.z, p2.z),
        released = m.fellAt ~= nil and m.fellAt ~= false, fellAt = m.fellAt or false,
        onShare = m.onFrames / n, onAt = m.onAt, offAt = m.offAt, onEnd = on, stoppedAt = m.stoppedAt,
        -- Caught: on the stretched rope at the end, neither car falling (swinging, they may still move sideways), nowhere
        -- near the ground 100 m down (how far under it they hang, and how level, are their own checks)
        caught = m.wasOn and on and math.max(math.abs(v1.z), math.abs(v2.z)) < 1.0 and (lowerZ - math.min(p1.z, p2.z)) < 80.0,
        fallEnd = math.max(math.abs(v1.z), math.abs(v2.z)),
        lowerStretchMax = m.lowerStretchMax, upperStretchMax = m.upperStretchMax,
        lowerStretchEnd = l and l.stretch or false, upperStretchEnd = u and u.stretch or false,
        pullMax = m.pullMax, nodeSpeedMax = m.nodeSpeedMax, nodeSpeedMean = m.nodeSpeedSum / n, spinMax = m.spinMax,
        costUs = costUs, sections = sections,
        series = series,
    }
end

--- A rope between two cars held up in the air, dropped across a rope stretched between two points
--- (server/tests/92_rope.lua). a = { lower, upper (rope ids), cars = { netId, netId }, at = { where each car is
--- held: x, y, z, heading }, view (where the tester is held meanwhile), cam (the still camera: x, y, z, tx, ty, tz,
--- fov), lowerZ (the stretched rope's height), engine, settle, seconds, home }. Once both ropes are here in the engine
--- asked for, the upper one tied to both cars, and the stretched one settled straight: the cars let go.
--- The catch's two cars held where they go (frozen, this game's), and the tester at the camera, BEFORE either rope is
--- made (the server asks this, then makes the ropes): a car made in the air falls from the moment it is, and a rope tied
--- to two cars already below the stretched one was laid out under it, and lifted back up hooked under it (in game, 3
--- Dec: it fell away at once). a = { cars, at, view, cam, home }. { owned = { one, two } }, or { error }.
ASK.ropeHoldCars = function(a)
    holdTester(a.view)
    camOn(a.cam)
    local cars = {}
    for i = 1, #a.cars do
        local e = waitFor(function() local x = entityOfNet(a.cars[i]) return x ~= 0 and yes(DoesEntityExist(x)) and x or nil end, 15000)
        if not e then putDown(a.home) return { error = ('car %d never reached this game'):format(i) } end
        cars[i] = e
    end
    local owned = {}
    for i = 1, #cars do
        owned[i] = own(cars[i])
        holdAt(cars[i], a.at[i])
    end
    Wait(PAUSE_MS)
    return { owned = owned }
end

--- HOW MUCH OF A PUSH A CAR IN THE AIR FEELS, by way of pushing it (server/tests/92_rope.lua's push). A car hanging
--- still from a rope felt 42% of the rope's pull, pushed every frame or 120 times a second alike: not how often, but
--- how. The car is let go in the air and, each frame, pushed up by just what gravity takes from it that frame (g x the
--- frame's time), one way at a time: pushed fully, it hangs where it is; the share it feels is 1 - its fall over the
--- free fall's. whip_rope's own way (client/physics.lua push: the speed change in the car's own axes from
--- GetEntityMatrix, an impulse with the up vector ignored, scaled by its mass) first. Also: does GetEntityMatrix give
--- forward, right, up in that order (whip_rope reads them so)? a = { car, at, view, cam, home }
local PUSH_RUN_S, PUSH_FROM_S = 1.2, 0.2
local PUSH_WAYS = {
    { id = 'whip_rope', label = 'whip_rope\'s: own axes, impulse, up vector ignored', push = function(car, dv)
        local fwd, right, up = GetEntityMatrix(car)
        ApplyForceToEntity(car, 1, dv * right.z, dv * fwd.z, dv * up.z, 0.0, 0.0, 0.0, 0, true, true, true, false, true)
    end },
    -- XPBD's since 3 Dec: the same, twice as much (a car feels half: whip_rope's Rope.Phys.IMPULSE_FELT)
    { id = 'xpbd', label = 'XPBD\'s: the same, twice as much (felt whole)', push = function(car, dv)
        local fwd, right, up = GetEntityMatrix(car)
        local k = 2.0 * dv
        ApplyForceToEntity(car, 1, k * right.z, k * fwd.z, k * up.z, 0.0, 0.0, 0.0, 0, true, true, true, false, true)
    end },
    { id = 'own_up', label = 'own axes, impulse, up vector kept', push = function(car, dv)
        local fwd, right, up = GetEntityMatrix(car)
        ApplyForceToEntity(car, 1, dv * right.z, dv * fwd.z, dv * up.z, 0.0, 0.0, 0.0, 0, true, false, true, false, true)
    end },
    { id = 'world', label = 'world axes, impulse', push = function(car, dv)
        ApplyForceToEntity(car, 1, 0.0, 0.0, dv, 0.0, 0.0, 0.0, 0, false, true, true, false, true)
    end },
    { id = 'world_up', label = 'world axes, impulse, up vector kept', push = function(car, dv)
        ApplyForceToEntity(car, 1, 0.0, 0.0, dv, 0.0, 0.0, 0.0, 0, false, false, true, false, true)
    end },
    { id = 'com', label = 'at its centre of mass, impulse', push = function(car, dv)
        ApplyForceToEntityCenterOfMass(car, 1, 0.0, 0.0, dv, false, false, true, false)
    end },
    { id = 'speed', label = 'its speed set', push = function(car, dv)
        local v = GetEntityVelocity(car)
        SetEntityVelocity(car, v.x, v.y, v.z + dv)
    end },
    { id = 'none', label = 'not pushed (the free fall)', push = function() end },
}

ASK.ropePushTest = function(a)
    holdTester(a.view)
    camOn(a.cam)
    local car = waitFor(function() local x = entityOfNet(a.car) return x ~= 0 and yes(DoesEntityExist(x)) and x or nil end, 15000)
    if not car then putDown(a.home) return { error = 'the car never reached this game' } end
    local owned = own(car)
    holdAt(car, a.at)
    Wait(PAUSE_MS)
    -- GetEntityMatrix's order, against the car's forward
    local f, r = GetEntityMatrix(car)
    local fw = GetEntityForwardVector(car)
    local matrix = { firstIsForward = r2(f.x * fw.x + f.y * fw.y + f.z * fw.z), secondIsForward = r2(r.x * fw.x + r.y * fw.y + r.z * fw.z) }

    local ways = {}
    local done, err = pcall(function()
        for _, way in ipairs(PUSH_WAYS) do
            holdAt(car, a.at)
            Wait(PAUSE_MS)
            FreezeEntityPosition(car, false)
            ActivatePhysics(car)
            SetEntityVelocity(car, 0.0, 0.0, -0.01)
            local t0, v0, t1, v1, frames = GetGameTimer(), nil, nil, nil, 0
            while true do
                local t = (GetGameTimer() - t0) / 1000.0
                if t >= PUSH_RUN_S then break end
                way.push(car, 9.81 * GetFrameTime())
                local vz = GetEntityVelocity(car).z
                if t >= PUSH_FROM_S then
                    if not v0 then v0, t1 = vz, t end
                    v1 = vz
                    frames = frames + 1
                end
                Wait(0)
            end
            local span = (GetGameTimer() - t0) / 1000.0 - (t1 or PUSH_FROM_S)
            ways[#ways + 1] = { id = way.id, label = way.label, frames = frames,
                accel = (v0 and v1 and span > 0) and math.floor((v1 - v0) / span * 1000 + 0.5) / 1000 or false }
        end
    end)
    holdAt(car, a.at)
    putDown(a.home)
    if not done then return { error = 'the run failed: ' .. tostring(err) } end
    -- The share each way gave: its fall over the free fall's (1: hangs where it is)
    local free = nil
    for _, w in ipairs(ways) do if w.id == 'none' then free = w.accel end end
    for _, w in ipairs(ways) do
        w.share = (free and free < -0.5 and w.accel) and math.floor((1.0 - w.accel / free) * 1000 + 0.5) / 1000 or false
    end
    return { owned = owned, matrix = matrix, ways = ways, freeFall = free or false }
end

--- A car hanging from a rope tied to a point in the air (server/tests/92_rope.lua's hangcar): how much of the rope's
--- pull reaches a car off the ground. Hanging still, the rope holds up just its weight: a rope saying it pulls more
--- than that while the car hangs still is pulling harder than the car feels. a = { rope, car (netId), at (where it is
--- held), view, cam, topZ (the tie point's height), engine, settle, seconds, home }. Held by ropeHoldCars first.
ASK.ropeHangCar = function(a)
    holdTester(a.view)
    camOn(a.cam)
    local car = waitFor(function() local x = entityOfNet(a.car) return x ~= 0 and yes(DoesEntityExist(x)) and x or nil end, 15000)
    if not car then putDown(a.home) return { error = 'the car never reached this game' } end
    local owned = own(car)
    holdAt(car, a.at)
    local ready = waitFor(function()
        local st = ropeState(a.rope)
        return st and st.engine == a.engine and exports.whip_rope:GetRopeEndEntity(a.rope, 'tail') == car or nil
    end, 15000)
    if not ready then putDown(a.home) return { error = 'the rope was never here in ' .. tostring(a.engine) .. ', tied to the car' } end
    Wait(math.floor((tonumber(a.settle) or 2.0) * 1000))

    local seconds = tonumber(a.seconds) or 8.0
    local topZ = tonumber(a.topZ) or 0.0
    local cost = costFrom(seconds)
    FreezeEntityPosition(car, false)
    ActivatePhysics(car)
    SetEntityVelocity(car, 0.0, 0.0, -0.01)
    camFollow(car)
    local frames, time, lowest = 0, 0.0, math.huge
    local restSum, restN, stretchRest = 0.0, 0, 0.0
    local series = {}
    local t0, nextSample = GetGameTimer(), 0.0
    local last = nil
    local done, err = pcall(function()
        while true do
            local t = (GetGameTimer() - t0) / 1000.0
            if t >= seconds then break end
            frames, time = frames + 1, time + GetFrameTime()
            local p, v = GetEntityCoords(car), GetEntityVelocity(car)
            if p.z < lowest then lowest = p.z end
            local s = ropeState(a.rope)
            if s then last = s end
            local pull = s and math.max(s.tailPull or 0.0, s.tail or 0.0) or 0.0
            -- Hanging still, the last half of the run: what the rope says it pulls with
            if t >= seconds * 0.5 and #v < 0.5 and s then
                restSum, restN, stretchRest = restSum + pull, restN + 1, s.stretch
            end
            if t >= nextSample then
                nextSample = nextSample + SAMPLE_S
                series[#series + 1] = { t = r2(t), z = r2(p.z - topZ), vz = r2(v.z), pull = math.floor(pull + 0.5),
                    st = s and math.floor(s.stretch * 1000 + 0.5) / 1000 or false }
            end
            Wait(0)
        end
    end)
    local costUs, sections = costTo(cost, frames)
    local p, v = GetEntityCoords(car), GetEntityVelocity(car)
    if yes(DoesEntityExist(car)) then
        SetEntityVelocity(car, 0.0, 0.0, 0.0)
        FreezeEntityPosition(car, true)
    end
    putDown(a.home)
    if not done then return { error = 'the run failed: ' .. tostring(err) } end
    local kg = last and tonumber(last.tailMass) or nil
    if not kg and yes(DoesEntityExist(car)) then kg = GetVehicleHandlingFloat(car, 'CHandlingData', 'fMass') end
    local weight = kg and kg > 0 and kg * 9.81 or nil
    local pullRest = restN > 0 and restSum / restN or false
    return {
        engine = last and last.engine or false, owned = owned,
        frames = frames, seconds = time, fps = time > 0 and frames / time or 0.0,
        depth = topZ - p.z, lowestDepth = topZ - lowest, speedEnd = #v,
        kg = kg or false, weight = weight or false,
        pullRest = pullRest, stretchRest = restN > 0 and stretchRest or false, restFrames = restN,
        -- The share of the rope's pull the car feels, as its weight over what the rope says (1: all of it)
        share = (pullRest and weight and pullRest > 0) and weight / pullRest or false,
        costUs = costUs, sections = sections,
        series = series,
    }
end

ASK.ropeCatch = function(a)
    holdTester(a.view)
    camOn(a.cam)
    local cars = {}
    for i = 1, 2 do
        local e = waitFor(function() local x = entityOfNet(a.cars[i]) return x ~= 0 and yes(DoesEntityExist(x)) and x or nil end, 15000)
        if not e then putDown(a.home) return { error = ('car %d never reached this game'):format(i) } end
        cars[i] = e
    end
    local owned = { one = own(cars[1]), two = own(cars[2]) }
    for i = 1, 2 do holdAt(cars[i], a.at[i]) end

    local ready = waitFor(function()
        local l, u = ropeState(a.lower), ropeState(a.upper)
        if not (l and u and l.engine == a.engine and u.engine == a.engine) then return nil end
        local o = exports.whip_rope:GetRopeEndEntity(a.upper, 'origin')
        local t = exports.whip_rope:GetRopeEndEntity(a.upper, 'tail')
        return (o == cars[1] and t == cars[2]) or nil
    end, 15000)
    if not ready then
        putDown(a.home)
        return { error = 'the ropes were never both here in ' .. tostring(a.engine) .. ', the upper one tied to both cars' }
    end
    -- The stretched rope settles straight, the other hangs between its cars
    Wait(math.floor((tonumber(a.settle) or 2.0) * 1000))

    -- The cars' rope over the stretched one, not hooked under it (nor resting on it yet)
    local u = ropeState(a.upper)
    local middle = u and exports.whip_rope:GetRopeNode(a.upper, math.floor(u.nodes / 2) + 1)
    local lowerZ = tonumber(a.lowerZ) or 0.0
    if type(middle) ~= 'table' or middle.z < lowerZ + 0.2 or (u and u.onOtherRope) then
        for i = 1, 2 do FreezeEntityPosition(cars[i], true) end
        putDown(a.home)
        return { error = ('the cars\' rope did not start over the stretched one (its middle %s m above it%s)'):format(
            type(middle) == 'table' and ('%.2f'):format(middle.z - lowerZ) or '?', u and u.onOtherRope and ', resting on it' or '') }
    end
    local startAbove = middle.z - lowerZ

    local done, m = pcall(measureCatch, a, cars)
    -- Whatever happened: the cars held where they are (nothing falls onto the field), the tester down
    for i = 1, 2 do
        if yes(DoesEntityExist(cars[i])) then
            SetEntityVelocity(cars[i], 0.0, 0.0, 0.0)
            FreezeEntityPosition(cars[i], true)
        end
    end
    putDown(a.home)
    if not done then return { error = 'the run failed: ' .. tostring(m) } end
    m.owned = owned
    m.startAbove = startAbove
    return m
end
