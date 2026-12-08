local OxBridge = OxBridge or (lib and (rawget(lib, '_oxbridge') or rawget(lib, '_oxBridge')))
if type(OxBridge) ~= 'table' or type(OxBridge.define) ~= 'function' then return end

local CURRENT_RESOURCE = GetCurrentResourceName()
local BRIDGE_MENU_ID = '__ox_bridge_menu__'
local DEFAULT_MAX_OPTIONS = 128
local DEFAULT_MAX_VALUES = 256
local VALID_POSITIONS = {
    ['top-left'] = true,
    ['top-right'] = true,
    ['bottom-left'] = true,
    ['bottom-right'] = true,
}

local oxMenus = {}
local activeOxMenuId = nil
local activeSessionToken = 0
local suppressCloseForReplace = false

local function isBridgeReady()
    return type(OxBridge.ready) ~= 'function' or OxBridge.ready('menu') == true
end

local function fallback(exportName, ...)
    if type(OxBridge.fallback) == 'function' then
        return OxBridge.fallback(exportName, ...)
    end
    return nil
end

local function getMenuBridge()
    return lib and rawget(lib, '_menuBridge') or nil
end

local function getInvokingOwner()
    local owner = GetInvokingResource and GetInvokingResource() or nil
    return owner or CURRENT_RESOURCE
end

-- Check Cfx funcrefs via metatable only; never index table fields directly.
local function isCallable(value)
    if type(value) == 'function' then return true end
    if type(value) ~= 'table' then return false end
    local mt = getmetatable(value)
    return type(mt) == 'table' and type(rawget(mt, '__call')) == 'function'
end

local function isFiniteNumber(value)
    return type(value) == 'number' and value == value and value ~= math.huge and value ~= -math.huge
end

local function safeErrorText(value)
    local ok, text = pcall(tostring, value)
    return ok and type(text) == 'string' and text or '<unprintable error>'
end

local function protectedCall(label, callback, ...)
    if not isCallable(callback) then return true end
    local ok, err = pcall(callback, ...)
    if not ok then
        print(('^1[cortex-lib]^7 oxbridge menu %s callback failed: %s'):format(label, safeErrorText(err)))
    end
    return ok
end

local function sanitizeText(value, maxLength, fallbackText)
    if value == nil then return fallbackText end
    local valueType = type(value)
    local text
    if valueType == 'string' then
        text = value
    elseif valueType == 'number' then
        text = isFiniteNumber(value) and tostring(value) or ''
    elseif valueType == 'boolean' then
        text = tostring(value)
    else
        local ok, converted = pcall(tostring, value)
        text = ok and type(converted) == 'string' and converted or ''
    end

    text = text:gsub('\0', '')
    if #text > maxLength then text = text:sub(1, maxLength) end
    if text == '' and fallbackText ~= nil then return fallbackText end
    return text
end

