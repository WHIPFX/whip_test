-- ============================================
-- /ropelift — the rope lift set up on demand, to fly by hand (developer mode)
-- ============================================
--
-- What server/tests/94_rope_lift.lua builds, without the test: a Cargobob 5 held over a Caracara, four ropes from its
-- belly to the truck's corners, the caller at the chopper's controls (its engine running) and another player with dev
-- tools on at the truck's gun (nobody else on: the truck stands empty). Then a countdown on the caller's screen and the
-- chopper is let go, to fly as they like. Nothing is recorded.
--
--   /ropelift [field] [length]   build it in front of the caller, or at the test field (field); length: each rope's,
--                                in metres (8 if left out)
--   /ropelift clear              take it all away: anyone sitting in the two is put down, then the ropes and the two
--                                vehicles go
--
-- Building it again takes the caller's last one away first; whip_test stopping takes every one away.
-- (Built from the rope lift kit's asks, client/rope_lift_kit.lua, and whip_rope's CreateRope, so it works on either
-- whip_rope branch.)

local HELI, TRUCK = 'cargobob5', 'caracara'
local LENGTH = 8.0            -- m: each rope (as the test's)
local AHEAD = 12.0            -- m: in front of the caller, where the truck goes
local COUNTDOWN_S = 3         -- s: the caller is told this long before the chopper is let go

local setups = {}             -- [caller] = { ropes = { ropeId }, vehicles = { vehicleId }, gunner = source|nil }

local function say(src, text, kind)
    pcall(function() Whip.core:NotifyPlayer(src, text, kind or 'info') end)
end

--- Another player on now with dev tools on (whip.devtools, developer mode on), or nil.
local function otherDev(src)
    local best = nil
    for key in pairs(Whip.core:GetPlayers() or {}) do
        local id = tonumber(key)
        if id and id ~= src and GetPlayerPed(id) ~= 0 and Whip.core:HasDevTools(id) == true and (not best or id < best) then
            best = id
        end
    end
    return best
end

--- A temporary vehicle of `model` at `at`, there on each of `sources`' games: vehicleId and netId, or nil and why.
local function spawn(s, model, at, tag, sources)
    local vid, err = Whip.core:SpawnTempVehicle(model, at, {
        locked = false, keyInIgnition = true, idleDespawn = false, plate = 'WLIFT' .. tag,
    })
    if not vid then return nil, nil, tostring(err) end
    s.vehicles[#s.vehicles + 1] = vid
    local net = waitFor(function()
        local v = Whip.core:GetVehicle(vid)
        local e = v and v.entity
        if not e or e == 0 then return nil end
        local n = NetworkGetNetworkIdFromEntity(e)
        return n and n ~= 0 and n or nil
    end, 10000)
    if not net then return vid, nil, 'the ' .. model .. ' never appeared' end
    for _, src in ipairs(sources) do
        if not DK.until_(src, { net = net }, function() return true end, 20000) then
            return vid, nil, ('the %s never reached player %d\'s game'):format(model, src)
        end
    end
    return vid, net
end

--- Is this entity one of the setup's two vehicles?
local function ours(s, entity)
    for _, vid in ipairs(s.vehicles) do
        local v = Whip.core:GetVehicle(vid)
        if v and v.entity == entity then return true end
    end
    return false
end

--- Take a caller's setup away. putDown: anyone sitting in its two vehicles is put on the ground below them first.
local function clear(src, putDown)
    local s = setups[src]
    if not s then return false end
    setups[src] = nil
    if putDown then
        for _, p in ipairs({ src, s.gunner or false }) do
            local ped = p and GetPlayerPed(p) or 0
            if ped ~= 0 then
                local veh = GetVehiclePedIsIn(ped, false)
                if veh ~= 0 and ours(s, veh) then
                    local c = GetEntityCoords(ped)
                    DK.ask(p, 'ropeLiftDown', { home = { x = c.x, y = c.y, z = c.z, heading = GetEntityHeading(ped) } }, 12000)
                end
            end
        end
    end
    for _, id in ipairs(s.ropes) do pcall(function() exports.whip_rope:RemoveRope(id) end) end
    for _, vid in ipairs(s.vehicles) do pcall(function() Whip.core:DespawnVehicle(vid) end) end
    return true
end

--- Build a caller's setup (where: 'field' or in front of them; length: each rope's). true, or false and why.
local function build(src, where, length)
    if GetResourceState('whip_rope') ~= 'started' then return false, 'whip_rope is not started' end
    local ped = GetPlayerPed(src)
    if ped == 0 then return false, 'no player' end
    local gunner = otherDev(src)

    -- Where the truck goes: the test field, or in front of the caller (out of anything they sit in first)
    if GetVehiclePedIsIn(ped, false) ~= 0 then ClientLeaveVehicle(src) end
    local at
    if where == 'field' then
        local got = DK.ask(src, 'teleport', { x = DK.FIELD.x, y = DK.FIELD.y, z = DK.FIELD.z, heading = DK.FIELD.heading }, 12000)
        if type(got) ~= 'table' then return false, 'could not take you to the field' end
        at = DK.at(40, 0)
    else
        local c, h = GetEntityCoords(ped), GetEntityHeading(ped)
        local r = math.rad(h)
        at = { x = c.x - math.sin(r) * AHEAD, y = c.y + math.cos(r) * AHEAD, z = c.z, heading = h }
    end
    -- The gunner beside it, so the truck reaches their game
    if gunner then
        local gped = GetPlayerPed(gunner)
        if GetVehiclePedIsIn(gped, false) ~= 0 then ClientLeaveVehicle(gunner) end
        DK.ask(gunner, 'teleport', { x = at.x + 6.0, y = at.y, z = at.z, heading = at.heading }, 12000)
    end

    local lay = DK.ask(src, 'ropeLiftLayout', { heli = HELI, truck = TRUCK, at = at, length = length }, 20000)
    if type(lay) ~= 'table' or lay.error then return false, 'where things go: ' .. tostring(lay and lay.error) end

    local s = { ropes = {}, vehicles = {}, gunner = gunner }
    setups[src] = s
    local sources = gunner and { src, gunner } or { src }
    local _, tnet, terr = spawn(s, TRUCK, lay.truck, 'T', sources)
    if not tnet then return false, terr end
    -- The chopper made where it hovers and held there at once (the caller's game: engine first, then them at the
    -- controls, so whip_core keeps it running)
    local _, hnet, herr = spawn(s, HELI, lay.heli, 'H', { src })
    if not hnet then return false, herr end
    local held = DK.ask(src, 'ropeLiftHold', { heli = hnet, at = lay.heli }, 20000)
    if type(held) ~= 'table' or not held.seated then return false, 'you were not put at the chopper\'s controls' end
    if gunner then
        local seat = DK.ask(gunner, 'ropeLiftSeat', { truck = tnet }, 20000)
        if type(seat) ~= 'table' or not seat.seated then say(src, 'The other player could not be put at the truck\'s gun', 'warning') end
    end

    -- The four ropes, belly to corners
    for i = 1, 4 do
        local id, why = exports.whip_rope:CreateRope({
            origin = { type = 'vehicle', netId = hnet, offset = lay.hooks[i] },
            tail = { type = 'vehicle', netId = tnet, offset = lay.corners[i] },
            length = length, player = src, kind = 'whip_test',
        })
        if not id then return false, ('rope %d: %s'):format(i, tostring(why)) end
        s.ropes[#s.ropes + 1] = id
    end
    Wait(800)   -- (whip_rope builds them on each game a moment after)

    -- Let go: a countdown on the caller's screen, then it is theirs to fly
    if gunner then say(gunner, 'Rope lift: you are at the truck\'s gun. The chopper goes in ' .. COUNTDOWN_S .. ' s', 'info', 4000) end
    DK.ask(src, 'ropeLiftRelease', { heli = hnet, countdown = COUNTDOWN_S }, 20000)
    return true
end

Whip.command('ropelift', { dev = true, console = false }, function(source, args)
    local first = tostring(args[1] or ''):lower()
    if first == 'clear' then
        if clear(source, true) then say(source, 'Rope lift taken away') else say(source, 'No rope lift of yours to take away', 'warning') end
        return
    end
    local where = first == 'field' and 'field' or 'here'
    local length = tonumber(where == 'field' and args[2] or args[1]) or LENGTH
    length = math.max(3.0, math.min(30.0, length + 0.0))
    clear(source, true)
    local ok, built, why = pcall(build, source, where, length)
    if not ok or not built then
        -- (half built: whoever was already seated put down, then all of it away)
        clear(source, true)
        say(source, 'Rope lift: ' .. tostring(ok and why or built), 'error', 6000)
    end
end)

-- whip_test stopping: every setup taken away (nobody can be asked to get out now)
AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    for src in pairs(setups) do clear(src, false) end
end)
