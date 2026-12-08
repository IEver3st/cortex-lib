local OxBridge = rawget(_G, 'OxBridge')
if type(OxBridge) ~= 'table' or type(OxBridge.define) ~= 'function' then return end

local CURRENT_RESOURCE = GetCurrentResourceName()
local registeredByBridge = {}
local fallbackOpen = false

local function getInvokingOwner()
    local owner = GetInvokingResource and GetInvokingResource() or nil
    return owner or CURRENT_RESOURCE
end

local function nonEmptyString(value)
    return type(value) == 'string' and value ~= '' and value or nil
end

local function adaptColor(value)
    if type(value) ~= 'string' or value == '' then return nil end
    if type(OxBridge.safeColor) == 'function' then
        local ok, mapped = pcall(OxBridge.safeColor, value)
        if ok and type(mapped) == 'string' and mapped ~= '' then
            return mapped
        end
    end
    return value
end

local function adaptIcon(icon)
    if icon == nil then return nil, nil end
    if type(OxBridge.normalizeIcon) == 'function' then
        local ok, iconString, imageUrl = pcall(OxBridge.normalizeIcon, icon)
        if ok then
            return iconString, imageUrl
        end
    end
    return icon, nil
end

local function adaptMetadataEntry(entry)
    if type(entry) ~= 'table' then return entry end
    local adapted = {}
    for key, value in pairs(entry) do
        adapted[key] = value
    end
    if type(entry.colorScheme) == 'string' then
        local stripped = entry.colorScheme:lower():gsub('%.%d+$', '')
        local isSemantic = stripped == 'accent' or stripped == 'mint' or stripped == 'primary'
            or stripped == 'paper' or stripped == 'white' or stripped == 'gray' or stripped == 'grey'
            or stripped == 'dark' or stripped == 'green' or stripped == 'teal' or stripped == 'lime'
            or stripped == 'success' or stripped == 'yellow' or stripped == 'orange' or stripped == 'amber'
            or stripped == 'warning' or stripped == 'red' or stripped == 'pink' or stripped == 'rose'
            or stripped == 'error' or stripped == 'danger' or stripped == 'blue' or stripped == 'cyan'
            or stripped == 'indigo' or stripped == 'info' or stripped == 'violet' or stripped == 'purple'
            or stripped == 'grape'
        adapted.colorScheme = isSemantic and entry.colorScheme or adaptColor(entry.colorScheme)
    end
    return adapted
end

local function adaptMetadata(meta)
    if type(meta) ~= 'table' then return meta end
    local adapted = {}
    for key, value in pairs(meta) do
        adapted[key] = type(value) == 'table' and adaptMetadataEntry(value) or value
    end
    return adapted
end

local function adaptOption(rawOption)
    if type(rawOption) ~= 'table' then return nil end

    local iconString, imageUrl = adaptIcon(rawOption.icon)
    local iconColor = adaptColor(rawOption.iconColor)

    local colorScheme = rawOption.colorScheme
    if type(colorScheme) == 'string' then
        local stripped = colorScheme:lower():gsub('%.%d+$', '')
        local isSemantic = stripped == 'accent' or stripped == 'mint' or stripped == 'primary'
            or stripped == 'paper' or stripped == 'white' or stripped == 'gray' or stripped == 'grey'
            or stripped == 'dark' or stripped == 'green' or stripped == 'teal' or stripped == 'lime'
            or stripped == 'success' or stripped == 'yellow' or stripped == 'orange' or stripped == 'amber'
            or stripped == 'warning' or stripped == 'red' or stripped == 'pink' or stripped == 'rose'
            or stripped == 'error' or stripped == 'danger' or stripped == 'blue' or stripped == 'cyan'
            or stripped == 'indigo' or stripped == 'info' or stripped == 'violet' or stripped == 'purple'
            or stripped == 'grape'
        if not isSemantic then
            colorScheme = adaptColor(colorScheme)
        end
    else
        colorScheme = nil
    end

    local arrow = nil
    if rawOption.arrow ~= nil then
        arrow = rawOption.arrow == true
    end

    return {
        title = rawOption.title,
        description = rawOption.description,
        icon = iconString,
        iconImage = imageUrl,
        iconColor = iconColor,
        iconAnimation = nonEmptyString(rawOption.iconAnimation),
        image = nonEmptyString(rawOption.image),
        progress = rawOption.progress,
        colorScheme = colorScheme,
        arrow = arrow,
        menu = nonEmptyString(rawOption.menu),
        disabled = rawOption.disabled == true,
        readOnly = rawOption.readOnly == true,
        metadata = adaptMetadata(rawOption.metadata),
        onSelect = rawOption.onSelect,
        event = nonEmptyString(rawOption.event),
        serverEvent = nonEmptyString(rawOption.serverEvent),
        args = rawOption.args,
    }
end

local function isDensePositiveArray(value)
    if type(value) ~= 'table' then return false, 0 end
    local length = #value
    local count = 0
    for key in pairs(value) do
        if type(key) ~= 'number' or math.tointeger(key) ~= key or key < 1 or key > length then
            return false, 0
        end
        count = count + 1
    end
    return count == length, length
end

