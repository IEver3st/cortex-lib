local CURRENT_RESOURCE = GetCurrentResourceName()
local MAX_CONTEXTS = 512
local MAX_OPTIONS = 128
local MAX_METADATA = 32
local MAX_URL_LENGTH = 512

local Contexts = {}
local ContextCount = 0
local OpenState = nil
local ContextRevision = 0
local fallbackGeneration = 0

local VALID_ICON_ANIMATIONS = {
    spin = 'spin',
    spinpulse = 'spinPulse',
    ['spin-pulse'] = 'spinPulse',
    spinreverse = 'spinReverse',
    ['spin-reverse'] = 'spinReverse',
    pulse = 'pulse',
    beat = 'beat',
    fade = 'fade',
    beatfade = 'beatFade',
    ['beat-fade'] = 'beatFade',
    bounce = 'bounce',
    shake = 'shake',
}

local COLOR_SCHEME_TONES = {
    accent = 'accent',
    mint = 'accent',
    primary = 'accent',
    violet = 'accent',
    lavender = 'accent',
    purple = 'accent',
    grape = 'accent',
    paper = 'paper',
    white = 'paper',
    gray = 'paper',
    grey = 'paper',
    slate = 'paper',
    neutral = 'paper',
    dark = 'accent',
    green = 'success',
    teal = 'success',
    lime = 'success',
    emerald = 'success',
    success = 'success',
    yellow = 'warning',
    orange = 'warning',
    amber = 'warning',
    sand = 'warning',
    warning = 'warning',
    red = 'error',
    pink = 'error',
    rose = 'error',
    crimson = 'error',
    error = 'error',
    danger = 'error',
    blue = 'info',
    cyan = 'info',
    sky = 'info',
    indigo = 'info',
    info = 'info',
}

local NAMED_ICON_COLORS = {
    accent = 'var(--accent)',
    mint = 'var(--accent)',
    primary = 'var(--accent)',
    paper = 'var(--paper)',
    white = 'var(--paper)',
    muted = 'var(--muted)',
    gray = 'var(--muted)',
    grey = 'var(--muted)',
    dim = 'var(--dim)',
    green = 'var(--success)',
    teal = 'var(--success)',
    lime = 'var(--success)',
    emerald = 'var(--success)',
    success = 'var(--success)',
    yellow = 'var(--warning)',
    orange = 'var(--warning)',
    amber = 'var(--warning)',
    sand = 'var(--warning)',
    warning = 'var(--warning)',
    red = 'var(--error)',
    rose = 'var(--error)',
    pink = 'var(--error)',
    crimson = 'var(--error)',
    error = 'var(--error)',
    danger = 'var(--error)',
    blue = 'var(--info)',
    cyan = 'var(--info)',
    sky = 'var(--info)',
    indigo = 'var(--info)',
    info = 'var(--info)',
    violet = '#bea9de',
    lavender = '#bea9de',
    purple = '#bea9de',
    grape = '#bea9de',
}

local function getInvokingOwner()
    local owner = GetInvokingResource and GetInvokingResource() or nil
    return owner or CURRENT_RESOURCE
end

local function isFiniteNumber(value)
    return type(value) == 'number' and value == value and value ~= math.huge and value ~= -math.huge
end

local function boundedString(value, maxLength, allowEmpty)
    return type(value) == 'string'
        and (allowEmpty or value ~= '')
        and #value <= maxLength
        and not value:find('\0', 1, true)
end

local function trimString(value)
    return (value:gsub('^%s+', ''):gsub('%s+$', ''))
end

local function normalizeScalarText(value, maxLength, allowEmpty)
    local valueType = type(value)
    if valueType == 'string' then
        if not boundedString(value, maxLength, allowEmpty) then
            if value:find('\0', 1, true) then return nil end
            local sliced = value:sub(1, maxLength)
            if not allowEmpty and sliced == '' then return nil end
            return sliced
        end
        return value
    end
    if valueType == 'number' then
        if not isFiniteNumber(value) then return nil end
        return tostring(value):sub(1, maxLength)
    end
    if valueType == 'boolean' then
        return tostring(value)
    end
    return nil
end

