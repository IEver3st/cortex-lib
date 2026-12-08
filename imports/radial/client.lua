local CURRENT_RESOURCE = GetCurrentResourceName()
local MAX_ROOT_ITEMS = 64
local MAX_MENUS = 256
local MAX_MENU_ITEMS = 32
local MAX_TRAIL_LABEL = 64
local ROOT_SENTINEL = {}

local isOpen = false
local disabledOwners = {}
local menus = {}
local menuCount = 0
local menuItems = {}
local menuHistory = {}
local historyMeta = {}
local currentRadial = nil
local currentOwner = nil
local currentSession = nil
local sessionMenus = {}
local transitionRevision = 0
local fallbackGeneration = 0
local controlThreadActive = false
local bridgeHandlers = nil
local clearOpenRadial

local function setRadialPeek(active)
    local setPeekHold = rawget(lib, '_setPeekHold')
    if type(setPeekHold) == 'function' then setPeekHold('radial', active) end
end

local function getInvokingOwner()
    local owner = GetInvokingResource and GetInvokingResource() or nil
    return owner or CURRENT_RESOURCE
end

local function boundedString(value, maxLength, allowEmpty)
    return type(value) == 'string'
        and (allowEmpty or value ~= '')
        and #value <= maxLength
        and not value:find('\0', 1, true)
end

