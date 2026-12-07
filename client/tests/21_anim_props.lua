-- ============================================
-- Client: Animated Props — every Director animated prop on this game (whip_core shared/director/anim_props_data.lua)
-- ============================================
--
-- Runs in the player's own game, against the game build this server runs: for every entry whose own model this game
-- has, the clip dictionary and each clip of a GTA scene and its camera move (and that the clip is as long as the entry
-- says), and the models of the items it brings and the parts made with it. An entry whose model this build has not got is not a
-- failure: whip_core leaves it out of the world builder's list (client/director.lua animSource); the test says how many.

--- The entries, read from whip_core's data file: { [id] = entry }, or nil and why.
local function entries()
    local src = LoadResourceFile('whip_core', 'shared/director/anim_props_data.lua')
    if not src then return nil, 'whip_core has no shared/director/anim_props_data.lua' end
    local env = {}
    local chunk, err = load(src, '@whip_core/shared/director/anim_props_data.lua', 't', env)
    if not chunk then return nil, err end
    local ok, runErr = pcall(chunk)
    if not ok then return nil, runErr end
    if type(env.DirectorAnimPropsData) ~= 'table' then return nil, 'the data file made no DirectorAnimPropsData' end
    return env.DirectorAnimPropsData
end

--- Is a model in this game? (Some natives answer 1 and 0.)
local function has(model)
    local v = IsModelInCdimage(GetHashKey(model))
    return v == true or v == 1
end

--- A dictionary loaded (up to 5 s): true once it is.
local function loadDict(dict)
    RequestAnimDict(dict)
    return waitFor(function() return HasAnimDictLoaded(dict) == 1 or HasAnimDictLoaded(dict) == true end, 5000) and true or false
end

--- Up to the first ten problems, for a message.
local function listed(problems)
    local out = {}
    for i = 1, math.min(10, #problems) do out[i] = problems[i] end
    if #problems > 10 then out[#out + 1] = ('and %d more'):format(#problems - 10) end
    return table.concat(out, '; ')
end

RegisterClientTestModule({
    order    = 21,
    category = 'Client: Animated Props',
    tests = {
        {
            name = 'Every entry this game has the model of: its scene\'s dictionary and clips, its items and its parts',
            fn = function()
                local data, why = entries()
                if not data then skip(why) end
                local problems, here, missing, scenes = {}, 0, 0, 0
                for id, e in pairs(data) do
                    if type(e.model) ~= 'string' or not has(e.model) then
                        missing = missing + 1
                    else
                        here = here + 1
                        for _, it in ipairs(type(e.items) == 'table' and e.items or {}) do
                            if not has(it.model) then problems[#problems + 1] = id .. ': item ' .. tostring(it.model) end
                        end
                        for _, p in ipairs(type(e.parts) == 'table' and e.parts or {}) do
                            if not has(p.model) then problems[#problems + 1] = id .. ': part ' .. tostring(p.model) end
                        end
                        if type(e.scene) == 'table' then
                            scenes = scenes + 1
                            -- (A clip may be in a dictionary of its own, a scenario's way in and out: c.dict.)
                            local loaded = {}   -- [dictionary] = true once it loaded, false once it would not
                            for _, c in ipairs(e.clips or {}) do
                                local dict = type(c.dict) == 'string' and c.dict or e.dict
                                if loaded[dict] == nil then
                                    if DoesAnimDictExist(dict) ~= 1 and DoesAnimDictExist(dict) ~= true then
                                        problems[#problems + 1] = id .. ': no dictionary ' .. tostring(dict)
                                        loaded[dict] = false
                                    elseif not loadDict(dict) then
                                        problems[#problems + 1] = id .. ': ' .. dict .. ' did not load'
                                        loaded[dict] = false
                                    else
                                        loaded[dict] = true
                                    end
                                end
                                if loaded[dict] then
                                    local names = { c.clip }
                                    for _, clip in pairs(type(c.props) == 'table' and c.props or {}) do names[#names + 1] = clip end
                                    if type(c.cam) == 'string' then names[#names + 1] = c.cam end   -- (its camera move)
                                    for _, clip in ipairs(names) do
                                        local len = GetAnimDuration(dict, clip)
                                        if not len or len <= 0.0 then
                                            problems[#problems + 1] = ('%s: no clip %s'):format(id, clip)
                                        elseif clip == c.clip and math.abs(len - c.len) > 0.1 then
                                            problems[#problems + 1] = ('%s: %s is %.2f s, the entry says %.2f s'):format(id, clip, len, c.len)
                                        end
                                    end
                                end
                            end
                            for dict, ok in pairs(loaded) do
                                if ok then RemoveAnimDict(dict) end
                            end
                        end
                    end
                end
                print(('[whip_test] animated props: %d on this game (%d game scenes), %d whose model this build has not got')
                    :format(here, scenes, missing))
                assertGte(here, 1, 'this game has at least one animated prop\'s model')
                assertEqual(#problems, 0, 'every entry it has is whole: ' .. listed(problems))
            end,
        },
    },
})
