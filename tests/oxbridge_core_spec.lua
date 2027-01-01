-- Standalone Lua 5.4 spec for cortex-lib's built-in ox_lib core bridge:
-- shared.lua, hijack.lua, icons.lua, notify.lua, progress.lua, textui.lua,
-- server.lua, and status.lua.

local function newEnv()
    local env = setmetatable({}, { __index = _G })
    local convars = {}
    local resourceStates = { ['cortex-lib'] = 'started', ox_lib = 'started', ['cortex-oxbridge'] = 'missing' }
    local handlers = {}
    local netHandlers = {}
    local exported = {}
    local commands = {}
    local printed = {}
    local serverEvents = {}
    local clientEvents = {}
    local timers = {}
    local threads = {}
    local invoking = nil
    local gameTimer = 1000
    local disabledControls = {}
    local animCalls = {}

    env.convars = convars
    env.resourceStates = resourceStates
    env.handlers = handlers
    env.netHandlers = netHandlers
    env.exported = exported
    env.commands = commands
    env.printed = printed
    env.serverEvents = serverEvents
    env.clientEvents = clientEvents
    env.timers = timers
    env.threads = threads
    env.disabledControls = disabledControls
    env.animCalls = animCalls

    function env.setInvoking(res) invoking = res end
    function env.setGameTimer(ms) gameTimer = ms end

    function env.print(line) printed[#printed + 1] = tostring(line) end
    function env.GetCurrentResourceName() return 'cortex-lib' end
    function env.GetInvokingResource() return invoking end
    function env.GetGameTimer() return gameTimer end
    function env.GetConvar(name, default)
        if convars[name] ~= nil then return convars[name] end
        return default
    end
    function env.GetResourceState(name)
        return resourceStates[name] or 'missing'
    end

    -- FiveM invokes event handlers in reverse registration order (newest first).
    function env.AddEventHandler(name, fn)
        local list = handlers[name]
        if not list then list = {}; handlers[name] = list end
        list[#list + 1] = fn
        return { name = name, fn = fn }
    end

    function env.TriggerEvent(name, ...)
        local list = handlers[name]
        if list then
            for i = #list, 1, -1 do
                list[i](...)
            end
        end
        local netList = netHandlers[name]
        if netList then
            for i = #netList, 1, -1 do
                netList[i](...)
            end
        end
    end

    function env.RegisterNetEvent(name, fn)
        if fn then
            local list = netHandlers[name]
            if not list then list = {}; netHandlers[name] = list end
            list[#list + 1] = fn
        end
    end

    function env.TriggerServerEvent(name, ...)
        serverEvents[#serverEvents + 1] = { name = name, args = { ... } }
    end

    function env.TriggerClientEvent(name, target, ...)
        clientEvents[#clientEvents + 1] = { name = name, target = target, args = { ... } }
    end

    -- Mirrors FiveM scheduler.lua: exports is a callable table (type == 'table', not 'function').
    env.exports = setmetatable({}, {
        __call = function(_, name, fn)
            exported[name] = fn
        end,
    })

    function env.RegisterCommand(name, fn)
        commands[name] = fn
    end

    function env.SetTimeout(ms, fn)
        timers[#timers + 1] = { ms = ms, fn = fn }
    end

    function env.CreateThread(fn)
        threads[#threads + 1] = fn
    end

    function env.Wait(_)
        if coroutine.running() then coroutine.yield() end
    end

    function env.flushTimers()
        local batch = timers
        timers = {}
        env.timers = timers
        for _, item in ipairs(batch) do item.fn() end
    end

    function env.drainThreads()
        local batch = threads
        threads = {}
        env.threads = threads
        return batch
    end

    function env.flushThreads()
        for _, fn in ipairs(env.drainThreads()) do fn() end
    end

    -- GTA / FiveM natives used by notify & progress
    env.pedState = { dead = false, ragdoll = false, cuffed = false, falling = false, swimming = false }
    env.LocalPlayer = { state = { invBusy = false } }
    function env.PlayerPedId() return 42 end
    function env.IsEntityDead() return env.pedState.dead end
    function env.IsPedRagdoll() return env.pedState.ragdoll end
    function env.IsPedCuffed() return env.pedState.cuffed end
    function env.IsPedFalling() return env.pedState.falling end
    function env.IsPedSwimming() return env.pedState.swimming end
    function env.DoesAnimDictExist(dict) return dict ~= 'bad_dict' end
    function env.RequestAnimDict(dict) animCalls[#animCalls + 1] = { op = 'request', dict = dict } end
    function env.HasAnimDictLoaded() return true end
    function env.RemoveAnimDict(dict) animCalls[#animCalls + 1] = { op = 'remove', dict = dict } end
    function env.TaskPlayAnim(ped, dict, clip, ...)
        animCalls[#animCalls + 1] = { op = 'play', ped = ped, dict = dict, clip = clip, args = { ... } }
    end
    function env.StopAnimTask(ped, dict, clip, ...)
        animCalls[#animCalls + 1] = { op = 'stop', ped = ped, dict = dict, clip = clip, args = { ... } }
    end
    function env.TaskStartScenarioInPlace(ped, scenario, unk, playEnter)
        animCalls[#animCalls + 1] = { op = 'scenario', ped = ped, scenario = scenario, playEnter = playEnter }
    end
    function env.ClearPedTasks(ped)
        animCalls[#animCalls + 1] = { op = 'clear', ped = ped }
    end
    function env.DisableControlAction(pad, control, disable)
        disabledControls[control] = (disabledControls[control] or 0) + 1
    end
    env.audioCalls = {}
    function env.RequestScriptAudioBank(bank) env.audioCalls[#env.audioCalls + 1] = { op = 'req', bank = bank }; return true end
    function env.GetSoundId() return 7 end
    function env.PlaySoundFrontend(id, name, set) env.audioCalls[#env.audioCalls + 1] = { op = 'play', id = id, name = name, set = set } end
    function env.HasSoundFinished() return true end
    function env.ReleaseSoundId(id) env.audioCalls[#env.audioCalls + 1] = { op = 'relId', id = id } end
    function env.ReleaseNamedScriptAudioBank(bank) env.audioCalls[#env.audioCalls + 1] = { op = 'relBank', bank = bank } end

    function env.loadScript(path)
        local chunk, err = loadfile(path, 't', env)
        assert(chunk, 'loadfile failed for ' .. path .. ': ' .. tostring(err))
        return chunk()
    end

    return env
end

local function assertNoColorLeak(lines)
    for _, line in ipairs(lines) do
        local last
        for code in line:gmatch('%^(%d)') do last = code end
        assert(last == nil or last == '7', 'colour leaks past line: ' .. line)
    end
end

-- ============================================================================
-- 1. shared.lua: SURFACES, convar precedence, conflict guard, oxPresent, ready
-- ============================================================================
do
    local env = newEnv()
    env.loadScript('oxbridge/shared.lua')

    local expectedSurfaces = {
        'notify', 'progress', 'textui', 'alert', 'input', 'context', 'menu', 'radial', 'skillcheck', 'inventory', 'target'
    }
    assert(type(env.OxBridge) == 'table', 'OxBridge global initialized')
    assert(#env.OxBridge.SURFACES == #expectedSurfaces, 'all 11 surfaces present')
    for i, s in ipairs(expectedSurfaces) do
        assert(env.OxBridge.SURFACES[i] == s, 'surface order mismatch at ' .. i)
        assert(env.OxBridge.enabled(s) == true, 'default all enables ' .. s)
        assert(env.OxBridge.ready(s) == true, 'ready true when ox_lib started for ' .. s)
    end
    assert(env.OxBridge.enabled('nonexistent') == false, 'unknown surface disabled')

    -- Convar precedence: cortex_ox_replace overrides cortex_oxbridge
    env.convars.cortex_oxbridge = 'notify'
    assert(env.OxBridge.enabled('notify') == true and env.OxBridge.enabled('progress') == false, 'fallback convar works')
    env.convars.cortex_ox_replace = 'progress, textui'
    assert(env.OxBridge.enabled('notify') == false, 'cortex_ox_replace overrides cortex_oxbridge')
    assert(env.OxBridge.enabled('progress') == true and env.OxBridge.enabled('textui') == true, 'comma list works')

    -- Whitespace + mixed case list
    env.convars.cortex_ox_replace = '  Menu  Radial,Alert '
    assert(env.OxBridge.enabled('menu') and env.OxBridge.enabled('radial') and env.OxBridge.enabled('alert'))
    assert(not env.OxBridge.enabled('notify'))

    -- OFF values
    for _, off in ipairs({ 'off', 'OFF', '0', 'false', 'none', ' None ' }) do
        env.convars.cortex_ox_replace = off
        assert(env.OxBridge.enabled('notify') == false, 'OFF value: ' .. off)
    end

    -- ALL values
    for _, all in ipairs({ 'on', 'ON', '1', 'true', 'all', ' All ' }) do
        env.convars.cortex_ox_replace = all
        assert(env.OxBridge.enabled('skillcheck') == true, 'ALL value: ' .. all)
    end

    -- oxPresent states
    env.resourceStates.ox_lib = 'starting'
    assert(env.OxBridge.oxPresent() == true and env.OxBridge.ready('notify') == true)
    env.resourceStates.ox_lib = 'stopped'
    assert(env.OxBridge.oxPresent() == false and env.OxBridge.ready('notify') == false)
    env.resourceStates.ox_lib = 'started'

    -- External cortex-oxbridge conflict guard + single startup notice
    env.resourceStates['cortex-oxbridge'] = 'started'
    assert(env.OxBridge.externalBridgeActive() == true)
    assert(env.OxBridge.enabled('notify') == false)
    assert(env.OxBridge.enabled('progress') == false)
    assert(env.OxBridge.ready('notify') == false)
    assert(#env.printed == 1, 'conflict notice prints exactly once, got ' .. #env.printed)
    assert(env.printed[1]:find('cortex-oxbridge', 1, true), 'notice mentions cortex-oxbridge')
    assertNoColorLeak(env.printed)

    env.resourceStates['cortex-oxbridge'] = 'starting'
    assert(env.OxBridge.externalBridgeActive() == true)
    assert(#env.printed == 1, 'still only printed once')

    env.resourceStates['cortex-oxbridge'] = 'stopped'
    assert(env.OxBridge.externalBridgeActive() == false)
    assert(env.OxBridge.enabled('notify') == true)
end

-- ============================================================================
-- 2. hijack.lua: before/after ox_lib order, fallback on disabled, cleanup
-- ============================================================================
do
    -- 2a: cortex-lib BEFORE ox_lib (wins on first call)
    local env = newEnv()
    env.loadScript('oxbridge/shared.lua')
    env.loadScript('oxbridge/hijack.lua')

    local bridgeCalls, oxCalls = 0, 0
    env.OxBridge.define('notify', 'notify', function(arg)
        bridgeCalls = bridgeCalls + 1
        return 'cortex', arg
    end)

    -- ox_lib registers AFTER cortex-lib (so ox_lib runs first in reverse order, ours runs last and wins!)
    env.AddEventHandler('__cfx_export_ox_lib_notify', function(setCB)
        setCB(function(arg)
            oxCalls = oxCalls + 1
            return 'ox', arg
        end)
    end)

    assert(env.OxBridge.probe('notify') == true, 'wins on first call when started before ox_lib')
    local entry = env.OxBridge.entries()[1]
    assert(entry.first == true and entry.handlers == 2 and entry.position == 2)

    -- Consumer resolves export
    env.setInvoking('qbx_garages')
    local bound
    env.TriggerEvent('__cfx_export_ox_lib_notify', function(fn) bound = fn end)
    env.setInvoking(nil)
    assert(env.OxBridge.consumers(entry) == 1)

    local who, val = bound('hi')
    assert(who == 'cortex' and val == 'hi' and bridgeCalls == 1 and oxCalls == 0)

    -- Disable notify at runtime -> transparent fallback preserving multi-returns!
    env.convars.cortex_ox_replace = 'progress'
    local who2, val2 = bound('bye')
    assert(who2 == 'ox' and val2 == 'bye' and oxCalls == 1 and entry.fallbacks == 1 and entry.calls == 2)

    -- Re-enable
    env.convars.cortex_ox_replace = 'all'
    local who3 = bound('again')
    assert(who3 == 'cortex' and bridgeCalls == 2)

    -- Consumer stops -> removed from holders
    env.TriggerEvent('onClientResourceStop', 'qbx_garages')
    assert(env.OxBridge.consumers(entry) == 0)

    -- Re-bind and stop cortex-lib -> holders cleared with setCB(nil)
    env.setInvoking('qbx_fuel')
    env.TriggerEvent('__cfx_export_ox_lib_notify', function(fn) bound = fn end)
    env.setInvoking(nil)
    assert(bound ~= nil)
    env.TriggerEvent('onResourceStop', 'cortex-lib')
    assert(bound == nil, 'onResourceStop clears consumer callback')
    assert(env.OxBridge.consumers(entry) == 0)
end

do
    -- 2b: cortex-lib AFTER ox_lib (wins from second call, startup tip printed once)
    local env = newEnv()
    local oxCalls = 0
    env.AddEventHandler('__cfx_export_ox_lib_notify', function(setCB)
        setCB(function() oxCalls = oxCalls + 1; return 'ox' end)
    end)

    env.loadScript('oxbridge/shared.lua')
    env.loadScript('oxbridge/hijack.lua')
    env.OxBridge.define('notify', 'notify', function() return 'cortex' end)

    -- Simulate onClientResourceStart('ox_lib') while cortex-lib is newer than ox_lib
    env.TriggerEvent('onClientResourceStart', 'ox_lib')
    local entry = env.OxBridge.entries()[1]
    assert(entry.first == false and entry.handlers == 2 and entry.position == 1)
    assert(#env.printed == 1, 'late-start tip logged')
    assert(env.printed[1]:find("Put 'ensure cortex-lib' before 'ensure ox_lib' in server.cfg so every script's first call also uses Cortex", 1, true),
        'exact startup tip missing: ' .. env.printed[1])
    assertNoColorLeak(env.printed)

    -- Consumer first call hits ox_lib, SetTimeout(0) swaps to cortex for second call
    env.setInvoking('my_script')
    local bound
    env.TriggerEvent('__cfx_export_ox_lib_notify', function(fn) bound = fn end)
    env.setInvoking(nil)
    assert(bound() == 'ox' and oxCalls == 1)
    env.flushTimers()
    assert(bound() == 'cortex')

    -- External cortex-oxbridge active -> hijack does not claim setCB
    env.resourceStates['cortex-oxbridge'] = 'started'
    local externalBound
    env.setInvoking('other_script')
    env.TriggerEvent('__cfx_export_ox_lib_notify', function(fn) externalBound = fn end)
    env.setInvoking(nil)
    env.flushTimers()
    assert(externalBound() == 'ox', 'external bridge prevents hijack from overwriting setCB')
end

-- ============================================================================
-- 3. icons.lua: normalizeIcon & safeColor
-- ============================================================================
do
    local env = newEnv()
    env.loadScript('oxbridge/shared.lua')
    env.loadScript('oxbridge/icons.lua')

    local icon, img

    icon, img = env.OxBridge.normalizeIcon('https://example.com/icon.png')
    assert(icon == nil and img == 'https://example.com/icon.png')

    icon, img = env.OxBridge.normalizeIcon('http://example.com/icon.png')
    assert(icon == nil and img == 'http://example.com/icon.png')

    icon, img = env.OxBridge.normalizeIcon('nui://ox_inventory/web/images/water.png')
    assert(icon == nil and img == 'nui://ox_inventory/web/images/water.png')

    icon, img = env.OxBridge.normalizeIcon('HTTPS://example.com/a.svg')
    assert(icon == nil and img == 'HTTPS://example.com/a.svg')

    local tuples = {
        { { 'fas', 'car' }, 'fa-solid fa-car' },
        { { 'far', 'heart' }, 'fa-regular fa-heart' },
        { { 'fab', 'discord' }, 'fa-brands fa-discord' },
        { { 'fal', 'bell' }, 'fa-light fa-bell' },
        { { 'fat', 'clock' }, 'fa-thin fa-clock' },
        { { 'fad', 'shield' }, 'fa-duotone fa-shield' },
        { { 'fass', 'fa-wrench' }, 'fa-solid fa-wrench' },
    }
    for _, case in ipairs(tuples) do
        icon, img = env.OxBridge.normalizeIcon(case[1])
        assert(icon == case[2] and img == nil, 'tuple mismatch: got ' .. tostring(icon) .. ', expected ' .. case[2])
    end

    icon, img = env.OxBridge.normalizeIcon('fa-solid fa-user')
    assert(icon == 'fa-solid fa-user' and img == nil)

    icon, img = env.OxBridge.normalizeIcon('car')
    assert(icon == 'car' and img == nil)

    for _, bad in ipairs({ nil, '', '   ', false, 42, {}, { 'fas' }, 'bad\0icon' }) do
        icon, img = env.OxBridge.normalizeIcon(bad)
        assert(icon == nil and img == nil, 'expected nil for bad icon')
    end

    -- safeColor: hex, var, rgb/rgba, named + Mantine shades, invalid
    assert(env.OxBridge.safeColor('#fff') == '#fff')
    assert(env.OxBridge.safeColor('#ffff') == '#ffff')
    assert(env.OxBridge.safeColor('#8fcbbf') == '#8fcbbf')
    assert(env.OxBridge.safeColor('#8fcbbf80') == '#8fcbbf80')
    assert(env.OxBridge.safeColor('var(--accent)') == 'var(--accent)')
    assert(env.OxBridge.safeColor('rgb(255, 128, 0)') == '#ff8000')
    assert(env.OxBridge.safeColor('rgba(255, 0, 0, 0.5)') == '#ff000080')

    local requiredColors = {
        'red', 'green', 'teal', 'mint', 'blue', 'cyan', 'yellow',
        'amber', 'orange', 'purple', 'violet', 'pink', 'gray', 'grey', 'white'
    }
    for _, name in ipairs(requiredColors) do
        local c1 = env.OxBridge.safeColor(name)
        local c2 = env.OxBridge.safeColor(name:upper() .. '.6')
        local c3 = env.OxBridge.safeColor(name .. '.0')
        assert(c1 and c1:match('^#%x%x%x%x%x%x$'), 'valid hex for ' .. name)
        assert(c2 == c1 and c3 == c1, 'shade stripping failed for ' .. name)
    end

    for _, bad in ipairs({ nil, 123, '', '#12', '#12345', 'var(--a;color:red)', 'notacolor', 'red; background:url(x)', 'rgb(300,0,0)' }) do
        assert(env.OxBridge.safeColor(bad) == nil, 'invalid color accepted: ' .. tostring(bad))
    end
end

-- ============================================================================
-- 4. notify.lua: notify, defaultNotify, banked sound, net event, fallback
-- ============================================================================
do
    local env = newEnv()
    local received, oxNotifies, oxEventNotifies = {}, {}, {}
    local soundSetting = true
    env.lib = {
        notify = function(payload)
            received[#received + 1] = payload
            return payload.id
        end,
        getSetting = function(key)
            if key == 'notifySound' then return soundSetting end
            return nil
        end,
    }

    env.loadScript('oxbridge/shared.lua')
    env.loadScript('oxbridge/hijack.lua')
    env.loadScript('oxbridge/notify.lua')

    env.AddEventHandler('__cfx_export_ox_lib_notify', function(setCB)
        setCB(function(d) oxNotifies[#oxNotifies + 1] = d end)
    end)
    env.AddEventHandler('__cfx_export_ox_lib_defaultNotify', function(setCB)
        setCB(function(d) oxNotifies[#oxNotifies + 1] = d end)
    end)
    env.AddEventHandler('ox_lib:notify', function(d)
        oxEventNotifies[#oxEventNotifies + 1] = d
    end)

    local notifyFn, defaultNotifyFn
    env.TriggerEvent('__cfx_export_ox_lib_notify', function(fn) notifyFn = fn end)
    env.TriggerEvent('__cfx_export_ox_lib_defaultNotify', function(fn) defaultNotifyFn = fn end)

    notifyFn({ title = 'Garage', description = 'Parked', type = 'inform', duration = 4500, id = 'g1' })
    assert(#received == 1)
    assert(received[1].type == 'info' and received[1].duration == 4500 and received[1].id == 'g1')

    defaultNotifyFn({ title = 'Alert', description = 'Saved', status = 'success' })
    assert(#received == 2 and received[2].type == 'success' and received[2].duration == 3000)

    -- String shorthand
    notifyFn('Quick hello')
    assert(#received == 3 and received[3].description == 'Quick hello' and received[3].title == '')

    -- Banked sound silences cortex sound and plays bank asynchronously
    notifyFn({ description = 'Banked', sound = { bank = 'HUD_MINI', name = 'PING', set = 'SET' } })
    assert(#received == 4 and received[4].sound == false)
    env.flushThreads()
    assert(#env.audioCalls == 4 and env.audioCalls[1].bank == 'HUD_MINI')

    -- Respects notifySound = false for banked sound
    soundSetting = false
    env.audioCalls = {}
    notifyFn({ description = 'Muted bank', sound = { bank = 'HUD_MINI', name = 'PING', set = 'SET' } })
    env.flushThreads()
    assert(#env.audioCalls == 0, 'banked sound muted when notifySound=false')
    soundSetting = true

    -- Untranslatable duration (> 600000) falls back to ox_lib
    notifyFn({ description = 'Forever', duration = 900000 })
    assert(#oxNotifies == 1, 'excessive duration falls back to ox_lib')

    -- UTF-8 safe clipping at 128 bytes
    local emoji = '\xF0\x9F\x9A\x97' -- 4-byte car emoji
    local longTitle = ('a'):rep(126) .. emoji
    notifyFn({ title = longTitle, description = 'x' })
    assert(#received[#received].title == 126, 'UTF-8 sequence not split mid-character')

    -- Boolean false title/description treated as omitted (not literal "false"), mixed-case type & status fallback
    notifyFn({ title = false, description = 'No title', type = 'Error' })
    assert(received[#received].title == '' and received[#received].description == 'No title' and received[#received].type == 'error')
    notifyFn({ title = 'Done', description = false, status = 'SUCCESS' })
    assert(received[#received].title == 'Done' and received[#received].description == '' and received[#received].type == 'success')

    -- Net event from server.lua
    env.TriggerEvent('cortex-lib:oxbridge:notify', { title = 'QBX', description = 'Hello', type = 'warning' })
    assert(received[#received].title == 'QBX' and received[#received].type == 'warning')

    env.convars.cortex_ox_replace = 'off'
    env.TriggerEvent('cortex-lib:oxbridge:notify', { title = 'QBX', description = 'Fallback', type = 'info' })
    assert(#oxEventNotifies == 1 and oxEventNotifies[1].description == 'Fallback')
end

-- ============================================================================
-- 5. textui.lua: position mapping, icon normalization/compaction, cross-owner
-- ============================================================================
do
    local env = newEnv()
    local shownCalls, hideCount, oxShows, oxHides = {}, 0, 0, 0
    local textUiOwner = nil

    env.lib = {
        showTextUI = function(text, opts)
            local owner = env.GetInvokingResource() or 'cortex-lib'
            if textUiOwner and textUiOwner ~= owner and owner ~= 'cortex-lib' then
                return false, 'not_owner'
            end
            textUiOwner = owner
            shownCalls[#shownCalls + 1] = { text = text, opts = opts, owner = owner }
            return true
        end,
        hideTextUI = function()
            local owner = env.GetInvokingResource() or 'cortex-lib'
            if textUiOwner and textUiOwner ~= owner and owner ~= 'cortex-lib' then
                return false
            end
            textUiOwner = nil
            hideCount = hideCount + 1
            return true
        end,
    }

    env.loadScript('oxbridge/shared.lua')
    env.loadScript('oxbridge/hijack.lua')
    env.loadScript('oxbridge/icons.lua')
    env.loadScript('oxbridge/textui.lua')

    env.AddEventHandler('__cfx_export_ox_lib_showTextUI', function(setCB)
        setCB(function() oxShows = oxShows + 1 end)
    end)
    env.AddEventHandler('__cfx_export_ox_lib_hideTextUI', function(setCB)
        setCB(function() oxHides = oxHides + 1 end)
    end)

    local showFn, hideFn, isOpenFn
    env.TriggerEvent('__cfx_export_ox_lib_showTextUI', function(fn) showFn = fn end)
    env.TriggerEvent('__cfx_export_ox_lib_hideTextUI', function(fn) hideFn = fn end)
    env.TriggerEvent('__cfx_export_ox_lib_isTextUIOpen', function(fn) isOpenFn = fn end)

    -- Position mappings + FA tuple icon
    env.setInvoking('res_a')
    showFn('[E] Open', { position = 'left-center', icon = { 'fas', 'car' } })
    assert(shownCalls[1].opts.position == 'bottom-left')
    assert(shownCalls[1].opts.icon == 'fa-solid fa-car')
    local isOpen, txt = isOpenFn()
    assert(isOpen == true and txt == '[E] Open')

    -- Duplicate text ignored
    showFn('[E] Open', { position = 'right-center' })
    assert(#shownCalls == 1)

    -- Cross-resource replacement handles not_owner cleanly via CreateThread (no ox fallback!)
    env.setInvoking('res_b')
    showFn('[E] Refuel', { position = 'right-center', icon = 'fa-regular fa-' .. ('a'):rep(120) })
    assert(oxShows == 0, 'cross-resource replacement does not fall back to ox_lib')
    env.setInvoking(nil)
    env.flushThreads()
    assert(#shownCalls == 2 and shownCalls[2].opts.position == 'bottom-right')
    assert(#shownCalls[2].opts.icon <= 128, 'overly long icon compacted to <= 128 bytes')

    -- top-center & default bottom-center + URL icon gracefully omitted
    env.setInvoking('res_b')
    showFn('[E] Top', { position = 'top-center', icon = 'https://example.com/a.png' })
    env.setInvoking(nil)
    env.flushThreads()
    assert(shownCalls[#shownCalls].opts.position == 'top-center' and shownCalls[#shownCalls].opts.icon == nil)

    env.setInvoking('res_b')
    showFn('[E] Default', {})
    env.setInvoking(nil)
    env.flushThreads()
    assert(shownCalls[#shownCalls].opts.position == 'bottom-center')

    -- Resource stop auto-hides
    env.TriggerEvent('onClientResourceStop', 'res_b')
    env.flushThreads()
    local openAfter, txtAfter = isOpenFn()
    assert(openAfter == false and txtAfter == nil and hideCount >= 1)
    assert(oxHides == 0)
end

-- ============================================================================
-- 6. progress.lua: bar/circle, invBusy, anim, prop, disable, cancel, fallback
-- ============================================================================
do
    local env = newEnv()
    local progressRequests = {}
    local progressRunning = false
    local progressCancelled = false
    local oxProgressCalls = 0
    local nextProgressResult = true

    env.lib = {
        progress = function(req)
            progressRequests[#progressRequests + 1] = req
            progressRunning = true
            progressCancelled = false
            -- Yield once so watch/cancel can run
            if coroutine.running() then coroutine.yield() end
            progressRunning = false
            return nextProgressResult and not progressCancelled
        end,
        cancelProgress = function()
            if env.GetInvokingResource() == nil then
                progressCancelled = true
            end
        end,
        isProgressActive = function()
            return progressRunning
        end,
    }

    env.loadScript('oxbridge/shared.lua')
    env.loadScript('oxbridge/hijack.lua')
    env.loadScript('oxbridge/progress.lua')

    env.AddEventHandler('__cfx_export_ox_lib_progressBar', function(setCB)
        setCB(function() oxProgressCalls = oxProgressCalls + 1; return true end)
    end)
    env.AddEventHandler('__cfx_export_ox_lib_progressCircle', function(setCB)
        setCB(function() oxProgressCalls = oxProgressCalls + 1; return true end)
    end)
    env.AddEventHandler('__cfx_export_ox_lib_progressActive', function(setCB)
        setCB(function() return false end)
    end)

    local barFn, circleFn, cancelFn, activeFn
    env.TriggerEvent('__cfx_export_ox_lib_progressBar', function(fn) barFn = fn end)
    env.TriggerEvent('__cfx_export_ox_lib_progressCircle', function(fn) circleFn = fn end)
    env.TriggerEvent('__cfx_export_ox_lib_cancelProgress', function(fn) cancelFn = fn end)
    env.TriggerEvent('__cfx_export_ox_lib_progressActive', function(fn) activeFn = fn end)

    -- Run progressCircle with anim, prop, disable in a coroutine
    local result
    local co = coroutine.create(function()
        result = circleFn({
            duration = 2500,
            label = 'Lockpicking',
            canCancel = true,
            anim = { dict = 'anim@test', clip = 'idle' },
            prop = { model = 'prop_tool_screwdvr01', bone = 60309, pos = { x = 0, y = 0, z = 0 }, rot = { x = 0, y = 0, z = 0 } },
            disable = { sprint = true, duck = true, car = true, mouse = true, combat = true },
        })
    end)

    local ok, err = coroutine.resume(co)
    assert(ok, tostring(err))
    assert(env.LocalPlayer.state.invBusy == true, 'invBusy set while progress active')
    assert(activeFn() == true, 'progressActive true while active')
    assert(#env.serverEvents == 1 and env.serverEvents[1].name == 'ox_lib:progressProps')

    -- Step spawned threads (watch + display)
    local spawned = env.drainThreads()
    assert(#spawned == 2, 'watch + display threads spawned')
    local watchCo = coroutine.create(spawned[1])
    local displayCo = coroutine.create(spawned[2])
    assert(coroutine.resume(watchCo))
    assert(coroutine.resume(displayCo))

    -- Verify ox_lib control parity in watch loop (sprint=21, duck=36, veh_exit=75, veh_mouse=106)
    assert(env.disabledControls[21] and env.disabledControls[36] and env.disabledControls[75] and env.disabledControls[106])
    assert(progressRequests[1].style == 'circle' and progressRequests[1].position == 'middle')

    -- Complete lib.progress and step main coroutine to finish
    assert(coroutine.resume(displayCo))
    while coroutine.status(co) ~= 'dead' do
        assert(coroutine.resume(co))
    end
    assert(result == true, 'progressCircle completed true')
    assert(env.LocalPlayer.state.invBusy == false, 'invBusy restored')
    assert(activeFn() == false, 'progressActive false after completion')
    assert(#env.serverEvents == 2 and env.serverEvents[2].args[1] == nil, 'progressProps cleared')

    -- Verify anim play + stop ran
    local sawPlay, sawStop = false, false
    for _, call in ipairs(env.animCalls) do
        if call.op == 'play' and call.dict == 'anim@test' then sawPlay = true end
        if call.op == 'stop' and call.dict == 'anim@test' then sawStop = true end
    end
    assert(sawPlay and sawStop, 'anim dict played and stopped')

    -- Cross-resource cancelProgress() cancels active bar + scenario anim cleanup
    local cancelResult
    local co2 = coroutine.create(function()
        cancelResult = barFn({
            duration = 5000,
            label = 'Repairing',
            canCancel = true,
            anim = { scenario = 'WORLD_HUMAN_WELDING' },
        })
    end)
    assert(coroutine.resume(co2))
    local spawned2 = env.drainThreads()
    local displayCo2 = coroutine.create(spawned2[2])
    assert(coroutine.resume(displayCo2))

    env.setInvoking('another_script')
    cancelFn()
    env.setInvoking(nil)
    env.flushThreads() -- runs CreateThread cancelCortex with nil invoking resource
    assert(progressCancelled == true, 'cross-resource cancelProgress cancelled lib.progress')
    assert(coroutine.resume(displayCo2))
    while coroutine.status(co2) ~= 'dead' do
        assert(coroutine.resume(co2))
    end
    assert(cancelResult == false, 'cancelled progress returned false')
    local sawScenario, sawClear = false, false
    for _, call in ipairs(env.animCalls) do
        if call.op == 'scenario' and call.scenario == 'WORLD_HUMAN_WELDING' then sawScenario = true end
        if call.op == 'clear' then sawClear = true end
    end
    assert(sawScenario and sawClear, 'scenario started and cleared')

    -- Ragdoll interrupt aborts progress unless allowRagdoll = true
    local ragdollResult
    local co3 = coroutine.create(function()
        ragdollResult = barFn({ duration = 3000, label = 'Eating' })
    end)
    assert(coroutine.resume(co3))
    local spawned3 = env.drainThreads()
    local watchCo3 = coroutine.create(spawned3[1])
    local displayCo3 = coroutine.create(spawned3[2])
    assert(coroutine.resume(displayCo3))
    env.pedState.ragdoll = true
    assert(coroutine.resume(watchCo3))
    assert(progressCancelled == true, 'ragdoll interrupt cancelled progress')
    assert(coroutine.resume(displayCo3))
    while coroutine.status(co3) ~= 'dead' do
        assert(coroutine.resume(co3))
    end
    assert(ragdollResult == false, 'interrupted progress returned false')
    env.pedState.ragdoll = false

    -- Concurrent progress queue: second waits until first completes
    local firstDone, secondDone = nil, nil
    local q1 = coroutine.create(function() firstDone = barFn({ duration = 1000, label = 'First' }) end)
    local q2 = coroutine.create(function() secondDone = barFn({ duration = 1000, label = 'Second' }) end)
    assert(coroutine.resume(q1))
    assert(coroutine.resume(q2)) -- yields in waitTurn() while q1 active
    assert(secondDone == nil and coroutine.status(q2) == 'suspended')
    local spQ1 = env.drainThreads()
    local dQ1 = coroutine.create(spQ1[2])
    assert(coroutine.resume(dQ1))
    assert(coroutine.resume(dQ1))
    while coroutine.status(q1) ~= 'dead' do assert(coroutine.resume(q1)) end
    assert(firstDone == true)
    assert(coroutine.resume(q2)) -- now starts Second!
    local spQ2 = env.drainThreads()
    local dQ2 = coroutine.create(spQ2[2])
    assert(coroutine.resume(dQ2))
    assert(coroutine.resume(dQ2))
    while coroutine.status(q2) ~= 'dead' do assert(coroutine.resume(q2)) end
    assert(secondDone == true, 'queued second progress completed after first')

    -- Untranslatable duration falls back to ox_lib
    local fbResult = barFn({ duration = 0, label = 'Invalid' })
    assert(fbResult == true and oxProgressCalls == 1)
end

-- ============================================================================
-- 7. server.lua: qbx_core:Notify interception & routing
-- ============================================================================
do
    local env = newEnv()
    env.loadScript('oxbridge/shared.lua')
    env.loadScript('oxbridge/server.lua')

    env.setInvoking('qbx_policejob')
    local qbxNotify
    env.TriggerEvent('__cfx_export_qbx_core_Notify', function(fn) qbxNotify = fn end)
    env.setInvoking(nil)

    qbxNotify(12, 'Arrested', 'error', 4000)
    assert(#env.clientEvents == 1)
    assert(env.clientEvents[1].name == 'cortex-lib:oxbridge:notify')
    assert(env.clientEvents[1].target == 12)
    assert(env.clientEvents[1].args[1].description == 'Arrested' and env.clientEvents[1].args[1].type == 'error')

    qbxNotify(12, { text = 'Bank', caption = '+$500' }, 'success', 3000)
    assert(env.clientEvents[2].args[1].title == 'Bank' and env.clientEvents[2].args[1].description == '+$500')

    -- When notify disabled -> falls back to ox_lib:notify
    env.convars.cortex_ox_replace = 'progress'
    qbxNotify(12, 'Title', 'info', 2000, 'Sub')
    assert(env.clientEvents[3].name == 'ox_lib:notify')
    assert(env.clientEvents[3].args[1].title == 'Title' and env.clientEvents[3].args[1].description == 'Sub')

    -- Cleanup on self stop
    env.TriggerEvent('onResourceStop', 'cortex-lib')
    assert(qbxNotify == nil, 'server.lua clears consumer callback on stop')
end

-- ============================================================================
-- 8. status.lua: oxBridgeStatus export, /cortexox, conditional /oxbridge
-- ============================================================================
do
    local env = newEnv()
    env.lib = { notify = function(p) return p.id end, showTextUI = function() return true end, hideTextUI = function() return true end }
    env.loadScript('oxbridge/shared.lua')
    env.loadScript('oxbridge/hijack.lua')
    env.loadScript('oxbridge/icons.lua')
    env.loadScript('oxbridge/notify.lua')
    env.loadScript('oxbridge/textui.lua')
    env.loadScript('oxbridge/status.lua')

    -- Register ox_lib handlers after cortex-lib
    env.AddEventHandler('__cfx_export_ox_lib_notify', function(setCB) setCB(function() end) end)
    env.AddEventHandler('__cfx_export_ox_lib_showTextUI', function(setCB) setCB(function() end) end)

    assert(type(env.exported.oxBridgeStatus) == 'function', 'oxBridgeStatus exported')
    assert(type(env.commands.cortexox) == 'function', '/cortexox registered')
    assert(type(env.commands.oxbridge) == 'function', '/oxbridge registered when cortex-oxbridge inactive')

    env.commands.cortexox()
    assert(#env.printed >= 3, 'status command prints summary + export rows')
    assertNoColorLeak(env.printed)

    local report = env.exported.oxBridgeStatus()
    assert(report.oxPresent == true and report.oxState == 'started' and report.externalBridge == false)
    assert(report.startOrder == 'before_ox_lib')
    for _, s in ipairs(env.OxBridge.SURFACES) do
        local expected = (s == 'inventory' or s == 'target') and 'off' or 'cortex-lib'
        assert(report.surfaces[s] == expected, 'surface report for ' .. s)
    end
    assert(report.exports.notify.first == true and report.exports.notify.surface == 'notify')

    -- When cortex-oxbridge is active at load time, /oxbridge is NOT registered
    local env2 = newEnv()
    env2.resourceStates['cortex-oxbridge'] = 'started'
    env2.loadScript('oxbridge/shared.lua')
    env2.loadScript('oxbridge/hijack.lua')
    env2.loadScript('oxbridge/status.lua')
    assert(type(env2.commands.cortexox) == 'function', '/cortexox still registered')
    assert(env2.commands.oxbridge == nil, '/oxbridge skipped when cortex-oxbridge active')
    local report2 = env2.exported.oxBridgeStatus()
    assert(report2.externalBridge == true and report2.startOrder == 'deferred')
    assert(report2.surfaces.notify == 'cortex-oxbridge')
    assert(report2.netHook.state == 'deferred' and report2.netHook.active == false)
end

-- ============================================================================
-- 9. ox_lib_hook.lua: ox_lib:notify / ox_lib:defaultNotify / ox_lib:alertDialog
-- ============================================================================
do
    -- Shared event bus between cortex-lib VM and ox_lib VM (simulating FiveM cross-resource events + funcrefs)
    local env = newEnv()
    local received, alerts, rawOxNotifies, rawOxDefaults, rawOxAlerts = {}, {}, {}, {}, {}

    env.lib = {
        notify = function(payload)
            received[#received + 1] = payload
            return payload.id
        end,
        alertDialog = function(payload)
            alerts[#alerts + 1] = payload
            return 'confirm', 'chosen'
        end,
    }

    -- Wrap cross-resource callback args as FiveM Cfx funcref callable tables (type == 'table')
    local function wrapFuncref(fn)
        return setmetatable({ __cfx_functionReference = 'ref:' .. tostring(fn) }, {
            __call = function(_, ...) return fn(...) end,
        })
    end

    env.loadScript('oxbridge/shared.lua')
    env.loadScript('oxbridge/hijack.lua')
    env.loadScript('oxbridge/icons.lua')
    env.loadScript('oxbridge/notify.lua')
    env.loadScript('oxbridge/dialogs.lua')
    env.loadScript('oxbridge/status.lua')

    -- Build a separate ox_lib VM that loads oxbridge/ox_lib_hook.lua BEFORE notify.lua & alert.lua
    local oxEnv = setmetatable({}, { __index = _G })
    local oxPrinted = {}
    oxEnv.lib = {}
    function oxEnv.print(line) oxPrinted[#oxPrinted + 1] = tostring(line) end
    function oxEnv.GetCurrentResourceName() return 'ox_lib' end
    function oxEnv.GetResourceState(name) return env.GetResourceState(name) end
    function oxEnv.AddEventHandler(name, fn)
        return env.AddEventHandler(name, function(...)
            local args = { ... }
            for i = 1, #args do
                if type(args[i]) == 'function' then args[i] = wrapFuncref(args[i]) end
            end
            return fn(table.unpack(args))
        end)
    end
    function oxEnv.RegisterNetEvent(name, cb)
        -- Mirrors FiveM scheduler.lua: RegisterNetEvent delegates cb to global AddEventHandler!
        if cb then return oxEnv.AddEventHandler(name, cb) end
    end
    function oxEnv.TriggerEvent(name, ...) return env.TriggerEvent(name, ...) end
    function oxEnv.SetTimeout(ms, fn) return env.SetTimeout(ms, fn) end
    oxEnv.exports = setmetatable({}, {
        __index = function(_, res)
            assert(res == 'cortex-lib', 'unexpected export resource: ' .. tostring(res))
            return setmetatable({}, {
                __index = function(_, fnName)
                    return function(_, ...)
                        local target = env.exported[fnName]
                        assert(target, 'missing export ' .. tostring(fnName))
                        return target(...)
                    end
                end,
            })
        end,
    })

    -- Load hook FIRST inside ox_lib
    local hookChunk, hookErr = loadfile('oxbridge/ox_lib_hook.lua', 't', oxEnv)
    assert(hookChunk, 'loadfile ox_lib_hook.lua failed: ' .. tostring(hookErr))
    hookChunk()

    -- Now simulate ox_lib/resource/interface/client/notify.lua and alert.lua
    oxEnv.lib.notify = function(d) rawOxNotifies[#rawOxNotifies + 1] = d end
    oxEnv.lib.defaultNotify = function(d) rawOxDefaults[#rawOxDefaults + 1] = d end
    oxEnv.lib.alertDialog = function(d, t) rawOxAlerts[#rawOxAlerts + 1] = { data = d, timeout = t } end
    env.AddEventHandler('__cfx_export_ox_lib_notify', function(setCB) setCB(oxEnv.lib.notify) end)
    env.AddEventHandler('__cfx_export_ox_lib_defaultNotify', function(setCB) setCB(oxEnv.lib.defaultNotify) end)
    env.AddEventHandler('__cfx_export_ox_lib_alertDialog', function(setCB) setCB(oxEnv.lib.alertDialog) end)

    -- Test 2-arg RegisterNetEvent (ox_lib:notify, ox_lib:alertDialog) AND split RegisterNetEvent + AddEventHandler (ox_lib:defaultNotify)
    oxEnv.RegisterNetEvent('ox_lib:notify', oxEnv.lib.notify)
    oxEnv.RegisterNetEvent('ox_lib:defaultNotify')
    oxEnv.AddEventHandler('ox_lib:defaultNotify', oxEnv.lib.defaultNotify)
    oxEnv.RegisterNetEvent('ox_lib:alertDialog', oxEnv.lib.alertDialog)

    env.flushTimers()
    env.TriggerEvent('onClientResourceStart', 'ox_lib')
    assert(#env.printed == 0, 'no missing-hook warning when ox_lib_hook.lua is installed, got: ' .. tostring(env.printed[1]))
    assert(#oxPrinted == 0, 'no warnings printed by ox_lib_hook.lua')

    local report = env.exported.oxBridgeStatus()
    assert(report.netHook.state == 'active' and report.netHook.active == true and report.netHook.late == false)
    assert(report.netHook.events['ox_lib:notify'].hooked == true)
    assert(report.netHook.events['ox_lib:defaultNotify'].hooked == true)
    assert(report.netHook.events['ox_lib:alertDialog'].hooked == true)

    -- 9a: Direct TriggerClientEvent('ox_lib:notify', ...) renders ONLY in Cortex (no double draw!)
    env.TriggerEvent('ox_lib:notify', { description = 'You have discarded all items from your inventory.', type = 'inform' })
    assert(#received == 1 and received[1].description == 'You have discarded all items from your inventory.' and received[1].type == 'info')
    assert(#rawOxNotifies == 0, 'ox_lib notify suppressed when bridged')

    -- 9b: Direct TriggerClientEvent('ox_lib:defaultNotify', ...) renders ONLY in Cortex
    env.TriggerEvent('ox_lib:defaultNotify', { title = 'Inventory', description = 'Cleared', status = 'warning' })
    assert(#received == 2 and received[2].title == 'Inventory' and received[2].type == 'warning')
    assert(#rawOxDefaults == 0, 'ox_lib defaultNotify suppressed when bridged')

    -- 9c: Direct TriggerClientEvent('ox_lib:alertDialog', ...) renders ONLY in Cortex
    env.TriggerEvent('ox_lib:alertDialog', { header = 'Warning', content = 'Server notice', centered = true }, 5000)
    assert(#alerts == 1 and alerts[1].header == 'Warning' and alerts[1].timeout == 5000)
    assert(#rawOxAlerts == 0, 'ox_lib alertDialog suppressed when bridged')

    -- 9d: Untranslatable duration falls back cleanly to raw ox_lib once
    env.TriggerEvent('ox_lib:notify', { description = 'Too long', duration = 900000 })
    assert(#received == 2 and #rawOxNotifies == 1 and rawOxNotifies[1].description == 'Too long')

    -- 9e: cortex-lib:oxbridge:notify untranslatable fallback goes straight to raw ox_lib without re-entering net hook
    local callsBefore = env.exported.oxBridgeStatus().netHook.events['ox_lib:notify'].calls
    env.TriggerEvent('cortex-lib:oxbridge:notify', { description = 'Server too long', duration = 900000 })
    assert(#rawOxNotifies == 2 and rawOxNotifies[2].description == 'Server too long')
    assert(env.exported.oxBridgeStatus().netHook.events['ox_lib:notify'].calls == callsBefore, 'no re-entry into net hook')

    -- 9f: Disabling notify via convar routes ox_lib:notify back to raw ox_lib
    env.convars.cortex_ox_replace = 'progress'
    env.TriggerEvent('ox_lib:notify', { description = 'Back to ox', type = 'info' })
    assert(#rawOxNotifies == 3 and rawOxNotifies[3].description == 'Back to ox')
    env.TriggerEvent('ox_lib:alertDialog', { header = 'Ox Alert', content = 'Raw' })
    assert(#rawOxAlerts == 1 and rawOxAlerts[1].data.header == 'Ox Alert')
    env.convars.cortex_ox_replace = 'all'

    -- 9g: Stopping cortex-lib transparently restores raw ox_lib
    env.resourceStates['cortex-lib'] = 'stopped'
    env.TriggerEvent('ox_lib:notify', { description = 'Cortex stopped' })
    assert(#rawOxNotifies == 4 and rawOxNotifies[4].description == 'Cortex stopped')
    env.resourceStates['cortex-lib'] = 'started'

    -- 9h: /cortexox prints net events cleanly with no color leak
    env.commands.cortexox()
    assertNoColorLeak(env.printed)
    local sawHookLine = false
    for _, line in ipairs(env.printed) do
        if line:find('hooked via ox_lib_hook.lua', 1, true) then sawHookLine = true end
    end
    assert(sawHookLine, '/cortexox prints active net hook status')

    -- 9i: Late-loaded ox_lib_hook.lua warns and reports late = true
    local lateEnv = newEnv()
    lateEnv.lib = { notify = function(p) return p.id end }
    lateEnv.loadScript('oxbridge/shared.lua')
    lateEnv.loadScript('oxbridge/hijack.lua')
    lateEnv.loadScript('oxbridge/notify.lua')
    lateEnv.loadScript('oxbridge/status.lua')

    local lateOx = setmetatable({}, { __index = _G })
    local lateOxPrinted = {}
    lateOx.lib = { notify = function() end } -- already loaded before hook!
    function lateOx.print(line) lateOxPrinted[#lateOxPrinted + 1] = tostring(line) end
    function lateOx.GetCurrentResourceName() return 'ox_lib' end
    function lateOx.GetResourceState(name) return lateEnv.GetResourceState(name) end
    function lateOx.AddEventHandler(name, fn) return lateEnv.AddEventHandler(name, fn) end
    function lateOx.RegisterNetEvent(name, cb) if cb then return lateEnv.AddEventHandler(name, cb) end end
    function lateOx.TriggerEvent(name, ...) return lateEnv.TriggerEvent(name, ...) end
    function lateOx.SetTimeout(ms, fn) return lateEnv.SetTimeout(ms, fn) end
    assert(loadfile('oxbridge/ox_lib_hook.lua', 't', lateOx))()
    assert(#lateOxPrinted == 1 and lateOxPrinted[1]:find('above client_scripts', 1, true))
    assertNoColorLeak(lateOxPrinted)
    local lateReport = lateEnv.exported.oxBridgeStatus()
    assert(lateReport.netHook.state == 'late' and lateReport.netHook.late == true and lateReport.netHook.active == false)

    -- 9j: Missing hook prints startup tip once when ox_lib starts without hook
    local missEnv = newEnv()
    missEnv.lib = { notify = function(p) return p.id end }
    missEnv.loadScript('oxbridge/shared.lua')
    missEnv.loadScript('oxbridge/hijack.lua')
    missEnv.loadScript('oxbridge/notify.lua')
    missEnv.loadScript('oxbridge/status.lua')
    missEnv.AddEventHandler('__cfx_export_ox_lib_notify', function(setCB) setCB(function() end) end)
    missEnv.AddEventHandler('__cfx_export_ox_lib_defaultNotify', function(setCB) setCB(function() end) end)
    missEnv.TriggerEvent('onClientResourceStart', 'ox_lib')
    assert(#missEnv.printed == 1 and missEnv.printed[1]:find('ox_lib_hook.lua', 1, true), 'missing hook tip logged once')
    assertNoColorLeak(missEnv.printed)
    local missReport = missEnv.exported.oxBridgeStatus()
    assert(missReport.netHook.state == 'missing' and missReport.netHook.active == false)

    -- 9k: Non-ox_lib resource loading ox_lib_hook.lua is a safe no-op
    local otherEnv = setmetatable({}, { __index = _G })
    local otherWrapped = false
    function otherEnv.GetCurrentResourceName() return 'my_script' end
    function otherEnv.AddEventHandler() otherWrapped = true end
    function otherEnv.RegisterNetEvent() otherWrapped = true end
    assert(loadfile('oxbridge/ox_lib_hook.lua', 't', otherEnv))()
    assert(otherWrapped == false, 'ox_lib_hook.lua no-ops outside ox_lib')
end

io.write('oxbridge core: shared/hijack/icons/notify/textui/progress/server/status/hook passed\n')
