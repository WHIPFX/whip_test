-- ============================================
-- Rope kit, the game's half — whip_rope's two engines compared (server/tests/92_rope.lua)
-- ============================================
--
-- What the rope module asks the tester's game: where two cars stand nose to tail with a gap between them, and a run —
-- the tester at the wheel of the front one with the throttle held (or nobody in either), the back one frozen where it
-- is (a snag) when asked — read every frame from whip_rope's own state (its GetRopeState export) and timed by
-- whip_core's /whipcost sections in whip_rope. Every answer is plain data.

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
