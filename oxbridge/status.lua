local function surfaceState(surface)
    if OxBridge.externalBridgeActive() then return 'cortex-oxbridge' end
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

local function status()
    local oxPresent = OxBridge.oxPresent()
    local externalBridge = OxBridge.externalBridgeActive()
    local entries = OxBridge.entries()
    local report = {
        oxPresent = oxPresent,
        oxState = GetResourceState('ox_lib'),
        externalBridge = externalBridge,
        startOrder = resolveStartOrder(oxPresent, externalBridge, entries),
        surfaces = {},
        exports = {},
    }

    for _, surface in ipairs(OxBridge.SURFACES) do
        report.surfaces[surface] = surfaceState(surface)
    end

    for _, entry in ipairs(entries) do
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

    return report
end

exports('oxBridgeStatus', status)

local ORDER_LABELS = {
    before_ox_lib = 'before ox_lib (wins on first call)',
    after_ox_lib = 'after ox_lib (wins from second call)',
    deferred = 'deferred to standalone cortex-oxbridge',
    no_ox_lib = 'ox_lib not running',
    unprobed = 'not probed',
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

    for _, entry in ipairs(OxBridge.entries()) do
        local row = report.exports[entry.name]
        local orderText = row.first == true and 'wins on first call'
            or (row.first == false and 'wins from the second call' or 'not probed')
        print(('  %-22s [%-10s] consumers %d, calls %d, ox fallbacks %d, %s'):format(
            entry.name, row.surface, row.consumers, row.calls, row.fallbacks, orderText
        ))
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
