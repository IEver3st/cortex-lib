OxBridge = {}

OxBridge.SURFACES = {
    'notify',
    'progress',
    'textui',
    'alert',
    'input',
    'context',
    'menu',
    'radial',
    'skillcheck',
    'inventory',
    'target',
}

local VALID_SURFACES = {}
for _, name in ipairs(OxBridge.SURFACES) do
    VALID_SURFACES[name] = true
end

local OFF = { off = true, ['0'] = true, ['false'] = true, none = true }
local ALL = { on = true, ['1'] = true, ['true'] = true, all = true }

local conflictNoticed = false

local function trim(value)
    if type(value) ~= 'string' then return '' end
    return value:match('^%s*(.-)%s*$') or ''
end

local function readConvar()
    local value = trim(GetConvar('cortex_ox_replace', ''))
    if value == '' then
        value = trim(GetConvar('cortex_oxbridge', ''))
    end
    if value == '' then return 'all' end
    return value:lower()
end

local function noticeExternalBridge()
    if conflictNoticed then return end
    conflictNoticed = true
    print('^3[cortex-lib]^7 Standalone cortex-oxbridge is active and taking precedence over the built-in ox_lib bridge. You can remove cortex-oxbridge from server.cfg.^7')
end

function OxBridge.externalBridgeActive()
    local state = GetResourceState('cortex-oxbridge')
    local active = state == 'started' or state == 'starting'
    if active then noticeExternalBridge() end
    return active
end

function OxBridge.oxPresent()
    local state = GetResourceState('ox_lib')
    return state == 'started' or state == 'starting'
end

function OxBridge.enabled(surface)
    if type(surface) ~= 'string' or not VALID_SURFACES[surface] then return false end
    if OxBridge.externalBridgeActive() then return false end
    local value = readConvar()
    if OFF[value] then return false end
    if ALL[value] then return true end
    for part in value:gmatch('[^,%s]+') do
        if part == surface then return true end
    end
    return false
end

function OxBridge.ready(surface)
    return OxBridge.enabled(surface) and OxBridge.oxPresent()
end

OxBridge.externalBridgeActive()

if type(AddEventHandler) == 'function' then
    AddEventHandler('onResourceStart', function(resource)
        if resource == 'cortex-oxbridge' then noticeExternalBridge() end
    end)
end