local function isValidCortexColor(value)
    if type(value) ~= 'string' or value == '' or #value > 64 or value:find('\0', 1, true) then
        return false
    end
    local hex = value:match('^#([%x]+)$')
    if hex and (#hex == 3 or #hex == 4 or #hex == 6 or #hex == 8) then return true end
    return value:match('^var%(%-%-[%w%-]+%)$') ~= nil
end

local function normalizeColor(value)
    if value == nil then return nil end
    local color = type(OxBridge.safeColor) == 'function' and OxBridge.safeColor(value) or value
    if isValidCortexColor(color) then return color end
    return nil
end

local function normalizeIcon(icon)
    if icon == nil then return nil end
    local iconStr
    if type(OxBridge.normalizeIcon) == 'function' then
        iconStr = OxBridge.normalizeIcon(icon)
    elseif type(icon) == 'string' then
        iconStr = icon
    elseif type(icon) == 'table' then
        local first, second = rawget(icon, 1), rawget(icon, 2)
        if type(second) == 'string' and second ~= '' then
            iconStr = type(first) == 'string' and first ~= '' and (first .. ' fa-' .. second:gsub('^fa%-', '')) or second
        elseif type(first) == 'string' then
            iconStr = first
        end
    end

    if type(iconStr) ~= 'string' then return nil end
    iconStr = iconStr:gsub('\0', ''):match('^%s*(.-)%s*$')
    if iconStr == '' or iconStr:match('^[%a][%w%+%.%-]*:') then return nil end
    if #iconStr > 128 then iconStr = iconStr:sub(1, 128) end
    return iconStr
end

local function clampInt(value, minValue, maxValue, fallbackValue)
    if not isFiniteNumber(value) then return fallbackValue end
    local n = math.floor(value)
    if n < minValue then return minValue end
    if n > maxValue then return maxValue end
    return n
end

local function translateValue(value)
    local valueType = type(value)
    if valueType == 'table' then
        return {
            label = sanitizeText(value.label, 256, ''),
            description = value.description ~= nil and sanitizeText(value.description, 512, '') or nil,
        }
    end
    if valueType == 'boolean' then return value end
    if valueType == 'number' and isFiniteNumber(value) then return value end
    return sanitizeText(value, 256, '')
end

local function translateOption(rawOpt, index, maxValues, prevState)
    if type(rawOpt) ~= 'table' then
        return { label = ('Option %d'):format(index) }, {
            hasValues = false,
            valueCount = 0,
            scrollIndex = nil,
            hasCheck = false,
            checked = nil,
        }
    end

    local values = nil
    local valueCount = 0
    local rawValues = rawOpt.values
    if type(rawValues) == 'table' and #rawValues > 0 then
        valueCount = math.min(#rawValues, maxValues)
        values = {}
        for i = 1, valueCount do
            values[i] = translateValue(rawValues[i])
        end
    end

    local defaultIndex = nil
    if valueCount > 0 then
        local seed = (prevState and prevState.hasValues and prevState.scrollIndex) or rawOpt.defaultIndex
        defaultIndex = clampInt(seed, 1, valueCount, 1)
    end

    local rawChecked = rawOpt.checked
    local hasCheck = type(rawChecked) == 'boolean'
    local effectiveChecked = nil
    if hasCheck then
        if prevState and prevState.hasCheck and prevState.checked ~= nil then
            effectiveChecked = prevState.checked
        else
            effectiveChecked = rawChecked
        end
    end

    local rawProgress = rawOpt.progress
    local progress = nil
    if isFiniteNumber(rawProgress) then
        progress = math.max(0, math.min(100, rawProgress))
    end

    local closeValue = nil
    if type(rawOpt.close) == 'boolean' then
        closeValue = rawOpt.close
    end

    local disabledValue = nil
    if type(rawOpt.disabled) == 'boolean' then
        disabledValue = rawOpt.disabled
    end

    local translated = {
        label = sanitizeText(rawOpt.label, 128, ('Option %d'):format(index)),
        description = rawOpt.description ~= nil and sanitizeText(rawOpt.description, 512, '') or nil,
        icon = normalizeIcon(rawOpt.icon),
        iconColor = normalizeColor(rawOpt.iconColor),
        progress = progress,
        values = values,
        defaultIndex = defaultIndex,
        checked = effectiveChecked,
        close = closeValue,
        disabled = disabledValue,
    }

    local state = {
        hasValues = valueCount > 0,
        valueCount = valueCount,
        scrollIndex = defaultIndex,
        hasCheck = hasCheck,
        checked = effectiveChecked,
    }

    return translated, state
end

local function buildRenderedOptions(oxMenu, bridge, preserveState)
    local maxOptions = (bridge and bridge.maxOptions) or DEFAULT_MAX_OPTIONS
    local maxValues = (bridge and bridge.maxValues) or DEFAULT_MAX_VALUES
    local rawOptions = type(oxMenu.options) == 'table' and oxMenu.options or {}
    local count = math.min(#rawOptions, maxOptions)
    local rendered = {}
    local states = {}
    local oldStates = preserveState and oxMenu.state or nil

    for i = 1, count do
        rendered[i], states[i] = translateOption(rawOptions[i], i, maxValues, oldStates and oldStates[i] or nil)
    end

    oxMenu.state = states
    oxMenu.renderedCount = count
    return rendered
end

local function buildSelectedPayload(rawOpt, optState)
    local rawArgs = type(rawOpt) == 'table' and rawOpt.args or nil
    if rawArgs ~= nil and type(rawArgs) ~= 'table' then
        error('Menu args must be passed as a table')
    end

    local args = {}
    if type(rawArgs) == 'table' then
        for k, v in pairs(rawArgs) do
            args[k] = v
        end
    end

    local secondary = nil
    if optState and optState.hasValues then
        secondary = optState.scrollIndex or 1
        args.isScroll = true
    elseif optState and optState.hasCheck then
        secondary = optState.checked == true
        args.isCheck = true
    end

    return secondary, args
end

local function fireOxSelected(oxMenu, selected)
    if not oxMenu or not isCallable(oxMenu.onSelected) then return end
    local rawOpt = type(oxMenu.options) == 'table' and oxMenu.options[selected] or nil
    if not rawOpt then return end
    local optState = oxMenu.state and oxMenu.state[selected] or nil

    local okArgs, secondary, args = pcall(buildSelectedPayload, rawOpt, optState)
    if not okArgs then
        print(('^1[cortex-lib]^7 oxbridge menu onSelected failed: %s'):format(safeErrorText(secondary)))
        return
    end
    protectedCall('onSelected', oxMenu.onSelected, selected, secondary, args)
end

local function oxRegisterMenu(data, cb)
    if not isBridgeReady() then
        return fallback('registerMenu', data, cb)
    end
    if type(data) ~= 'table' then error('No menu data was provided.') end
    if not data.id then error('No menu id was provided.') end
    if not data.title then error('No menu title was provided.') end
    if not data.options then error('No menu options were provided.') end

    local owner = getInvokingOwner()
    oxMenus[data.id] = {
        id = data.id,
        owner = owner,
        title = data.title,
        subtitle = data.subtitle,
        position = data.position,
        disableInput = data.disableInput,
        canClose = data.canClose,
        options = data.options,
        onClose = data.onClose,
        onSelected = data.onSelected,
        onSideScroll = data.onSideScroll,
        onCheck = data.onCheck,
        cb = cb,
        state = {},
        renderedCount = 0,
    }
end

local function oxShowMenu(id, startIndex)
    if not isBridgeReady() then
        return fallback('showMenu', id, startIndex)
    end
    local bridge = getMenuBridge()
    if not bridge then
        return fallback('showMenu', id, startIndex)
    end

    local oxMenu = oxMenus[id]
    if not oxMenu then
        error(('No menu with id %s was found'):format(tostring(id)))
    end
    if type(oxMenu.options) ~= 'table' or next(oxMenu.options) == nil or #oxMenu.options == 0 then
        error(("Can't open empty menu with id %s"):format(tostring(id)))
    end

    local rendered = buildRenderedOptions(oxMenu, bridge)
    if #rendered == 0 then
        error(("Can't open empty menu with id %s"):format(tostring(id)))
    end

    local resolvedStart = clampInt(startIndex, 1, #rendered, 1)
    -- ox_lib disableInput defaults to true (locked game input, keyboard nav).
    -- In cortex-lib, gameControls=false & disableInput=false locks game input
    -- with NUI focus; gameControls=true keeps movement/look without NUI focus.
    local useGameControls = oxMenu.disableInput == false

    activeSessionToken = activeSessionToken + 1
    local myToken = activeSessionToken
    local myMenu = oxMenu

    local cortexMenu = {
        id = BRIDGE_MENU_ID,
        title = sanitizeText(oxMenu.title, 128, 'Menu'),
        subtitle = oxMenu.subtitle ~= nil and sanitizeText(oxMenu.subtitle, 256, '') or nil,
        position = VALID_POSITIONS[oxMenu.position] and oxMenu.position or 'top-left',
        disableInput = false,
        gameControls = useGameControls,
        canClose = oxMenu.canClose ~= false,
        startIndex = resolvedStart,
        options = rendered,
        onSelected = function(selected)
            if activeSessionToken ~= myToken then return end
            fireOxSelected(myMenu, selected)
        end,
        onSideScroll = function(selected, scrollIndex)
            if activeSessionToken ~= myToken then return end
            local rawOpt = myMenu.options[selected]
            if not rawOpt then return end
            local optState = myMenu.state[selected]
            local prev = optState and optState.scrollIndex
            if optState then optState.scrollIndex = scrollIndex end
            if isCallable(myMenu.onSideScroll) then
                local ok, err = pcall(myMenu.onSideScroll, selected, scrollIndex, rawOpt.args)
                if not ok then
                    if optState then optState.scrollIndex = prev end
                    error(err, 0)
                end
            end
        end,
        onCheck = function(selected, checked)
            if activeSessionToken ~= myToken then return end
            local rawOpt = myMenu.options[selected]
            if not rawOpt then return end
            local optState = myMenu.state[selected]
            local prev = optState and optState.checked
            if optState then optState.checked = checked end
            if isCallable(myMenu.onCheck) then
                local ok, err = pcall(myMenu.onCheck, selected, checked, rawOpt.args)
                if not ok then
                    if optState then optState.checked = prev end
                    error(err, 0)
                end
            end
        end,
        onClose = function(reason)
            if suppressCloseForReplace then return end
            if activeSessionToken ~= myToken then return end
            activeOxMenuId = nil
            activeSessionToken = activeSessionToken + 1
            if reason == 'Escape' or reason == 'Backspace' then
                if isCallable(myMenu.onClose) then
                    protectedCall('onClose', myMenu.onClose, reason)
                end
            end
        end,
    }

    local function onSubmit(selected, scrollIndex)
        if activeSessionToken ~= myToken then return end
        local rawOpt = myMenu.options[selected]
        if not rawOpt then return end
        local optState = myMenu.state[selected]
        local shouldClose = rawOpt.close ~= false
        if shouldClose then
            activeOxMenuId = nil
            activeSessionToken = activeSessionToken + 1
        end

        local oxScroll = (optState and optState.hasValues) and (scrollIndex or optState.scrollIndex or 1) or nil
        local oxChecked = nil
        if optState and optState.hasCheck then
            oxChecked = optState.checked == true
        end
        if isCallable(myMenu.cb) then
            protectedCall('cb', myMenu.cb, selected, oxScroll, rawOpt.args, oxChecked)
        end
    end

    suppressCloseForReplace = true
    local regOk, regErr = bridge.registerMenu(cortexMenu, onSubmit)
    suppressCloseForReplace = false
    if not regOk then
        activeOxMenuId = nil
        print(('^1[cortex-lib]^7 oxbridge showMenu register failed for %s: %s'):format(tostring(id), tostring(regErr)))
        return false
    end

    activeOxMenuId = id
    local shown = bridge.showMenu(BRIDGE_MENU_ID)
    if not shown then
        if activeSessionToken == myToken then
            activeOxMenuId = nil
        end
        return false
    end

    -- ox_lib fires onSelected for the initial row when a menu opens.
    if activeSessionToken == myToken then
        fireOxSelected(myMenu, resolvedStart)
    end
    return true
end

local function forceCloseOxMenu()
    if not activeOxMenuId then return nil end
    local closingMenu = oxMenus[activeOxMenuId]
    activeOxMenuId = nil
    activeSessionToken = activeSessionToken + 1

    local bridge = getMenuBridge()
    if bridge then
        bridge.hideMenu(false)
    end
    return closingMenu
end

local function oxHideMenu(onExit)
    if not isBridgeReady() then
        return fallback('hideMenu', onExit)
    end
    local closingMenu = forceCloseOxMenu()
    if not closingMenu then return end

    if onExit and isCallable(closingMenu.onClose) then
        protectedCall('onClose', closingMenu.onClose)
    end
end

local function oxSetMenuOptions(id, options, index)
    if not isBridgeReady() then
        return fallback('setMenuOptions', id, options, index)
    end

    local oxMenu = oxMenus[id]
    if not oxMenu then
        error(('No menu with id %s was found'):format(tostring(id)))
    end

    local bridge = getMenuBridge()
    local maxOptions = (bridge and bridge.maxOptions) or DEFAULT_MAX_OPTIONS
    local maxValues = (bridge and bridge.maxValues) or DEFAULT_MAX_VALUES

    if index ~= nil then
        local idx = type(index) == 'number' and math.tointeger(index) or nil
        if not idx or idx < 1 then return end
        if type(oxMenu.options) ~= 'table' then oxMenu.options = {} end
        oxMenu.options[idx] = options

        if activeOxMenuId == id and bridge and idx <= maxOptions then
            if idx <= (oxMenu.renderedCount or 0) then
                local translated, state = translateOption(options, idx, maxValues)
                oxMenu.state[idx] = state
                bridge.setMenuOptions(BRIDGE_MENU_ID, translated, idx)
            else
                if oxMenu.state then oxMenu.state[idx] = nil end
                local rendered = buildRenderedOptions(oxMenu, bridge, true)
                bridge.setMenuOptions(BRIDGE_MENU_ID, rendered)
            end
        end
        return
    end

    if type(options) ~= 'table' or not options[1] then
        error('Invalid override format used, expected table of options.')
    end

    oxMenu.options = options
    if activeOxMenuId == id and bridge then
        local rendered = buildRenderedOptions(oxMenu, bridge, false)
        bridge.setMenuOptions(BRIDGE_MENU_ID, rendered)
    end
end

local function oxGetOpenMenu()
    if not isBridgeReady() then
        return fallback('getOpenMenu')
    end
    if activeOxMenuId then
        local bridge = getMenuBridge()
        if bridge and bridge.getOpenMenu() ~= BRIDGE_MENU_ID then
            activeOxMenuId = nil
        end
    end
    return activeOxMenuId
end

AddEventHandler('onClientResourceStop', function(resourceName)
    if resourceName == CURRENT_RESOURCE then
        oxMenus = {}
        activeOxMenuId = nil
        activeSessionToken = activeSessionToken + 1
        return
    end

    if activeOxMenuId and oxMenus[activeOxMenuId] and oxMenus[activeOxMenuId].owner == resourceName then
        forceCloseOxMenu()
    end

    for id, menu in pairs(oxMenus) do
        if menu.owner == resourceName then
            oxMenus[id] = nil
        end
    end
end)

OxBridge.define('menu', 'registerMenu', oxRegisterMenu)
OxBridge.define('menu', 'showMenu', oxShowMenu)
OxBridge.define('menu', 'hideMenu', oxHideMenu)
OxBridge.define('menu', 'setMenuOptions', oxSetMenuOptions)
OxBridge.define('menu', 'getOpenMenu', oxGetOpenMenu)
