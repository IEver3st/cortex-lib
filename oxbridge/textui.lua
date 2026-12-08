local RESOURCE = GetCurrentResourceName()
local MAX_TEXT_LENGTH = 512
local MAX_ICON_LENGTH = 128

local POSITION_MAP = {
    ['top-center'] = 'top-center',
    ['top-left'] = 'top-left',
    ['top-right'] = 'top-right',
    ['left-center'] = 'bottom-left',
    ['right-center'] = 'bottom-right',
    ['bottom-center'] = 'bottom-center',
    ['bottom-left'] = 'bottom-left',
    ['bottom-right'] = 'bottom-right',
}

local open, current, drawnIn, shownBy = false, nil, nil, nil
local textSeq = 0

local function mapPosition(options)
    if type(options) == 'table' and type(options.position) == 'string' then
        return POSITION_MAP[options.position] or 'bottom-center'
    end
    return 'bottom-center'
end

local function resolveIcon(options)
    if type(options) ~= 'table' or options.icon == nil then return nil end
    local iconStr = OxBridge.normalizeIcon(options.icon)
    if type(iconStr) ~= 'string' or iconStr == '' or iconStr:find('\0', 1, true) then return nil end
    if #iconStr <= MAX_ICON_LENGTH then return iconStr end

    local compact = iconStr:gsub('^fa%-[%a]+%s+', '')
    if #compact <= MAX_ICON_LENGTH and compact ~= '' then return compact end

    compact = compact:gsub('^fa%-', '')
    if #compact <= MAX_ICON_LENGTH and compact ~= '' then return compact end

    return nil
end

local function hideCortex()
    local hideFn = lib and rawget(lib, 'hideTextUI')
    if type(hideFn) ~= 'function' then return end
    local ok, hidden = pcall(hideFn)
    if ok and hidden == true then return end
    local seq = textSeq
    CreateThread(function()
        if seq ~= textSeq then return end
        pcall(hideFn)
    end)
end

local function hideIn(target)
    if target == 'cortex' then
        hideCortex()
    elseif target == 'ox' then
        OxBridge.fallback('hideTextUI')
    end
end

local function drawCortex(text, options)
    if not OxBridge.ready('textui') then return false end
    local showFn = lib and rawget(lib, 'showTextUI')
    if type(showFn) ~= 'function' then return false end
    if type(text) ~= 'string' or text == '' or #text > MAX_TEXT_LENGTH or text:find('\0', 1, true) then
        return false
    end

    local opts = {
        position = mapPosition(options),
        icon = resolveIcon(options),
    }

    textSeq = textSeq + 1
    local seq = textSeq
    local ok, shown, reason = pcall(showFn, text, opts)
    if ok and shown == true then return true end

    if ok and shown == false and reason == 'not_owner' and drawnIn == 'cortex' then
        CreateThread(function()
            if seq ~= textSeq then return end
            pcall(showFn, text, opts)
        end)
        return true
    end

    return false
end

local function showTextUI(text, options)
    if current == text then
        shownBy = GetInvokingResource()
        return
    end

    local target = 'ox'
    if drawCortex(text, options) then
        target = 'cortex'
    else
        OxBridge.fallback('showTextUI', text, options)
    end

    if drawnIn and drawnIn ~= target then hideIn(drawnIn) end
    drawnIn, open, current = target, true, text
    shownBy = GetInvokingResource()
end

local function hideTextUI()
    textSeq = textSeq + 1
    hideIn(drawnIn)
    drawnIn, open, current, shownBy = nil, false, nil, nil
end

local function isTextUIOpen()
    return open, current
end

OxBridge.define('textui', 'showTextUI', showTextUI)
OxBridge.define('textui', 'hideTextUI', hideTextUI)
OxBridge.define('textui', 'isTextUIOpen', isTextUIOpen)

AddEventHandler('onClientResourceStop', function(resource)
    if resource == RESOURCE then return end
    if resource == 'ox_lib' and drawnIn == 'ox' then
        drawnIn, open, current, shownBy = nil, false, nil, nil
    elseif shownBy and resource == shownBy and open then
        hideTextUI()
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= RESOURCE then return end
    if drawnIn == 'ox' then
        hideIn('ox')
    end
    drawnIn, open, current, shownBy = nil, false, nil, nil
end)
