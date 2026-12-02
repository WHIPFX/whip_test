-- ============================================
-- Director: Animated Props — props that come with GTA's own animation (whip_core shared/director/anim_props.lua)
-- ============================================
--
-- PLAYER USES ANIMATED PROP, on the tester at the test field: an ATM (a GTA scenario on the prop's own mark), a bin
-- bag picked up and thrown (a GTA scene whose prop plays its own clip, put back where it was placed after), a fridge
-- (a scene whose prop's parts, its doors, are made with it and play their own clips).
--
-- USE ANIMATED PROP (an NPC's task): an NPC walks to a bench and sits on it, and the task finishes.
--
-- Hands off the controls while it runs: the card holds them, but a walk the tester pushes away from is theirs.
-- Skipped on a whip_core without the card.

local N = DK.N

-- The entries (whip_core shared/director/anim_props_data.lua) and their models.
-- (lift: how far the model's origin is over its bottom, so it stands on the ground as the world builder puts it.)
local ATM   = { anim = 'prop_atm_01_atm', model = 'prop_atm_01', lift = 0.003 }
local BAG   = { anim = 'hei_binbag_throw', model = 'hei_prop_heist_binbag', lift = 0.665, dict = 'anim@heists@narcotics@trash',
                clips = { 'pickup', 'throw_ranged_a' } }
local FRIDGE = { anim = 'home_fridge', model = 'v_ilev_mm_fridgeint', lift = 1.03,
                 doors = { 'v_ilev_mm_fridge_l', 'v_ilev_mm_fridge_r' }, dict = 'timetable@jimmy@ig_4@base', clips = { 'base' } }
local BENCH = { anim = 'prop_bench_01a_seat_bench', model = 'prop_bench_01a', lift = 0.022 }

--- An animated prop placed at the field, `ahead` metres out, on the ground, its front to the tester (a prop's front is
--- its -y).
local function animProp(id, e, ahead, side)
    local at = DK.at(ahead, side or 0)
    at.z = at.z + e.lift
    return DK.prop(id, at, e.model, { anim = e.anim })
end

--- Show the prop, then Player Uses Animated Prop on it: Done wins (after `hold` seconds more), Failed and Timed out
--- lose, each with its own reason.
local function useDoc(w, hold)
    return DK.doc({
        world = { w },
        nodes = {
            N('start', 'scenario.started'),
            N('show', 'prop.show', { prop = w.id }),
            N('use', 'prop.useAnim', { prop = w.id, lineUp = 20 }),
            N('hold', 'flow.wait', { seconds = hold or 1 }),
            N('win', 'scenario.succeed', { reason = 'finished' }),
            N('lose', 'scenario.fail', { reason = 'could not' }),
            N('late', 'scenario.fail', { reason = 'timed out' }),
        },
        links = {
            { 'start', 'out', 'show' }, { 'show', 'out', 'use' }, { 'use', 'done', 'hold' }, { 'hold', 'done', 'win' },
            { 'use', 'failed', 'lose' }, { 'use', 'timeout', 'late' },
        },
        settings = { maxRunSec = 180 },
    })
end

local function finished(r) assertEqual(r and r.reason, 'finished', 'Done (' .. DK.how(r) .. ')') end

--- What the tester (or the NPC `net`) plays, until fn(state) holds: that state, or nil; and the last one seen.
local function playsUntil(source, q, fn, ms)
    local last
    local got = waitFor(function()
        last = DK.ask(source, 'animState', q)
        return type(last) == 'table' and last.exists and fn(last) and last or nil
    end, ms or 20000)
    return got, last
end

--- A placed prop's model as the tester's game has it near where it was placed: the probe ({ exists, x, y, z }).
local function propHere(source, model, at, radius)
    local got = DK.look(source, { model = model, at = at, radius = radius or 2.0 })
    return type(got) == 'table' and got or { exists = false }
end

RegisterTestModule({
    order    = 91,
    category = 'Director: Animated Props',
    setup = function(source)
        local p = exports.whip_core:GetPlayer(source)
        if not (p and p.charId) then skip('the tester is not on a character') end
        -- (The card's player side is a file of its own: a whip_core without it has no card.)
        if not LoadResourceFile('whip_core', 'client/anim_prop_use.lua') then
            skip('this whip_core has no Player Uses Animated Prop card')
        end
        DK.toField(source)
    end,
    teardown = function(ctx, source)
        DK.stopAll()
        DK.goHome(source)
    end,
    tests = {
        {
            name = 'Player Uses Animated Prop: the tester walks to an ATM, uses it (GTA\'s scenario) and it ends Done',
            fn = function(source, ctx)
                local w = animProp('atm', ATM, 6)
                local r = DK.start(source, useDoc(w))
                local s, last = playsUntil(source, nil, function(x) return x.scenario end, 30000)
                assertNotNil(s, ('the tester plays the ATM\'s scenario (last seen: in a scenario %s)')
                    :format(tostring(last and last.scenario)))
                finished(DK.over(r.runId, 60000))
            end,
        },
        {
            name = 'Player Uses Animated Prop: a bin bag is picked up and thrown (GTA\'s scene), and is back where it was placed',
            fn = function(source, ctx)
                local w = animProp('bag', BAG, 5)
                local r = DK.start(source, useDoc(w, 4))
                local s = playsUntil(source, { dict = BAG.dict, clips = BAG.clips }, function(x) return x.playing end, 30000)
                assertNotNil(s, 'the tester plays the scene\'s clips')
                assertNotNil(DK.firedWait(r.runId, 'use', 'done', 30000), 'the card went out of Done (' .. DK.how(DK.result(r.runId)) .. ')')
                Wait(1500)
                local at = w.def.coords
                local p = propHere(source, BAG.model, at, 3.0)
                assertTrue(p.exists, 'the bag is there after the beat')
                local off = DK.dist(p, at)
                assertTrue(off < 0.5, ('the bag is back where it was placed (%.2f m off)'):format(off))
                finished(DK.over(r.runId, 20000))
            end,
        },
        {
            name = 'Player Uses Animated Prop: a fridge is made with its doors, and its doors play with the tester',
            fn = function(source, ctx)
                local w = animProp('fridge', FRIDGE, 6)
                local r = DK.start(source, useDoc(w))
                local at = w.def.coords
                local made = waitFor(function()
                    for _, m in ipairs(FRIDGE.doors) do
                        if not propHere(source, m, at, 2.5).exists then return false end
                    end
                    return true
                end, 15000)
                assertTrue(made and true or false, 'both doors are made on the fridge')
                local s = playsUntil(source, { dict = FRIDGE.dict, clips = FRIDGE.clips }, function(x) return x.playing end, 30000)
                assertNotNil(s, 'the tester plays the fridge\'s clip')
                finished(DK.over(r.runId, 40000))
                -- (The run's props go with it.)
            end,
        },
        {
            name = 'Use Animated Prop (NPC task): an NPC walks to a bench, sits on it (GTA\'s scenario), and the task finishes',
            fn = function(source, ctx)
                local bench = animProp('bench', BENCH, 10, 3)
                local npc = DK.npc('it', DK.at(14, -3, DK.FIELD.heading + 180.0))
                local doc = DK.tasksDoc(npc, { { k = 'u', t = 'useProp', prop = 'bench', pace = 'walk', lineUp = 15 } },
                    { before = { bench }, maxRunSec = 120 })
                local r = DK.start(source, doc)
                local net = DK.netOf(r.runId, 'it')
                assertNotNil(net, 'the run made the NPC (' .. DK.how(DK.result(r.runId)) .. ')')
                local s, last = playsUntil(source, { net = net }, function(x) return x.scenario end, 30000)
                assertNotNil(s, ('the NPC sits in the bench\'s scenario (last seen: in a scenario %s)')
                    :format(tostring(last and last.scenario)))
                local over = DK.over(r.runId, 70000)
                assertEqual(over and over.reason, 'finished', 'Start Tasks: Finished (' .. DK.how(over) .. ')')
            end,
        },
    },
})
