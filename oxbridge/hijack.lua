local RESOURCE = GetCurrentResourceName()
local entries, order = {}, {}
local netEntries, netOrder = {}, {}
local capturing, probing = false, nil
local anonymous = 0
local lateTipLogged = false
local hookTipLogged = false
local hookInfo = { active = false, late = false, events = {} }

local function eventName(name)
    return ('__cfx_export_ox_lib_%s'):format(name)
end

function OxBridge.define(surface, name, implementation)
    local existing = entries[name]
    if existing then
        existing.surface = surface
        existing.impl = implementation
        return
    end

    local entry = {
        surface = surface,
        name = name,
        impl = implementation,
        holders = {},
        calls = 0,
        fallbacks = 0,
        first = nil,
        handlers = nil,
        position = nil,
        original = nil,
    }
    entry.fn = function(...)
        entry.calls = entry.calls + 1
        if not OxBridge.enabled(entry.surface) then
            return OxBridge.fallback(name, ...)
        end
        return entry.impl(...)
    end
    entries[name] = entry
    order[#order + 1] = name

    AddEventHandler(eventName(name), function(setCB)
        if capturing then return end
        if probing then
            probing.ours = probing.seen + 1
            setCB(entry.fn)
            return
        end
        if OxBridge.externalBridgeActive() then return end
        setCB(entry.fn)
        anonymous = anonymous + 1
        local consumer = GetInvokingResource() or ('#' .. anonymous)
        entry.holders[consumer] = setCB
        if entry.surface == 'menu' then return end
        SetTimeout(0, function()
            if entry.holders[consumer] == setCB and not OxBridge.externalBridgeActive() then
                pcall(setCB, entry.fn)
            end
        end)
    end)
end

function OxBridge.original(name)
    local entry = entries[name]
    if not entry then return nil end
    if entry.original == nil and OxBridge.oxPresent() then
        capturing = true
        local ok = pcall(TriggerEvent, eventName(name), function(fn) entry.original = fn end)
        capturing = false
        if not ok then entry.original = nil end
    end
    return entry.original
end

function OxBridge.fallback(name, ...)
    local entry = entries[name]
    if entry then entry.fallbacks = entry.fallbacks + 1 end
    local original = OxBridge.original(name)
    if not original then return nil end
    return original(...)
end

function OxBridge.probe(name)
    local entry = entries[name]
    if not entry or not OxBridge.oxPresent() then return nil end
    local state = { seen = 0 }
    probing = state
    pcall(TriggerEvent, eventName(name), function() state.seen = state.seen + 1 end)
    probing = nil
    entry.handlers = state.seen
    entry.position = state.ours
    entry.first = state.ours ~= nil and state.ours == state.seen
    return entry.first
end

function OxBridge.probeAll(announceLate)
    local late = {}
    if not OxBridge.oxPresent() then return late end
    for _, name in ipairs(order) do
        local entry = entries[name]
        if OxBridge.probe(name) == false and OxBridge.enabled(entry.surface) then
            late[#late + 1] = name
        end
        OxBridge.original(name)
    end
    if announceLate and #late > 0 and not lateTipLogged and not OxBridge.externalBridgeActive() then
        lateTipLogged = true
        print("^3[cortex-lib]^7 Started after ox_lib. Put 'ensure cortex-lib' before 'ensure ox_lib' in server.cfg so every script's first call also uses Cortex.^7")
    end
    OxBridge.probeHook(announceLate)
    return late
end

local function applyHookInfo(info)
    if type(info) ~= 'table' then return end
    local events = {}
    if type(info.events) == 'table' then
        for name, value in pairs(info.events) do
            if value == true then events[name] = true end
        end
    end
    hookInfo = {
        active = info.active == true,
        late = info.late == true,
        events = events,
    }
end

function OxBridge.defineNetEvent(surface, name)
    local existing = netEntries[name]
    if existing then
        existing.surface = surface
        return
    end
    netEntries[name] = {
        surface = surface,
        name = name,
        calls = 0,
        fallbacks = 0,
    }
    netOrder[#netOrder + 1] = name
end

function OxBridge.recordNetCall(name)
    local entry = netEntries[name]
    if entry then entry.calls = entry.calls + 1 end
end

function OxBridge.recordNetFallback(name)
    local entry = netEntries[name]
    if entry then entry.fallbacks = entry.fallbacks + 1 end
end

function OxBridge.netEntries()
    local list = {}
    for _, name in ipairs(netOrder) do list[#list + 1] = netEntries[name] end
    return list
end

function OxBridge.netHook()
    local events = {}
    for name, value in pairs(hookInfo.events) do events[name] = value end
    return {
        active = hookInfo.active,
        late = hookInfo.late,
        events = events,
    }
end

function OxBridge.probeHook(announceMissing)
    hookInfo = { active = false, late = false, events = {} }
    if not OxBridge.oxPresent() then return OxBridge.netHook() end
    pcall(TriggerEvent, 'cortex-lib:oxbridge:hookProbe', function(info)
        applyHookInfo(info)
    end)
    if announceMissing and #netOrder > 0 and not hookInfo.active and not hookTipLogged and not OxBridge.externalBridgeActive() then
        local anyEnabled = false
        for _, name in ipairs(netOrder) do
            if OxBridge.enabled(netEntries[name].surface) then
                anyEnabled = true
                break
            end
        end
        if anyEnabled then
            hookTipLogged = true
            if hookInfo.late then
                print("^3[cortex-lib]^7 ox_lib_hook.lua loaded after ox_lib's client scripts. Move client_script '@cortex-lib/oxbridge/ox_lib_hook.lua' above client_scripts in ox_lib/fxmanifest.lua.^7")
            else
                print("^3[cortex-lib]^7 Direct TriggerClientEvent('ox_lib:notify', ...) events still draw in ox_lib. Add client_script '@cortex-lib/oxbridge/ox_lib_hook.lua' above client_scripts in ox_lib/fxmanifest.lua to route them through Cortex.^7")
            end
        end
    end
    return OxBridge.netHook()
end

AddEventHandler('cortex-lib:oxbridge:hookReady', function(info)
    applyHookInfo(info)
end)

function OxBridge.entries()
    local list = {}
    for _, name in ipairs(order) do list[#list + 1] = entries[name] end
    return list
end

function OxBridge.consumers(entry)
    if type(entry) ~= 'table' or type(entry.holders) ~= 'table' then return 0 end
    local count = 0
    for _ in pairs(entry.holders) do count = count + 1 end
    return count
end

AddEventHandler('onResourceStop', function(resource)
    if resource ~= RESOURCE then return end
    for _, entry in pairs(entries) do
        for _, setCB in pairs(entry.holders) do pcall(setCB, nil) end
        entry.holders = {}
    end
end)

AddEventHandler('onClientResourceStop', function(resource)
    if resource == RESOURCE then return end
    if resource == 'ox_lib' then
        lateTipLogged = false
        hookTipLogged = false
        hookInfo = { active = false, late = false, events = {} }
    end
    for _, entry in pairs(entries) do
        if resource == 'ox_lib' then
            entry.original = nil
            entry.holders = {}
            entry.first = nil
            entry.handlers = nil
            entry.position = nil
        else
            entry.holders[resource] = nil
        end
    end
end)

AddEventHandler('onClientResourceStart', function(resource)
    if resource ~= 'ox_lib' then return end
    lateTipLogged = false
    hookTipLogged = false
    for _, entry in pairs(entries) do
        entry.original = nil
    end
    OxBridge.probeAll(true)
end)