local function safeErrorText(value)
    local ok, text = pcall(tostring, value)
    return ok and type(text) == 'string' and text or '<unprintable error>'
end

-- Handlers from other resources arrive as Cfx funcrefs: callable tables whose
-- fields throw when indexed. Check the metatable, never the table itself.
local function isCallable(value)
    if type(value) == 'function' then return true end
    if type(value) ~= 'table' then return false end
    local mt = getmetatable(value)
    return type(mt) == 'table' and type(rawget(mt, '__call')) == 'function'
end

local function isOptionalCallable(value)
    return value == nil or isCallable(value)
end

local function sanitizeColor(value)
    if type(value) ~= 'string' then return nil end
    local trimmed = trimString(value)
    if trimmed == '' or #trimmed > 64 or trimmed:find('\0', 1, true) then return nil end

    local hex = trimmed:match('^#([%x]+)$')
    if hex and (#hex == 3 or #hex == 4 or #hex == 6 or #hex == 8) then
        return trimmed
    end
    if trimmed:match('^var%(%-%-[%w%-]+%)$') then
        return trimmed
    end

    local lower = trimmed:lower():gsub('%.%d+$', '')
    return NAMED_ICON_COLORS[lower]
end

local function normalizeColorScheme(value)
    if type(value) ~= 'string' then return nil end
    local trimmed = trimString(value)
    if trimmed == '' or #trimmed > 64 or trimmed:find('\0', 1, true) then return nil end

    local lower = trimmed:lower():gsub('%.%d+$', '')
    if COLOR_SCHEME_TONES[lower] then
        return COLOR_SCHEME_TONES[lower]
    end
    local color = sanitizeColor(trimmed)
    return color
end

local function sanitizeUrl(value)
    if type(value) ~= 'string' then return nil end
    local trimmed = trimString(value)
    if trimmed == '' or #trimmed > MAX_URL_LENGTH then return nil end
    if trimmed:find('[%c%s"\'<>\\]') then return nil end

    local lower = trimmed:lower()
    if lower:sub(1, 8) == 'https://' and #trimmed > 8 then
        return trimmed
    end
    if lower:sub(1, 7) == 'http://' and #trimmed > 7 then
        return trimmed
    end
    if lower:sub(1, 6) == 'nui://' then
        local resource, assetPath = trimmed:match('^[nN][uU][iI]://([%w_%-]+)/(.+)$')
        if not resource or not assetPath or assetPath:find('..', 1, true) then
            return nil
        end
        return ('nui://%s/%s'):format(resource, assetPath)
    end
    return nil
end

local function normalizeIconAnimation(value)
    if type(value) ~= 'string' then return nil end
    local trimmed = trimString(value):lower()
    return VALID_ICON_ANIMATIONS[trimmed]
end

local function normalizeIcon(icon, iconImage)
    local resolvedImage = sanitizeUrl(iconImage)

    if type(icon) == 'table' then
        local prefix = type(icon[1]) == 'string' and trimString(icon[1]) or nil
        local name = type(icon[2]) == 'string' and trimString(icon[2]) or nil
        if name and name ~= '' and not name:find('\0', 1, true) then
            if prefix and prefix ~= '' and not prefix:find('\0', 1, true) then
                local faName = name:sub(1, 3) == 'fa-' and name or ('fa-' .. name)
                return (prefix .. ' ' .. faName):sub(1, 128), resolvedImage
            end
            return name:sub(1, 128), resolvedImage
        end
        return nil, resolvedImage
    end

    if type(icon) == 'string' then
        local trimmed = trimString(icon)
        if trimmed == '' or trimmed:find('\0', 1, true) then
            return nil, resolvedImage
        end
        local lower = trimmed:lower()
        if lower:sub(1, 8) == 'https://' or lower:sub(1, 7) == 'http://' or lower:sub(1, 6) == 'nui://' then
            return nil, sanitizeUrl(trimmed) or resolvedImage
        end
        return trimmed:sub(1, 128), resolvedImage
    end

    return nil, resolvedImage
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

local function sortedTableKeys(tbl)
    local keys = {}
    for key in pairs(tbl) do
        keys[#keys + 1] = key
    end
    table.sort(keys, function(a, b)
        return tostring(a) < tostring(b)
    end)
    return keys
end

local function normalizeProgress(value)
    if not isFiniteNumber(value) then return nil end
    if value < 0 then return 0 end
    if value > 100 then return 100 end
    return value
end

local function normalizeMetadataEntry(entry, fallbackLabel)
    local entryType = type(entry)
    if entryType == 'string' or entryType == 'number' or entryType == 'boolean' then
        local text = normalizeScalarText(entry, 512, true)
        if text == nil then return nil end
        if fallbackLabel ~= nil then
            return { label = fallbackLabel, value = text }
        end
        return { text = text }
    end

    if entryType ~= 'table' then return nil end

    local label = entry.label ~= nil and normalizeScalarText(entry.label, 128, true) or fallbackLabel
    local value = entry.value ~= nil and normalizeScalarText(entry.value, 512, true) or nil
    local progress = normalizeProgress(entry.progress)
    local colorScheme = normalizeColorScheme(entry.colorScheme)

    if label == nil and value == nil and progress == nil then
        return nil
    end

    return {
        label = label,
        value = value,
        progress = progress,
        colorScheme = colorScheme,
    }
end

local function normalizeMetadata(meta)
    if meta == nil then return nil end

    local metaType = type(meta)
    if metaType == 'string' or metaType == 'number' or metaType == 'boolean' then
        local text = normalizeScalarText(meta, 512, false)
        if not text then return nil end
        return { { text = text } }
    end

    if metaType ~= 'table' then return nil end

    local entries = {}
    local dense, length = isDensePositiveArray(meta)
    if dense then
        local limit = math.min(length, MAX_METADATA)
        for index = 1, limit do
            local normalized = normalizeMetadataEntry(meta[index], nil)
            if normalized then
                entries[#entries + 1] = normalized
            end
        end
    else
        local keys = sortedTableKeys(meta)
        for index = 1, #keys do
            if #entries >= MAX_METADATA then break end
            local key = keys[index]
            local label = normalizeScalarText(key, 128, false)
            if label then
                local normalized = normalizeMetadataEntry(meta[key], label)
                if normalized then
                    entries[#entries + 1] = normalized
                end
            end
        end
    end

    if #entries == 0 then return nil end
    return entries
end

local function normalizeOption(rawOption, mapKey)
    if type(rawOption) ~= 'table' then return nil, 'invalid_option' end
    if not isOptionalCallable(rawOption.onSelect) then return nil, 'invalid_option_callback' end
    if rawOption.disabled ~= nil and type(rawOption.disabled) ~= 'boolean' then return nil, 'invalid_option_disabled' end
    if rawOption.readOnly ~= nil and type(rawOption.readOnly) ~= 'boolean' then return nil, 'invalid_option_readonly' end
    if rawOption.arrow ~= nil and type(rawOption.arrow) ~= 'boolean' then return nil, 'invalid_option_arrow' end
    if rawOption.menu ~= nil and not boundedString(rawOption.menu, 128, false) then return nil, 'invalid_option_menu' end
    if rawOption.event ~= nil and not boundedString(rawOption.event, 128, false) then return nil, 'invalid_option_event' end
    if rawOption.serverEvent ~= nil and not boundedString(rawOption.serverEvent, 128, false) then return nil, 'invalid_option_server_event' end

    local title = rawOption.title ~= nil and normalizeScalarText(rawOption.title, 256, true) or nil
    if title == nil and type(mapKey) == 'string' then
        title = normalizeScalarText(mapKey, 256, true)
    end

    local description = rawOption.description ~= nil and normalizeScalarText(rawOption.description, 2048, true) or nil
    local icon, iconImage = normalizeIcon(rawOption.icon, rawOption.iconImage)
    local iconColor = sanitizeColor(rawOption.iconColor)
    local iconAnimation = normalizeIconAnimation(rawOption.iconAnimation)
    local image = sanitizeUrl(rawOption.image)
    local progress = normalizeProgress(rawOption.progress)
    local colorScheme = normalizeColorScheme(rawOption.colorScheme)
    local metadata = normalizeMetadata(rawOption.metadata)

    local disabled = rawOption.disabled == true
    local readOnly = rawOption.readOnly == true
    local hasMenu = rawOption.menu ~= nil
    local showArrow = (hasMenu or rawOption.arrow == true) and rawOption.arrow ~= false

    return {
        title = title or '',
        description = description,
        icon = icon,
        iconImage = iconImage,
        iconColor = iconColor,
        iconAnimation = iconAnimation,
        image = image,
        progress = progress,
        colorScheme = colorScheme,
        arrow = showArrow,
        menu = rawOption.menu,
        disabled = disabled,
        readOnly = readOnly,
        metadata = metadata,
        onSelect = rawOption.onSelect,
        event = rawOption.event,
        serverEvent = rawOption.serverEvent,
        args = rawOption.args,
    }
end

local function normalizeOptions(options)
    if options == nil then return {} end
    if type(options) ~= 'table' then return nil, 'invalid_options' end

    local result = {}
    local dense, length = isDensePositiveArray(options)
    if dense then
        if length > MAX_OPTIONS then return nil, 'too_many_options' end
        for index = 1, length do
            local normalized, err = normalizeOption(options[index], nil)
            if not normalized then return nil, err end
            result[#result + 1] = normalized
        end
        return result
    end

    local keys = sortedTableKeys(options)
    for index = 1, #keys do
        local key = keys[index]
        local value = options[key]
        if type(value) == 'table' then
            if #result >= MAX_OPTIONS then return nil, 'too_many_options' end
            local normalized, err = normalizeOption(value, key)
            if not normalized then return nil, err end
            result[#result + 1] = normalized
        end
    end
    return result
end

local function normalizeContextDefinition(rawContext, owner)
    if type(rawContext) ~= 'table' then return nil, 'invalid_context' end
    if not boundedString(rawContext.id, 128, false) then return nil, 'invalid_id' end
    if rawContext.menu ~= nil and not boundedString(rawContext.menu, 128, false) then return nil, 'invalid_menu' end
    if rawContext.canClose ~= nil and type(rawContext.canClose) ~= 'boolean' then return nil, 'invalid_can_close' end
    if rawContext.unregisterOnClose ~= nil and type(rawContext.unregisterOnClose) ~= 'boolean' then
        return nil, 'invalid_unregister_on_close'
    end
    if not isOptionalCallable(rawContext.onExit) or not isOptionalCallable(rawContext.onBack) then
        return nil, 'invalid_callbacks'
    end

    local title = rawContext.title ~= nil and normalizeScalarText(rawContext.title, 256, true) or ''
    if title == nil then return nil, 'invalid_title' end

    local options, err = normalizeOptions(rawContext.options)
    if not options then return nil, err end

    return {
        id = rawContext.id,
        owner = owner,
        title = title,
        menu = rawContext.menu,
        canClose = rawContext.canClose ~= false,
        unregisterOnClose = rawContext.unregisterOnClose == true,
        onExit = rawContext.onExit,
        onBack = rawContext.onBack,
        options = options,
    }
end

local function optionIsActionable(opt)
    if not opt or opt.disabled or opt.readOnly then return false end
    return opt.menu ~= nil or opt.onSelect ~= nil or opt.event ~= nil or opt.serverEvent ~= nil
end

local function buildNuiOption(opt, index)
    return {
        index = index,
        title = opt.title,
        description = opt.description,
        icon = opt.icon,
        iconImage = opt.iconImage,
        iconColor = opt.iconColor,
        iconAnimation = opt.iconAnimation,
        image = opt.image,
        progress = opt.progress,
        colorScheme = opt.colorScheme,
        arrow = opt.arrow == true,
        hasMenu = opt.menu ~= nil,
        disabled = opt.disabled == true,
        readOnly = opt.readOnly == true,
        actionable = optionIsActionable(opt),
        metadata = opt.metadata,
    }
end

local function buildNuiPayload(state)
    local options = {}
    for index = 1, #state.options do
        options[index] = buildNuiOption(state.options[index], index)
    end
    return {
        id = state.id,
        session = state.session,
        revision = state.revision,
        title = state.title,
        menu = state.menu,
        canClose = state.canClose ~= false,
        options = options,
    }
end

local function acquireModal(owner)
    if type(lib._acquireModal) == 'function' then return lib._acquireModal('oxContext', owner, true) end
    fallbackGeneration = fallbackGeneration + 1
    return fallbackGeneration
end

local function focusModal(session, keepInput)
    if type(lib._focusModal) == 'function' then return lib._focusModal('oxContext', session, keepInput == true) end
    SetNuiFocus(true, true)
    if type(SetNuiFocusKeepInput) == 'function' then
        SetNuiFocusKeepInput(keepInput == true)
    end
    return true
end

local function matchesModal(session, suppliedSession)
    if type(lib._matchesModal) == 'function' then
        return lib._matchesModal('oxContext', session, suppliedSession)
    end
    return OpenState ~= nil and OpenState.session == session and (suppliedSession == nil or suppliedSession == session)
end

local function releaseModal(session)
    if type(lib._releaseModal) == 'function' then return lib._releaseModal('oxContext', session) end
    SetNuiFocus(false, false)
    if type(SetNuiFocusKeepInput) == 'function' then
        SetNuiFocusKeepInput(false)
    end
    return true
end

local function protectedCall(label, callback, ...)
    if callback == nil then return true end
    if not isCallable(callback) then return false end

    local ok, err = pcall(callback, ...)
    if not ok then
        print(('^1[cortex-lib]^7 action context %s callback failed: %s'):format(label, safeErrorText(err)))
    end
    return ok
end

local function nextRevision()
    ContextRevision = ContextRevision + 1
    return ContextRevision
end

local function clearOpenContext(sendMessage, runOnExit, skipAutoUnregister)
    local state = OpenState
    if not state then return nil, nil end

    OpenState = nil
    if not skipAutoUnregister and type(state.visited) == 'table' then
        for id, ref in pairs(state.visited) do
            if ref.unregisterOnClose and Contexts[id] == ref then
                Contexts[id] = nil
                ContextCount = math.max(0, ContextCount - 1)
            end
        end
    end

    if sendMessage then
        SendNUIMessage({
            action = 'oxContextClose',
            data = { id = state.id, session = state.session },
        })
    end

    return state.id, state.session, (runOnExit and state.onExit or nil)
end

local function registerContextForOwner(context, owner)
    if type(context) ~= 'table' then return false, 'invalid_context' end

    local definitions = {}
    if type(context.id) == 'string' then
        local normalized, err = normalizeContextDefinition(context, owner)
        if not normalized then return false, err end
        definitions[1] = normalized
    else
        local dense, length = isDensePositiveArray(context)
        if not dense or length == 0 then
            return false, 'invalid_context'
        end
        for index = 1, length do
            local normalized, err = normalizeContextDefinition(context[index], owner)
            if not normalized then return false, err end
            definitions[index] = normalized
        end
    end

    local added = 0
    local seenNew = {}
    for index = 1, #definitions do
        local id = definitions[index].id
        if not Contexts[id] and not seenNew[id] then
            seenNew[id] = true
            added = added + 1
        end
    end
    if ContextCount + added > MAX_CONTEXTS then
        return false, 'capacity_exceeded'
    end

    for index = 1, #definitions do
        local def = definitions[index]
        if not Contexts[def.id] then
            ContextCount = ContextCount + 1
        end
        Contexts[def.id] = def
    end

    return true
end

local function registerActionContext(context)
    return registerContextForOwner(context, getInvokingOwner())
end

local function showActionContext(id)
    if not boundedString(id, 128, false) then return false, 'invalid_id' end

    local ctx = Contexts[id]
    if not ctx then return false, 'not_found' end

    local opener = getInvokingOwner()
    local reuseSession = OpenState ~= nil and matchesModal(OpenState.session, OpenState.session)
    local effectiveOpener = (reuseSession and opener == CURRENT_RESOURCE and OpenState.opener) or opener
    local session = reuseSession and OpenState.session or acquireModal(effectiveOpener)
    if not session then return false, 'busy' end

    local optionsCopy = {}
    for index = 1, #ctx.options do
        optionsCopy[index] = ctx.options[index]
    end

    local visited = (reuseSession and OpenState and OpenState.visited) or {}
    visited[ctx.id] = ctx

    local revision = nextRevision()
    OpenState = {
        id = ctx.id,
        owner = ctx.owner,
        opener = effectiveOpener,
        session = session,
        revision = revision,
        title = ctx.title,
        menu = ctx.menu,
        canClose = ctx.canClose,
        onExit = ctx.onExit,
        onBack = ctx.onBack,
        options = optionsCopy,
        visited = visited,
    }

    SendNUIMessage({
        action = 'oxContextOpen',
        data = buildNuiPayload(OpenState),
    })

    if not focusModal(session, false) then
        clearOpenContext(true, false, true)
        releaseModal(session)
        return false, 'focus_failed'
    end

    return true
end

local function hideActionContext(onExit)
    if not OpenState then return false end

    local id, session, exitCallback = clearOpenContext(true, onExit == true)
    if session then releaseModal(session) end
    if exitCallback then
        protectedCall('exit', exitCallback)
    end
    return id
end

local function getOpenActionContext()
    return OpenState and OpenState.id or nil
end

local function hasActionContext(id)
    return type(id) == 'string' and Contexts[id] ~= nil
end

local function unregisterActionContext(id)
    if not boundedString(id, 128, false) then return false end
    local owner = getInvokingOwner()
    local ctx = Contexts[id]
    if not ctx or (ctx.owner ~= owner and owner ~= CURRENT_RESOURCE) then return false end

    local wasOpen = OpenState ~= nil and OpenState.id == id
    local session, exitCallback
    if wasOpen then
        local _
        _, session, exitCallback = clearOpenContext(true, true, true)
    end

    Contexts[id] = nil
    ContextCount = math.max(0, ContextCount - 1)

    if wasOpen then
        if session then releaseModal(session) end
        if exitCallback then protectedCall('exit', exitCallback) end
    end
    return true
end

local function clearActionContexts()
    local owner = getInvokingOwner()
    local wasOpen = OpenState ~= nil and (OpenState.owner == owner or owner == CURRENT_RESOURCE)
    local session, exitCallback
    if wasOpen then
        local _
        _, session, exitCallback = clearOpenContext(true, true, true)
    end

    local removed = 0
    for id, ctx in pairs(Contexts) do
        if ctx.owner == owner or owner == CURRENT_RESOURCE then
            Contexts[id] = nil
            removed = removed + 1
        end
    end
    ContextCount = math.max(0, ContextCount - removed)

    if wasOpen then
        if session then releaseModal(session) end
        if exitCallback then protectedCall('exit', exitCallback) end
    end
    return removed
end

local function validCallback(data)
    return type(data) == 'table'
        and OpenState ~= nil
        and data.id == OpenState.id
        and type(data.revision) == 'number'
        and math.tointeger(data.revision) == OpenState.revision
        and matchesModal(OpenState.session, data.session)
end

RegisterNUICallback('cortex_ox_context_select', function(data, cb)
    if not validCallback(data) then
        cb({ ok = false, error = 'stale_session' })
        return
    end

    local index = type(data.index) == 'number' and math.tointeger(data.index) or nil
    local opt = index and OpenState.options[index] or nil
    if not opt then
        cb({ ok = false, error = 'invalid_option' })
        return
    end
    if opt.disabled then
        cb({ ok = false, error = 'option_disabled' })
        return
    end
    if opt.readOnly then
        cb({ ok = false, error = 'option_readonly' })
        return
    end

    if opt.menu then
        if not Contexts[opt.menu] then
            cb({ ok = false, error = 'menu_not_found' })
            return
        end
        local targetMenu = opt.menu
        cb({ ok = true, navigate = targetMenu })
        showActionContext(targetMenu)
        return
    end

    if not opt.onSelect and not opt.event and not opt.serverEvent then
        cb({ ok = false, error = 'no_action' })
        return
    end

    local onSelect = opt.onSelect
    local eventName = opt.event
    local serverEventName = opt.serverEvent
    local args = opt.args

    local _, session = clearOpenContext(true, false)
    if session then releaseModal(session) end
    cb({ ok = true, close = true })

    if onSelect then
        protectedCall('select', onSelect, args)
    end
    if eventName then
        local ok, err = pcall(TriggerEvent, eventName, args)
        if not ok then
            print(('^1[cortex-lib]^7 action context event "%s" failed: %s'):format(eventName, safeErrorText(err)))
        end
    end
    if serverEventName then
        local ok, err = pcall(TriggerServerEvent, serverEventName, args)
        if not ok then
            print(('^1[cortex-lib]^7 action context serverEvent "%s" failed: %s'):format(serverEventName, safeErrorText(err)))
        end
    end
end)

RegisterNUICallback('cortex_ox_context_back', function(data, cb)
    if not validCallback(data) then
        cb({ ok = false, error = 'stale_session' })
        return
    end

    local parentId = OpenState.menu
    if not parentId then
        cb({ ok = false, error = 'no_parent_menu' })
        return
    end

    local onBack = OpenState.onBack
    if not onBack and not Contexts[parentId] then
        cb({ ok = false, error = 'menu_not_found' })
        return
    end

    local capturedSession = OpenState.session
    local capturedRevision = OpenState.revision

    cb({ ok = true, back = parentId })

    if onBack then
        protectedCall('back', onBack)
    end

    if OpenState and OpenState.session == capturedSession and OpenState.revision == capturedRevision then
        if Contexts[parentId] then
            showActionContext(parentId)
        else
            print(('^3[cortex-lib]^7 action context parent menu "%s" not found'):format(parentId))
        end
    end
end)

RegisterNUICallback('cortex_ox_context_close', function(data, cb)
    if not validCallback(data) then
        cb({ ok = false, error = 'stale_session' })
        return
    end

    if OpenState.canClose == false then
        cb({ ok = false, error = 'close_not_allowed' })
        return
    end

    local _, session, exitCallback = clearOpenContext(false, true)
    if session then releaseModal(session) end
    cb({ ok = true })

    if exitCallback then
        protectedCall('exit', exitCallback)
    end
end)

local function closeActionContextForModal(generation, reason)
    if OpenState and OpenState.session == generation then
        local _, _, exitCallback = clearOpenContext(true, reason == 'replaced')
        if exitCallback then
            protectedCall('exit', exitCallback)
        end
    end
end

local pendingModalSurfaces = rawget(lib, '_pendingModalSurfaces') or {}
pendingModalSurfaces.oxContext = closeActionContextForModal
rawset(lib, '_pendingModalSurfaces', pendingModalSurfaces)
if type(lib._registerModalSurface) == 'function' then
    lib._registerModalSurface('oxContext', closeActionContextForModal)
end

local function cleanupResource(resourceName)
    if type(resourceName) ~= 'string' or resourceName == '' then return end

    if OpenState and (OpenState.owner == resourceName or OpenState.opener == resourceName or resourceName == CURRENT_RESOURCE) then
        local _, session = clearOpenContext(true, false)
        if session then releaseModal(session) end
    end

    local removed = 0
    for id, ctx in pairs(Contexts) do
        if ctx.owner == resourceName or resourceName == CURRENT_RESOURCE then
            Contexts[id] = nil
            removed = removed + 1
        end
    end
    ContextCount = math.max(0, ContextCount - removed)
end

AddEventHandler('onResourceStop', cleanupResource)
AddEventHandler('onClientResourceStop', cleanupResource)

exports('registerActionContext', registerActionContext)
exports('unregisterActionContext', unregisterActionContext)
exports('clearActionContexts', clearActionContexts)
exports('showActionContext', showActionContext)
exports('hideActionContext', hideActionContext)
exports('getOpenActionContext', getOpenActionContext)

lib.registerActionContext = registerActionContext
lib.unregisterActionContext = unregisterActionContext
lib.clearActionContexts = clearActionContexts
lib.showActionContext = showActionContext
lib.hideActionContext = hideActionContext
lib.getOpenActionContext = getOpenActionContext
lib._registerActionContextForOwner = registerContextForOwner
lib._hasActionContext = hasActionContext

return {
    registerActionContext = registerActionContext,
    unregisterActionContext = unregisterActionContext,
    clearActionContexts = clearActionContexts,
    showActionContext = showActionContext,
    hideActionContext = hideActionContext,
    getOpenActionContext = getOpenActionContext,
}