local function adaptOptions(options)
    if options == nil then return {} end
    if type(options) ~= 'table' then return nil end

    local dense, length = isDensePositiveArray(options)
    local adapted = {}
    if dense then
        for index = 1, length do
            local opt = adaptOption(options[index])
            if not opt then return nil end
            adapted[index] = opt
        end
        return adapted
    end

    for key, value in pairs(options) do
        if type(value) == 'table' then
            local opt = adaptOption(value)
            if not opt then return nil end
            adapted[key] = opt
        end
    end
    return adapted
end

local function adaptContext(rawContext)
    if type(rawContext) ~= 'table' or type(rawContext.id) ~= 'string' or rawContext.id == '' then
        return nil
    end

    local options = adaptOptions(rawContext.options)
    if not options then return nil end

    return {
        id = rawContext.id,
        title = rawContext.title ~= nil and rawContext.title or '',
        menu = nonEmptyString(rawContext.menu),
        canClose = rawContext.canClose ~= false,
        onExit = rawContext.onExit,
        onBack = rawContext.onBack,
        options = options,
    }
end

local function collectRawContexts(context)
    if type(context) ~= 'table' then return nil end
    if type(context.id) == 'string' then
        return { context }
    end

    local numericKeys = {}
    for key, value in pairs(context) do
        if type(key) == 'number' and type(value) == 'table' then
            numericKeys[#numericKeys + 1] = key
        end
    end
    if #numericKeys == 0 then return nil end

    table.sort(numericKeys)
    local list = {}
    for index = 1, #numericKeys do
        list[index] = context[numericKeys[index]]
    end
    return list
end

local function registerContextBridge(context)
    if not OxBridge.ready('context') then
        return OxBridge.fallback('registerContext', context)
    end

    local rawList = collectRawContexts(context)
    if not rawList then
        return OxBridge.fallback('registerContext', context)
    end

    local adaptedList = {}
    for index = 1, #rawList do
        local adapted = adaptContext(rawList[index])
        if not adapted then
            return OxBridge.fallback('registerContext', context)
        end
        adaptedList[index] = adapted
    end

    local owner = getInvokingOwner()
    local registerFn = lib and rawget(lib, '_registerActionContextForOwner')
    local ok
    if type(registerFn) == 'function' then
        ok = registerFn(adaptedList, owner)
    elseif lib and type(lib.registerActionContext) == 'function' then
        ok = lib.registerActionContext(adaptedList)
    else
        return OxBridge.fallback('registerContext', context)
    end

    if not ok then
        return OxBridge.fallback('registerContext', context)
    end

    for index = 1, #adaptedList do
        registeredByBridge[adaptedList[index].id] = owner
    end
    return true
end

local function showContextBridge(id)
    if not OxBridge.ready('context') then
        fallbackOpen = true
        return OxBridge.fallback('showContext', id)
    end

    if type(id) ~= 'string' or id == '' then
        return OxBridge.fallback('showContext', id)
    end

    local knownInCortex = registeredByBridge[id] ~= nil
        or (lib and type(lib._hasActionContext) == 'function' and lib._hasActionContext(id))
    if not knownInCortex then
        fallbackOpen = true
        return OxBridge.fallback('showContext', id)
    end

    if not lib or type(lib.showActionContext) ~= 'function' then
        fallbackOpen = true
        return OxBridge.fallback('showContext', id)
    end

    local ok, err = lib.showActionContext(id)
    if not ok and err == 'not_found' then
        registeredByBridge[id] = nil
        fallbackOpen = true
        return OxBridge.fallback('showContext', id)
    end

    if ok then
        fallbackOpen = false
    end
    return ok
end

local function hideContextBridge(onExit)
    local hasOpenCortex = lib and type(lib.getOpenActionContext) == 'function' and lib.getOpenActionContext() ~= nil

    if not OxBridge.ready('context') then
        if hasOpenCortex and type(lib.hideActionContext) == 'function' then
            lib.hideActionContext(onExit)
        end
        fallbackOpen = false
        return OxBridge.fallback('hideContext', onExit)
    end

    if hasOpenCortex and type(lib.hideActionContext) == 'function' then
        fallbackOpen = false
        return lib.hideActionContext(onExit)
    end

    if fallbackOpen then
        fallbackOpen = false
        return OxBridge.fallback('hideContext', onExit)
    end

    return false
end

local function getOpenContextMenuBridge()
    if not OxBridge.ready('context') then
        return OxBridge.fallback('getOpenContextMenu')
    end

    local openId = lib and type(lib.getOpenActionContext) == 'function' and lib.getOpenActionContext() or nil
    if openId ~= nil then
        return openId
    end

    if fallbackOpen then
        local fallbackId = OxBridge.fallback('getOpenContextMenu')
        if fallbackId == nil then fallbackOpen = false end
        return fallbackId
    end

    return nil
end

local function cleanupBridgeResource(resourceName)
    if type(resourceName) ~= 'string' or resourceName == '' then return end
    for id, owner in pairs(registeredByBridge) do
        if owner == resourceName or resourceName == CURRENT_RESOURCE then
            registeredByBridge[id] = nil
        end
    end
    if resourceName == CURRENT_RESOURCE then
        fallbackOpen = false
    end
end

AddEventHandler('onResourceStop', cleanupBridgeResource)
AddEventHandler('onClientResourceStop', cleanupBridgeResource)

OxBridge.define('context', 'registerContext', registerContextBridge)
OxBridge.define('context', 'showContext', showContextBridge)
OxBridge.define('context', 'hideContext', hideContextBridge)
OxBridge.define('context', 'getOpenContextMenu', getOpenContextMenuBridge)