local function safeColor(value)
    if not boundedString(value, 64, false) then return false end
    local hex = value:match('^#([%x]+)$')
    if hex and (#hex == 3 or #hex == 4 or #hex == 6 or #hex == 8) then return true end
    return value:match('^var%(%-%-[%w%-]+%)$') ~= nil
end

-- Handlers from other resources arrive as Cfx funcrefs: callable tables whose
-- fields throw when indexed. Check the metatable, never the table itself.
local function isCallable(value)
    if type(value) == 'function' then return true end
    if type(value) ~= 'table' then return false end
    local mt = getmetatable(value)
    return type(mt) == 'table' and type(rawget(mt, '__call')) == 'function'
end

local function isDenseArray(value, maxItems)
    if type(value) ~= 'table' then return false end
    local length = #value
    if length > maxItems then return false end

    local count = 0
    for key in pairs(value) do
        if type(key) ~= 'number' or math.tointeger(key) ~= key or key < 1 or key > length then return false end
        count = count + 1
    end
    return count == length
end

local function validBadge(value)
    if value == nil then return true end
    if type(value) == 'number' then return math.tointeger(value) ~= nil and value >= 0 end
    return boundedString(value, 8, true)
end

local function validConfirm(value)
    return value == nil or type(value) == 'boolean' or boundedString(value, 128, true)
end

local function safeIconImage(value)
    if not boundedString(value, 512, false) then return false end
    if value:find('[%s"\'<>\\]') or value:find('%c') then return false end
    local resource, path = value:match('^nui://([%w_%-]+)/([^%?&#]+)$')
    if resource then
        return path ~= '' and not path:find('..', 1, true) and path:sub(1, 1) ~= '/'
    end
    return value:match('^https://[%w%.%-]+') ~= nil
end

local function validIconSize(value)
    return value == nil
        or (type(value) == 'number' and value == value and value ~= math.huge and value ~= -math.huge and value >= 8 and value <= 64)
end

local function validateItems(items, maxItems)
    if not isDenseArray(items, maxItems) then return false, 'invalid_items' end

    local seen = {}
    for index = 1, #items do
        local item = items[index]
        if type(item) ~= 'table'
            or not boundedString(item.id, 64, false)
            or seen[item.id]
            or not boundedString(item.label, 128, false)
            or (item.icon ~= nil and not boundedString(item.icon, 128, true))
            or (item.iconImage ~= nil and not safeIconImage(item.iconImage))
            or not validIconSize(item.iconWidth)
            or not validIconSize(item.iconHeight)
            or (item.iconColor ~= nil and not safeColor(item.iconColor))
            or (item.description ~= nil and not boundedString(item.description, 256, true))
            or (item.disabled ~= nil and type(item.disabled) ~= 'boolean')
            or (item.menu ~= nil and not boundedString(item.menu, 64, false))
            or (item.keepOpen ~= nil and type(item.keepOpen) ~= 'boolean')
            or (item.onSelect ~= nil and not isCallable(item.onSelect))
            or not validBadge(item.badge)
            or not validConfirm(item.confirm)
        then
            return false, 'invalid_item'
        end
        seen[item.id] = true
    end

    return true
end

local function acquireModal(owner)
    if type(lib._acquireModal) == 'function' then return lib._acquireModal('radial', owner, true) end
    fallbackGeneration = fallbackGeneration + 1
    return fallbackGeneration
end

local function focusModal(session)
    if type(lib._focusModal) == 'function' then return lib._focusModal('radial', session, false) end
    SetNuiFocus(true, true)
    return true
end

local function matchesModal(session, suppliedSession)
    if type(lib._matchesModal) == 'function' then
        return lib._matchesModal('radial', session, suppliedSession)
    end
    return isOpen and (suppliedSession == nil or suppliedSession == session)
end

local function releaseModal(session)
    if type(lib._releaseModal) == 'function' then return lib._releaseModal('radial', session) end
    SetNuiFocus(false, false)
    return true
end

local function safeErrorText(value)
    local ok, text = pcall(tostring, value)
    return ok and type(text) == 'string' and text or '<unprintable error>'
end

local function protectedSelect(callback, menuId, index)
    if not isCallable(callback) then return true end
    local ok, err = pcall(callback, menuId, index)
    if not ok then print(('^1[cortex-lib]^7 radial callback failed: %s'):format(safeErrorText(err))) end
    return ok
end

local function sanitizeItem(item)
    return {
        id = item.id,
        label = item.label,
        icon = item.icon,
        iconImage = item.iconImage,
        iconWidth = item.iconWidth,
        iconHeight = item.iconHeight,
        iconColor = item.iconColor,
        description = item.description,
        disabled = item.disabled,
        menu = item.menu,
        keepOpen = item.keepOpen,
        badge = item.badge,
        confirm = item.confirm,
    }
end

local function copyStoredItem(item, owner)
    return {
        id = item.id,
        label = item.label,
        icon = item.icon,
        iconImage = item.iconImage,
        iconWidth = item.iconWidth,
        iconHeight = item.iconHeight,
        iconColor = item.iconColor,
        description = item.description,
        disabled = item.disabled,
        menu = item.menu,
        keepOpen = item.keepOpen,
        badge = item.badge,
        confirm = item.confirm,
        onSelect = item.onSelect,
        _owner = owner,
    }
end

local function currentItems()
    if currentRadial then
        local menu = menus[currentRadial]
        return menu and menu.items or {}
    end
    return menuItems
end

local function buildNuiItems()
    local items = currentItems()
    local sanitized = {}
    for index = 1, #items do sanitized[index] = sanitizeItem(items[index]) end
    return sanitized
end

local function currentAppearance()
    if not currentRadial then return nil end
    local menu = menus[currentRadial]
    return menu and menu.appearance or nil
end

local function currentTitle()
    if not currentRadial then return nil end
    local menu = menus[currentRadial]
    return menu and menu.title or nil
end

local function getItemByIndex(index)
    return currentItems()[index]
end

-- Breadcrumb labels of the items that opened each submenu, root first.
local function buildTrail()
    local trail = {}
    for index = 1, #historyMeta do
        local label = historyMeta[index].label
        trail[index] = #label > MAX_TRAIL_LABEL and label:sub(1, MAX_TRAIL_LABEL) or label
    end
    return trail
end

local function refreshRadial()
    if not isOpen or bridgeHandlers ~= nil then return end
    SendNUIMessage({
        action = 'radialRefresh',
        data = {
            items = buildNuiItems(),
            menuId = currentRadial,
            appearance = currentAppearance(),
            title = currentTitle(),
            canGoBack = #menuHistory > 0,
            trail = buildTrail(),
            session = currentSession,
        }
    })
end

local PAD_BLOCKED_CONTROLS = { 22, 24, 25, 37, 44, 45, 140, 141, 143, 263, 264 }
local PAD_BUTTONS = { { 201, 'accept' }, { 202, 'back' }, { 206, 'next' }, { 205, 'prev' } }
local PAD_AIM_STEP = 0.04

local function readPad(lastAim)
    if IsUsingKeyboard(0) then return lastAim end
    for index = 1, #PAD_BLOCKED_CONTROLS do DisableControlAction(0, PAD_BLOCKED_CONTROLS[index], true) end
    local x = GetDisabledControlNormal(0, 220)
    local y = GetDisabledControlNormal(0, 221)
    if not lastAim or math.abs(x - lastAim.x) > PAD_AIM_STEP or math.abs(y - lastAim.y) > PAD_AIM_STEP then
        lastAim = { x = x, y = y }
        SendNUIMessage({ action = 'radialPadAim', data = { session = currentSession, x = x, y = y } })
    end
    for index = 1, #PAD_BUTTONS do
        local button = PAD_BUTTONS[index]
        if IsDisabledControlJustPressed(0, button[1]) then
            SendNUIMessage({ action = 'radialPadPress', data = { session = currentSession, button = button[2] } })
        end
    end
    return lastAim
end

local function startControlThread()
    if controlThreadActive then return end
    controlThreadActive = true
    CreateThread(function()
        local lastAim
        while isOpen do
            DisablePlayerFiring(PlayerId(), true)
            DisableControlAction(0, 1, true)
            DisableControlAction(0, 2, true)
            DisableControlAction(0, 142, true)
            DisableControlAction(2, 199, true)
            DisableControlAction(2, 200, true)
            for index = 1, #PAD_BUTTONS do DisableControlAction(0, PAD_BUTTONS[index][1], true) end
            lastAim = readPad(lastAim)
            Wait(0)
        end
        controlThreadActive = false
    end)
end

local function addRadialItem(items, parentMenuId)
    if type(items) == 'table' and items.id ~= nil then items = { items } end

    local owner = getInvokingOwner()
    local targetList = menuItems
    local maxItems = MAX_ROOT_ITEMS
    local targetMenuId = nil
    if parentMenuId ~= nil then
        if not boundedString(parentMenuId, 64, false) then return false, 'invalid_menu' end
        local targetMenu = menus[parentMenuId]
        if not targetMenu then return false, 'menu_not_found' end
        if targetMenu.owner ~= owner and targetMenu.shared ~= true then return false, 'owned_by_other_resource' end
        targetList = targetMenu.items
        maxItems = MAX_MENU_ITEMS
        targetMenuId = parentMenuId
    end

    local valid, err = validateItems(items, maxItems)
    if not valid then
        if err == 'invalid_item' then error('lib.addRadialItem: invalid or duplicate item') end
        return false, err
    end

    local indexes = {}
    for index = 1, #targetList do indexes[targetList[index].id] = index end

    local additions = 0
    for index = 1, #items do
        local existingIndex = indexes[items[index].id]
        local existing = existingIndex and targetList[existingIndex] or nil
        if existing and existing._owner ~= owner then return false, 'owned_by_other_resource' end
        if not existing then additions = additions + 1 end
    end
    if #targetList + additions > maxItems then return false, 'capacity_exceeded' end

    for index = 1, #items do
        local item = items[index]
        local stored = copyStoredItem(item, owner)
        local existingIndex = indexes[item.id]
        if existingIndex then
            targetList[existingIndex] = stored
        else
            targetList[#targetList + 1] = stored
            indexes[item.id] = #targetList
        end
    end

    if isOpen and bridgeHandlers == nil and currentRadial == targetMenuId then
        refreshRadial()
    end
    return true
end

local function removeRadialItem(id, parentMenuId)
    local owner = getInvokingOwner()
    local targetList = menuItems
    local targetMenu = nil
    local targetMenuId = nil
    if parentMenuId ~= nil then
        if not boundedString(parentMenuId, 64, false) then return false end
        targetMenu = menus[parentMenuId]
        if not targetMenu then return false end
        targetList = targetMenu.items
        targetMenuId = parentMenuId
    end

    for index = #targetList, 1, -1 do
        if targetList[index].id == id then
            if targetList[index]._owner ~= owner and (not targetMenu or targetMenu.owner ~= owner) then return false end
            table.remove(targetList, index)
            if isOpen and bridgeHandlers == nil and currentRadial == targetMenuId then
                refreshRadial()
            end
            return true
        end
    end
    return false
end

local function clearRadialItems(parentMenuId)
    local owner = getInvokingOwner()
    local targetList = menuItems
    local targetMenuId = nil
    if parentMenuId ~= nil then
        if not boundedString(parentMenuId, 64, false) then return false end
        local targetMenu = menus[parentMenuId]
        if not targetMenu then return false end
        if targetMenu.owner ~= owner and targetMenu.shared ~= true then return false end
        targetList = targetMenu.items
        targetMenuId = parentMenuId
    end

    for index = #targetList, 1, -1 do
        if targetList[index]._owner == owner then table.remove(targetList, index) end
    end
    if isOpen and bridgeHandlers == nil and currentRadial == targetMenuId then
        refreshRadial()
    end
    return true
end

local function registerRadial(data)
    if type(data) ~= 'table' or not boundedString(data.id, 64, false) then
        error('lib.registerRadial: menu requires a valid id')
    end
    if data.appearance ~= nil and data.appearance ~= 'compact-control' then
        return false, 'invalid_appearance'
    end
    if data.releaseSelect ~= nil and type(data.releaseSelect) ~= 'boolean' then
        return false, 'invalid_release_select'
    end
    if data.title ~= nil and not boundedString(data.title, 64, true) then
        return false, 'invalid_title'
    end
    if data.shared ~= nil and type(data.shared) ~= 'boolean' then
        return false, 'invalid_shared'
    end
    if data.unregisterOnClose ~= nil and type(data.unregisterOnClose) ~= 'boolean' then
        return false, 'invalid_unregister_on_close'
    end

    local valid, err = validateItems(data.items or {}, MAX_MENU_ITEMS)
    if not valid then return false, err end

    local owner = getInvokingOwner()
    local existing = menus[data.id]
    if existing and existing.owner ~= owner then return false, 'owned_by_other_resource' end
    if not existing and menuCount >= MAX_MENUS then return false, 'capacity_exceeded' end

    local items = {}
    for index = 1, #(data.items or {}) do items[index] = copyStoredItem(data.items[index], owner) end
    if not existing then menuCount = menuCount + 1 end
    menus[data.id] = {
        id = data.id,
        owner = owner,
        items = items,
        appearance = data.appearance,
        releaseSelect = data.releaseSelect == true,
        shared = data.shared == true,
        unregisterOnClose = data.unregisterOnClose == true,
        title = data.title ~= '' and data.title or nil,
    }
    if isOpen and bridgeHandlers == nil and currentRadial == data.id then
        local session = clearOpenRadial(true, true, 'replaced', true)
        if session then releaseModal(session) end
    end
    return true
end

local function pruneHistory(removedIds)
    local changed = false
    for index = #menuHistory, 1, -1 do
        local entry = menuHistory[index]
        if entry ~= ROOT_SENTINEL and removedIds[entry] then
            table.remove(menuHistory, index)
            table.remove(historyMeta, index)
            changed = true
        end
    end
    return changed
end

local function unregisterRadial(id)
    if not boundedString(id, 64, false) then return false end
    local owner = getInvokingOwner()
    local menu = menus[id]
    if not menu or menu.owner ~= owner then return false end

    menus[id] = nil
    menuCount = math.max(0, menuCount - 1)

    if isOpen and bridgeHandlers == nil then
        if currentRadial == id then
            local session = clearOpenRadial(true, true, 'unregistered', true)
            if session then releaseModal(session) end
        elseif pruneHistory({ [id] = true }) then
            refreshRadial()
        end
    end
    return true
end

local function clearRadials()
    local owner = getInvokingOwner()
    local removedIds = {}
    local removed = 0
    for id, menu in pairs(menus) do
        if menu.owner == owner then
            menus[id] = nil
            removedIds[id] = true
            removed = removed + 1
        end
    end
    menuCount = math.max(0, menuCount - removed)

    if isOpen and bridgeHandlers == nil and removed > 0 then
        if currentRadial and removedIds[currentRadial] then
            local session = clearOpenRadial(true, true, 'unregistered', true)
            if session then releaseModal(session) end
        elseif pruneHistory(removedIds) then
            refreshRadial()
        end
    end
    return removed
end

clearOpenRadial = function(sendMessage, instant, reason, skipAutoUnregister)
    if not isOpen then return nil end

    local session = currentSession
    local handlers = bridgeHandlers
    local visited = sessionMenus
    bridgeHandlers = nil
    isOpen = false
    setRadialPeek(false)
    currentRadial = nil
    currentOwner = nil
    currentSession = nil
    sessionMenus = {}
    menuHistory = {}
    historyMeta = {}
    transitionRevision = transitionRevision + 1

    if handlers == nil and not skipAutoUnregister and reason ~= 'focus_failed' then
        for id, menuRef in pairs(visited) do
            if menuRef.unregisterOnClose and menus[id] == menuRef then
                menus[id] = nil
                menuCount = math.max(0, menuCount - 1)
            end
        end
    end

    if sendMessage then
        SendNUIMessage({ action = 'radialHide', data = { instant = instant, session = session } })
    end
    if handlers and type(handlers.onClose) == 'function' then
        local ok, err = pcall(handlers.onClose, reason or 'closed')
        if not ok then print(('^1[cortex-lib]^7 radial bridge close failed: %s'):format(safeErrorText(err))) end
    end
    return session
end

local function showRadial(menuId)
    local owner = getInvokingOwner()
    if next(disabledOwners) ~= nil or isOpen or IsPauseMenuActive() then return false end

    local items
    local openedMenu = nil
    if menuId then
        local menu = menus[menuId]
        if not menu or (menu.owner ~= owner and menu.shared ~= true) then return false end
        currentRadial = menuId
        openedMenu = menu
        items = menu.items
    else
        currentRadial = nil
        items = menuItems
    end
    if #items == 0 then return false end

    local session = acquireModal(owner)
    if not session then currentRadial = nil; return false end

    isOpen = true
    currentOwner = owner
    currentSession = session
    sessionMenus = openedMenu and { [menuId] = openedMenu } or {}
    menuHistory = {}
    historyMeta = {}
    transitionRevision = transitionRevision + 1
    SendNUIMessage({
        action = 'radialShow',
        data = {
            items = buildNuiItems(),
            menuId = currentRadial,
            appearance = currentAppearance(),
            title = currentTitle(),
            canGoBack = false,
            trail = {},
            session = session,
            -- The opening key is still held: releasing it over an item selects it.
            releaseSelect = (openedMenu and openedMenu.releaseSelect) or nil,
        }
    })

    SetCursorLocation(0.5, 0.5)
    if not focusModal(session) then
        clearOpenRadial(true, true, 'focus_failed', true)
        releaseModal(session)
        return false
    end
    startControlThread()
    setRadialPeek(true)
    return true
end

local function closeActiveRadial(skipTransition, reason)
    if not isOpen then return end
    local session = clearOpenRadial(true, skipTransition, reason)
    releaseModal(session)
end

local function hideRadial(skipTransition)
    if not isOpen then return end
    if bridgeHandlers ~= nil or currentOwner ~= getInvokingOwner() then return false end
    closeActiveRadial(skipTransition, 'programmatic')
end

local function transitionTo(menuId, historyEntry, meta)
    local menu = menus[menuId]
    if not menu then return false end

    menuHistory[#menuHistory + 1] = historyEntry
    historyMeta[#historyMeta + 1] = meta
    currentRadial = menuId
    sessionMenus[menuId] = menu
    transitionRevision = transitionRevision + 1
    local revision = transitionRevision
    local session = currentSession
    SendNUIMessage({ action = 'radialTransitionOut', data = { session = session } })
    Wait(100)

    if not isOpen or currentSession ~= session or transitionRevision ~= revision then return false end
    SendNUIMessage({
        action = 'radialTransitionIn',
        data = {
            items = buildNuiItems(),
            menuId = currentRadial,
            appearance = currentAppearance(),
            title = currentTitle(),
            canGoBack = #menuHistory > 0,
            trail = buildTrail(),
            session = session,
        }
    })
    return true
end

local function navigateToMenu(menuId, itemOwner, label, zeroIndex)
    local menu = menus[menuId]
    if not menu or (menu.owner ~= itemOwner and menu.shared ~= true) then return false end
    return transitionTo(menuId, currentRadial or ROOT_SENTINEL, { label = label, index = zeroIndex })
end

local function radialBack()
    local previous, meta
    while #menuHistory > 0 do
        previous = table.remove(menuHistory)
        meta = table.remove(historyMeta)
        if previous == ROOT_SENTINEL or menus[previous] then break end
        previous, meta = nil, nil
    end
    if not previous then closeActiveRadial(); return end

    transitionRevision = transitionRevision + 1
    local revision = transitionRevision
    local session = currentSession
    if previous == ROOT_SENTINEL then
        currentRadial = nil
    else
        currentRadial = previous
    end
    SendNUIMessage({ action = 'radialTransitionOut', data = { session = session } })
    Wait(100)

    if not isOpen or currentSession ~= session or transitionRevision ~= revision then return end
    SendNUIMessage({
        action = 'radialTransitionIn',
        data = {
            items = buildNuiItems(),
            menuId = currentRadial,
            appearance = currentAppearance(),
            title = currentTitle(),
            canGoBack = #menuHistory > 0,
            trail = buildTrail(),
            focusIndex = meta and meta.index or nil,
            session = session,
        }
    })
end

local function disableRadial(state)
    if type(state) ~= 'boolean' then return false, 'invalid_state' end
    local owner = getInvokingOwner()
    if state == true then disabledOwners[owner] = true else disabledOwners[owner] = nil end
    if state == true and isOpen and bridgeHandlers == nil then closeActiveRadial(true, 'disabled') end
end

local function isRadialOpen() return isOpen end
local function isRadialDisabled() return next(disabledOwners) ~= nil end
local function getCurrentRadialId() return currentRadial end

local function validCallback(data)
    return type(data) == 'table'
        and isOpen
        and (data.menuId == nil or boundedString(data.menuId, 96, false))
        and data.menuId == currentRadial
        and matchesModal(currentSession, data.session)
end

RegisterNUICallback('radialClick', function(data, cb)
    if not validCallback(data) then cb({ ok = false, error = 'stale_session' }); return end

    if bridgeHandlers then
        local ok, err = true, nil
        if type(bridgeHandlers.onClick) == 'function' then
            local callOk, handlerOk, handlerErr = pcall(bridgeHandlers.onClick, data)
            if not callOk then
                print(('^1[cortex-lib]^7 radial bridge click failed: %s'):format(safeErrorText(handlerOk)))
                ok, err = false, 'handler_error'
            else
                ok, err = handlerOk ~= false, handlerErr
            end
        end
        cb({ ok = ok, error = ok and nil or (err or 'handler_error') })
        return
    end

    local rawIndex = data.index
    local zeroIndex = type(rawIndex) == 'number' and math.tointeger(rawIndex) or nil
    if not zeroIndex or zeroIndex < 0 or zeroIndex >= #currentItems() then
        cb({ ok = false, error = 'invalid_index' }); return
    end

    local index = zeroIndex + 1
    local item = getItemByIndex(index)
    if not item or data.itemId ~= item.id or data.menuId ~= currentRadial then
        cb({ ok = false, error = 'stale_item' }); return
    end

    if item.disabled then
        cb({ ok = false, error = 'disabled_item' }); return
    end

    if item.menu then
        local ok = navigateToMenu(item.menu, item._owner, item.label, zeroIndex)
        cb({ ok = ok, error = ok and nil or 'invalid_menu' })
        return
    end

    local selectedMenu = currentRadial
    local callback = item.onSelect
    if not item.keepOpen then closeActiveRadial() end
    local ok = protectedSelect(callback, selectedMenu, index)
    cb({ ok = ok, error = ok and nil or 'handler_error' })
end)

RegisterNUICallback('radialBack', function(data, cb)
    if not validCallback(data) then cb({ ok = false, error = 'stale_session' }); return end
    if bridgeHandlers then
        if type(bridgeHandlers.onBack) == 'function' then
            local ok, err = pcall(bridgeHandlers.onBack, data)
            if not ok then
                print(('^1[cortex-lib]^7 radial bridge back failed: %s'):format(safeErrorText(err)))
            end
        end
        cb({ ok = true })
        return
    end
    radialBack()
    cb({ ok = true })
end)

RegisterNUICallback('radialClose', function(data, cb)
    if not validCallback(data) then cb({ ok = false, error = 'stale_session' }); return end
    closeActiveRadial(false, 'user')
    cb({ ok = true })
end)

local function closeRadialForModal(generation)
    if currentSession == generation then clearOpenRadial(true, true, 'modal_replaced') end
end
local pendingModalSurfaces = rawget(lib, '_pendingModalSurfaces') or {}
pendingModalSurfaces.radial = closeRadialForModal
rawset(lib, '_pendingModalSurfaces', pendingModalSurfaces)
if type(lib._registerModalSurface) == 'function' then lib._registerModalSurface('radial', closeRadialForModal) end

AddEventHandler('onResourceStop', function(resourceName)
    disabledOwners[resourceName] = nil
    if resourceName == CURRENT_RESOURCE
        or (bridgeHandlers == nil and (currentOwner == resourceName
            or (currentRadial and menus[currentRadial] and menus[currentRadial].owner == resourceName)))
    then
        local session = clearOpenRadial(true, true, 'resource_stop')
        if session then releaseModal(session) end
    end

    for index = #menuItems, 1, -1 do
        if menuItems[index]._owner == resourceName then table.remove(menuItems, index) end
    end

    local removedIds = {}
    local removed = 0
    for id, menu in pairs(menus) do
        if menu.owner == resourceName then
            menus[id] = nil
            removedIds[id] = true
            removed = removed + 1
        else
            for index = #menu.items, 1, -1 do
                if menu.items[index]._owner == resourceName then
                    table.remove(menu.items, index)
                end
            end
        end
    end
    menuCount = math.max(0, menuCount - removed)
    if removed > 0 and bridgeHandlers == nil then pruneHistory(removedIds) end
    refreshRadial()
end)

-- Internal hook for oxbridge/radial.lua: shares the NUI surface, modal focus,
-- control lock, gamepad forwarding and peek hold without sharing registries.
lib._radialBridge = {
    open = function(payload, handlers)
        if type(payload) ~= 'table' or isOpen or IsPauseMenuActive() then return nil end

        local session = acquireModal(CURRENT_RESOURCE)
        if not session then return nil end

        isOpen = true
        currentOwner = CURRENT_RESOURCE
        currentSession = session
        currentRadial = payload.menuId
        bridgeHandlers = handlers or {}
        menuHistory = {}
        historyMeta = {}
        transitionRevision = transitionRevision + 1

        SendNUIMessage({
            action = 'radialShow',
            data = {
                items = payload.items or {},
                menuId = currentRadial,
                appearance = payload.appearance,
                title = payload.title,
                canGoBack = payload.canGoBack == true,
                trail = payload.trail or {},
                session = session,
            }
        })

        SetCursorLocation(0.5, 0.5)
        if not focusModal(session) then
            clearOpenRadial(true, true, 'focus_failed')
            releaseModal(session)
            return nil
        end
        startControlThread()
        setRadialPeek(true)
        return session
    end,
    refresh = function(session, payload)
        if not isOpen or not bridgeHandlers or currentSession ~= session or type(payload) ~= 'table' then return false end
        currentRadial = payload.menuId
        SendNUIMessage({
            action = 'radialRefresh',
            data = {
                items = payload.items or {},
                menuId = currentRadial,
                appearance = payload.appearance,
                title = payload.title,
                canGoBack = payload.canGoBack == true,
                trail = payload.trail or {},
                session = session,
            }
        })
        return true
    end,
    transition = function(session, payload)
        if not isOpen or not bridgeHandlers or currentSession ~= session or type(payload) ~= 'table' then return false end
        transitionRevision = transitionRevision + 1
        local revision = transitionRevision
        currentRadial = payload.menuId
        SendNUIMessage({ action = 'radialTransitionOut', data = { session = session } })
        Wait(100)

        if not isOpen or not bridgeHandlers or currentSession ~= session or transitionRevision ~= revision then
            return false
        end
        SendNUIMessage({
            action = 'radialTransitionIn',
            data = {
                items = payload.items or {},
                menuId = currentRadial,
                appearance = payload.appearance,
                title = payload.title,
                canGoBack = payload.canGoBack == true,
                trail = payload.trail or {},
                focusIndex = payload.focusIndex,
                session = session,
            }
        })
        return true
    end,
    close = function(session, skipTransition)
        if not isOpen or not bridgeHandlers then return false end
        if session ~= nil and currentSession ~= session then return false end
        closeActiveRadial(skipTransition, 'programmatic')
        return true
    end,
    isOpen = function()
        return isOpen and bridgeHandlers ~= nil
    end,
    getSession = function()
        return bridgeHandlers and currentSession or nil
    end,
}

exports('addRadialItem', addRadialItem)
exports('removeRadialItem', removeRadialItem)
exports('clearRadialItems', clearRadialItems)
exports('registerRadial', registerRadial)
exports('unregisterRadial', unregisterRadial)
exports('clearRadials', clearRadials)
exports('showRadial', showRadial)
exports('hideRadial', hideRadial)
exports('disableRadial', disableRadial)
exports('isRadialOpen', isRadialOpen)
exports('isRadialDisabled', isRadialDisabled)
exports('getCurrentRadialId', getCurrentRadialId)

lib.addRadialItem = addRadialItem
lib.removeRadialItem = removeRadialItem
lib.clearRadialItems = clearRadialItems
lib.registerRadial = registerRadial
lib.unregisterRadial = unregisterRadial
lib.clearRadials = clearRadials
lib.showRadial = showRadial
lib.hideRadial = hideRadial
lib.disableRadial = disableRadial
lib.isRadialOpen = isRadialOpen
lib.isRadialDisabled = isRadialDisabled
lib.getCurrentRadialId = getCurrentRadialId

return {
    addRadialItem = addRadialItem,
    removeRadialItem = removeRadialItem,
    clearRadialItems = clearRadialItems,
    registerRadial = registerRadial,
    unregisterRadial = unregisterRadial,
    clearRadials = clearRadials,
    showRadial = showRadial,
    hideRadial = hideRadial,
    disableRadial = disableRadial,
    isRadialOpen = isRadialOpen,
    isRadialDisabled = isRadialDisabled,
    getCurrentRadialId = getCurrentRadialId,
}
