local function surfaceState(surface)
    if OxBridge.externalBridgeActive() then return 'cortex-oxbridge' end
    if surface == 'inventory' then return OxBridge.inventoryState and OxBridge.inventoryState() or 'off' end
    if surface == 'target' then return OxBridge.targetState and OxBridge.targetState() or 'off' end
    if not OxBridge.enabled(surface) then return 'off' end
    if not OxBridge.oxPresent() then return 'waiting for ox_lib' end
    return 'cortex-lib'
end

local function resolveStartOrder(oxPresent, externalBridge, entries)
    if externalBridge then return 'deferred' end
    if not oxPresent then return 'no_ox_lib' end
    local anyFirst, anyLate = false, false
    for _, entry in ipairs(entries) do
        if entry.first == false then
            anyLate = true
        elseif entry.first == true then
            anyFirst = true
        end
    end
    if anyLate then return 'after_ox_lib' end
    if anyFirst then return 'before_ox_lib' end
    return 'unprobed'
end

local function resolveNetHookState(oxPresent, externalBridge, hook)
    if externalBridge then return 'deferred' end
    if not oxPresent then return 'no_ox_lib' end
    if hook.active then return 'active' end
    if hook.late then return 'late' end
    return 'missing'
end

local function status()
    local oxPresent = OxBridge.oxPresent()
    local externalBridge = OxBridge.externalBridgeActive()
    local entries = OxBridge.entries()
    local hook = (oxPresent and not externalBridge and type(OxBridge.probeHook) == 'function')
        and OxBridge.probeHook(false)
        or (type(OxBridge.netHook) == 'function' and OxBridge.netHook() or { active = false, late = false, events = {} })
    local netEvents = {}
    local netList = type(OxBridge.netEntries) == 'function' and OxBridge.netEntries() or {}

    local report = {
        oxPresent = oxPresent,
        oxState = GetResourceState('ox_lib'),
        externalBridge = externalBridge,
        startOrder = resolveStartOrder(oxPresent, externalBridge, entries),
        surfaces = {},
        exports = {},
        netHook = {
            state = resolveNetHookState(oxPresent, externalBridge, hook),
            active = hook.active == true,
            late = hook.late == true,
            events = netEvents,
        },
    }

    for _, surface in ipairs(OxBridge.SURFACES) do
        report.surfaces[surface] = surfaceState(surface)
    end

    for _, entry in ipairs(entries) do
        if entry.name == 'registerMenu' and entry.first == false and report.surfaces.menu == 'cortex-lib' then
            report.surfaces.menu = 'ox_lib'
        end
        report.exports[entry.name] = {
            surface = entry.surface,
            enabled = OxBridge.enabled(entry.surface),
            first = entry.first,
            handlers = entry.handlers,
            position = entry.position,
            consumers = OxBridge.consumers(entry),
            calls = entry.calls,
            fallbacks = entry.fallbacks,
        }
    end

    for _, entry in ipairs(netList) do
        netEvents[entry.name] = {
            surface = entry.surface,
            enabled = OxBridge.enabled(entry.surface),
            hooked = hook.active == true and hook.events[entry.name] == true,
            calls = entry.calls,
            fallbacks = entry.fallbacks,
        }
    end

    return report
end

exports('oxBridgeStatus', status)

local ORDER_LABELS = {
    before_ox_lib = 'before ox_lib (wins on first call)',
    after_ox_lib = 'after ox_lib',
    deferred = 'deferred to standalone cortex-oxbridge',
    no_ox_lib = 'ox_lib not running',
    unprobed = 'not probed',
}

local NET_HOOK_LABELS = {
    active = 'hooked via ox_lib_hook.lua',
    late = "loaded too late — move client_script '@cortex-lib/oxbridge/ox_lib_hook.lua' above client_scripts in ox_lib/fxmanifest.lua",
    missing = "not hooked — add client_script '@cortex-lib/oxbridge/ox_lib_hook.lua' above client_scripts in ox_lib/fxmanifest.lua",
    deferred = 'deferred to standalone cortex-oxbridge',
    no_ox_lib = 'ox_lib not running',
}

local function printStatus()
    if type(OxBridge.probeAll) == 'function' then
        OxBridge.probeAll(false)
    end
    local report = status()
    local parts = {}
    for _, surface in ipairs(OxBridge.SURFACES) do
        parts[#parts + 1] = ('%s: %s'):format(surface, report.surfaces[surface])
    end

    print(('^5[cortex-lib oxbridge]^7 ox_lib=%s | order=%s^7'):format(
        tostring(report.oxState),
        ORDER_LABELS[report.startOrder] or report.startOrder
    ))
    print(('^5[cortex-lib oxbridge]^7 %s^7'):format(table.concat(parts, ', ')))
    print(('^5[cortex-lib oxbridge]^7 net events: %s^7'):format(
        NET_HOOK_LABELS[report.netHook.state] or report.netHook.state
    ))

    for _, entry in ipairs(OxBridge.entries()) do
        local row = report.exports[entry.name]
        local orderText = row.first == true and 'wins on first call'
            or (row.first == false and row.surface == 'menu' and 'stays with ox_lib')
            or (row.first == false and 'wins from the second call' or 'not probed')
        print(('  %-22s [%-10s] consumers %d, calls %d, ox fallbacks %d, %s'):format(
            entry.name, row.surface, row.consumers, row.calls, row.fallbacks, orderText
        ))
    end

    if type(OxBridge.netEntries) == 'function' then
        for _, entry in ipairs(OxBridge.netEntries()) do
            local row = report.netHook.events[entry.name]
            local hookText = row.hooked and 'hooked' or 'ox_lib direct'
            print(('  %-22s [%-10s] net event, calls %d, ox fallbacks %d, %s'):format(
                entry.name, row.surface, row.calls, row.fallbacks, hookText
            ))
        end
    end
end

RegisterCommand('cortexox', printStatus, false)

if not OxBridge.externalBridgeActive() then
    RegisterCommand('oxbridge', printStatus, false)
end

if OxBridge.oxPresent() then
    CreateThread(function()
        while GetResourceState('ox_lib') == 'starting' do Wait(100) end
        if GetResourceState('ox_lib') ~= 'started' then return end
        Wait(500)
        if type(OxBridge.probeAll) == 'function' then
            OxBridge.probeAll(true)
        end
    end)
end
