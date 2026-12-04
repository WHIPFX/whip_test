-- ============================================
-- whip_test — the Await probe
-- ============================================
--
-- On FiveM Enhanced (Lua 5.5) a whip_core export that waits sometimes answers whip_test with nothing:
-- FiveM's export call ends in `table_unpack(Citizen.Await(p))`, and Citizen.Await gave back nil
-- ("scheduler.lua:443: bad argument #1 to 'table_unpack' (table expected, got nil)"). In one run Progress
-- gave up after 20 ms while its bar was still up, so the waiting thread came back before its answer did.
--
-- Two causes fit, and they want different fixes:
--   WOKE EARLY    Citizen.Await returned while its promise was still pending (state 0): the thread was
--                 resumed by something other than its answer.
--   EMPTY ANSWER  the promise settled, with nothing in it.
--
-- So every Citizen.Await in this resource (FiveM's export calls look it up on the Citizen table each time,
-- and Whip.call uses it too) goes through this wrapper, which changes nothing and prints a line to the console
-- or F8 when either happens: which, how long it waited, the promise's state before and after, and where from.
-- Loaded first, before anything here can wait.

local nativeAwait = Citizen.Await
local seen = 0

---@diagnostic disable-next-line: duplicate-set-field -- wrapped on purpose (this file's top says why)
Citizen.Await = function(p)
    local t0 = GetGameTimer()
    local before = type(p) == 'table' and p.state or nil
    local packed = table.pack(pcall(nativeAwait, p))
    local after = type(p) == 'table' and p.state or nil
    local woke = after == 0
    local empty = not woke and packed[1] and packed[2] == nil
    if woke or empty then
        seen = seen + 1
        local where = debug.traceback('', 2):gsub('^\n', ''):gsub('\n%s*', ' < ')
        print(('^3[whip_test:await] %s #%d after %d ms: state %s -> %s, value %s. From: %s^7')
            :format(woke and 'WOKE EARLY' or 'EMPTY ANSWER', seen, GetGameTimer() - t0, tostring(before),
                tostring(after), type(p) == 'table' and type(p.value) or '?', where:sub(1, 700)))
    end
    if not packed[1] then error(packed[2], 0) end
    return table.unpack(packed, 2, packed.n)
end
