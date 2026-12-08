local OxBridge = OxBridge or (lib and (rawget(lib, '_oxbridge') or rawget(lib, '_oxBridge')))
if type(OxBridge) ~= 'table' or type(OxBridge.define) ~= 'function' then return end

local CURRENT_RESOURCE = GetCurrentResourceName()
local MAX_TRAIL_LABEL = 64

local rootItems = {}
local subMenus = {}
local menuHistory = {}
local currentMenuId = nil
local activeSession = nil
local isDisabled = false

local function isBridgeReady()
    return type(OxBridge.ready) ~= 'function' or OxBridge.ready('radial') == true
end

local function fallback(exportName, ...)
    if type(OxBridge.fallback) == 'function' then
        return OxBridge.fallback(exportName, ...)
    end
    return nil
end

local function getRadialBridge()
    return lib and rawget(lib, '_radialBridge') or nil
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

local function sanitizeImageUrl(value)
    if type(value) ~= 'string' then return nil end
    local raw = value:gsub('\0', ''):match('^%s*(.-)%s*$')
    if raw == '' or #raw > 512 or raw:find('[%s"\'<>\\]') or raw:find('%c') then return nil end
    local resource, path = raw:match('^nui://([%w_%-]+)/([^%?&#]+)$')
    if resource then
        if path == '' or path:find('..', 1, true) or path:sub(1, 1) == '/' then return nil end
        return raw
    end
    if raw:match('^https://[%w%.%-]+') then
        return raw
    end
    return nil
end

local function normalizeIcon(icon)
    if icon == nil then return nil, nil end
    local iconStr, imageUrl
    if type(OxBridge.normalizeIcon) == 'function' then
        iconStr, imageUrl = OxBridge.normalizeIcon(icon)
    elseif type(icon) == 'string' then
        if icon:match('^%s*https?://') or icon:match('^%s*nui://') then
            imageUrl = icon
        else
            iconStr = icon
        end
    elseif type(icon) == 'table' then
        local first, second = rawget(icon, 1), rawget(icon, 2)
        if type(second) == 'string' and second ~= '' then
            iconStr = type(first) == 'string' and first ~= '' and (first .. ' fa-' .. second:gsub('^fa%-', '')) or second
        elseif type(first) == 'string' then
            iconStr = first
        end
    end

    if imageUrl == nil and type(iconStr) == 'string' then
        local trimmed = iconStr:match('^%s*(.-)%s*$')
        if trimmed:match('^https?://') or trimmed:match('^nui://') then
            imageUrl = trimmed
            iconStr = nil
        end
    end

    local safeImage = sanitizeImageUrl(imageUrl)
    if safeImage then
        return nil, safeImage
    end

    if type(iconStr) ~= 'string' then return nil, nil end
    iconStr = iconStr:gsub('\0', ''):match('^%s*(.-)%s*$')
    if iconStr == '' or iconStr:match('^[%a][%w%+%.%-]*:') then return nil, nil end
    if #iconStr > 64 then iconStr = iconStr:sub(1, 64) end
    return iconStr, nil
end

local function normalizeIconSize(value)
    if not isFiniteNumber(value) then return nil end
    local rounded = math.floor(value + 0.5)
    if rounded < 8 then rounded = 8 end
    if rounded > 64 then rounded = 64 end
    return rounded
end

local function isItemArray(value)
    if type(value) ~= 'table' then return false end
    if value[1] == nil then return false end
    if value.id ~= nil or value.label ~= nil or value.icon ~= nil or value.menu ~= nil or value.onSelect ~= nil then
        return false
    end
    return true
end

local function copyOxItem(rawItem, owner, fallbackId)
    if type(rawItem) ~= 'table' then return nil end

    local rawId = rawItem.id
    local id = nil
    if rawId ~= nil then
        id = sanitizeText(rawId, 64, nil)
    end
    local nuiId = id or fallbackId
    local label = sanitizeText(rawItem.label, 128, nuiId or 'Action')
    local icon, iconImage = normalizeIcon(rawItem.icon)
    local menu = rawItem.menu ~= nil and sanitizeText(rawItem.menu, 96, nil) or nil
    local onSelect = rawItem.onSelect
    if type(onSelect) ~= 'string' and not isCallable(onSelect) then
        onSelect = nil
    end

    return {
        id = id,
        _nuiId = nuiId,
        label = label,
        icon = icon,
        iconImage = iconImage,
        iconWidth = iconImage and normalizeIconSize(rawItem.iconWidth) or nil,
        iconHeight = iconImage and normalizeIconSize(rawItem.iconHeight) or nil,
        iconColor = normalizeColor(rawItem.iconColor),
        description = rawItem.description ~= nil and sanitizeText(rawItem.description, 256, '') or nil,
        disabled = rawItem.disabled == true or nil,
        menu = menu,
        keepOpen = rawItem.keepOpen == true or nil,
        onSelect = onSelect,
        resource = owner,
    }
end

local function getItemList(menuId)
    if menuId ~= nil then
        local menu = subMenus[menuId]
        return menu and menu.items or {}
    end
    return rootItems
end

local function buildNuiItems(menuId)
    local list = getItemList(menuId)
    local packed = {}
    local usedIds = {}
    local prefix = menuId and ('ox:' .. menuId .. ':') or 'ox:root:'

    for index = 1, #list do
        local item = list[index]
        local candidate = item.id or item._nuiId or (prefix .. index)
        if usedIds[candidate] then
            candidate = candidate .. ':' .. index
        end
        usedIds[candidate] = true
        item._nuiId = candidate

        packed[index] = {
            id = candidate,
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
        }
    end

    return packed
end

local function buildTrail()
    local trail = {}
    for index = 1, #menuHistory do
        local label = menuHistory[index].label or ''
        trail[index] = #label > MAX_TRAIL_LABEL and label:sub(1, MAX_TRAIL_LABEL) or label
    end
    return trail
end

local function currentTitle()
    if currentMenuId == nil then return nil end
    local menu = subMenus[currentMenuId]
    if menu and type(menu.title) == 'string' and menu.title ~= '' then
        return sanitizeText(menu.title, 64, nil)
    end
    return nil
end

local function buildViewPayload(focusIndex)
    return {
        items = buildNuiItems(currentMenuId),
        menuId = currentMenuId,
        title = currentTitle(),
        canGoBack = #menuHistory > 0,
        trail = buildTrail(),
        focusIndex = focusIndex,
    }
end

local function isOxRadialOpen()
    if activeSession == nil then return false end
    local bridge = getRadialBridge()
    if not bridge or not bridge.isOpen() or bridge.getSession() ~= activeSession then
        activeSession = nil
        currentMenuId = nil
        menuHistory = {}
        return false
    end
    return true
end

local function refreshCurrentView()
    if not isOxRadialOpen() then return false end
    local bridge = getRadialBridge()
    if not bridge then return false end
    return bridge.refresh(activeSession, buildViewPayload(nil))
end

local function transitionToCurrentView(focusIndex)
    if not isOxRadialOpen() then return false end
    local bridge = getRadialBridge()
    if not bridge then return false end
    return bridge.transition(activeSession, buildViewPayload(focusIndex))
end

local function menuHasLinkTo(menuId, childMenuId)
    local list = getItemList(menuId)
    for i = 1, #list do
        if list[i].menu == childMenuId then
            return true
        end
    end
    return false
end

local function refreshAfterMutation(changedMenuId)
    if not isOxRadialOpen() then return end

    if changedMenuId == currentMenuId then
        refreshCurrentView()
        return
    end

    for i = 1, #menuHistory do
        local entry = menuHistory[i]
        if entry.menuId == changedMenuId then
            if menuHasLinkTo(changedMenuId, entry.targetMenu) then
                return
            end
            for j = #menuHistory, i, -1 do
                menuHistory[j] = nil
            end
            currentMenuId = changedMenuId
            transitionToCurrentView()
            return
        end
    end
end

local function invokeStringExport(exportName, itemResource, menuResource, selectedMenuId, itemIndex)
    local primary = menuResource or itemResource
    local secondary = (itemResource and itemResource ~= primary) and itemResource or nil

    if itemResource and menuResource and itemResource ~= menuResource then
        local okItem, resourceExports = pcall(function() return exports[itemResource] end)
        if okItem and resourceExports and resourceExports[exportName] then
            primary, secondary = itemResource, menuResource
        end
    end

    if not primary then
        print(('^1[cortex-lib]^7 oxbridge radial export "%s" has no owner resource'):format(tostring(exportName)))
        return false
    end

    local ok, err = pcall(function()
        return exports[primary][exportName](0, selectedMenuId, itemIndex)
    end)
    if not ok and secondary then
        local ok2, err2 = pcall(function()
            return exports[secondary][exportName](0, selectedMenuId, itemIndex)
        end)
        if ok2 then return true end
        err = err2
    end

    if not ok then
        print(('^1[cortex-lib]^7 oxbridge radial export "%s.%s" failed: %s'):format(
            tostring(primary), tostring(exportName), safeErrorText(err)
        ))
        return false
    end
    return true
end

local function handleBridgeClick(data)
    if not isOxRadialOpen() then return false, 'stale_session' end
    local bridge = getRadialBridge()
    if not bridge then return false, 'bridge_unavailable' end

    local list = getItemList(currentMenuId)
    local zeroIndex = type(data.index) == 'number' and math.tointeger(data.index) or nil
    if not zeroIndex or zeroIndex < 0 or zeroIndex >= #list then
        return false, 'invalid_index'
    end

    local itemIndex = zeroIndex + 1
    local item = list[itemIndex]
    if not item or data.itemId ~= item._nuiId then
        return false, 'stale_item'
    end
    if item.disabled then
        return false, 'disabled_item'
    end

    local selectedMenuId = currentMenuId
    local currentMenuObj = selectedMenuId and subMenus[selectedMenuId] or nil
    local navOk = true

    if item.menu then
        if not subMenus[item.menu] then
            print(('^1[cortex-lib]^7 oxbridge radial submenu "%s" not found'):format(tostring(item.menu)))
            return false, 'invalid_menu'
        end
        menuHistory[#menuHistory + 1] = {
            menuId = currentMenuId,
            label = item.label,
            zeroIndex = zeroIndex,
            targetMenu = item.menu,
        }
        currentMenuId = item.menu
        navOk = transitionToCurrentView(nil)
    elseif not item.keepOpen then
        bridge.close(activeSession, false)
    end

    local onSelect = item.onSelect
    if onSelect ~= nil then
        if type(onSelect) == 'string' then
            local ok = invokeStringExport(
                onSelect,
                item.resource,
                currentMenuObj and currentMenuObj.resource or nil,
                selectedMenuId,
                itemIndex
            )
            return ok, ok and nil or 'handler_error'
        elseif isCallable(onSelect) then
            local ok, err = pcall(onSelect, selectedMenuId, itemIndex)
            if not ok then
                print(('^1[cortex-lib]^7 oxbridge radial onSelect failed: %s'):format(safeErrorText(err)))
                return false, 'handler_error'
            end
        end
    end

    return navOk, navOk and nil or 'transition_aborted'
end

local function handleBridgeBack()
    if not isOxRadialOpen() then return end
    local bridge = getRadialBridge()
    if not bridge then return end

    if #menuHistory == 0 then
        bridge.close(activeSession, false)
        return
    end

    local prev = table.remove(menuHistory)
    currentMenuId = prev.menuId
    transitionToCurrentView(prev.zeroIndex)
end

local function handleBridgeClose()
    activeSession = nil
    currentMenuId = nil
    menuHistory = {}
end

local function openOxRadial()
    local bridge = getRadialBridge()
    if not bridge or isDisabled or #rootItems == 0 then return false end

    currentMenuId = nil
    menuHistory = {}
    local session = bridge.open(buildViewPayload(nil), {
        onClick = handleBridgeClick,
        onBack = handleBridgeBack,
        onClose = handleBridgeClose,
    })
    if not session then
        currentMenuId = nil
        menuHistory = {}
        return false
    end

    activeSession = session
    return true
end

local function oxRegisterRadial(radial)
    if not isBridgeReady() then
        return fallback('registerRadial', radial)
    end
    if type(radial) ~= 'table' or not radial.id then
        error('No radial menu id was provided.')
    end

    local menuId = sanitizeText(radial.id, 96, nil)
    if not menuId then
        error('Invalid radial menu id.')
    end

    local owner = getInvokingOwner()
    local storedItems = {}
    local rawItems = type(radial.items) == 'table' and radial.items or {}
    for index = 1, #rawItems do
        local copied = copyOxItem(rawItems[index], owner, ('ox:%s:%d'):format(menuId, index))
        if copied then
            storedItems[#storedItems + 1] = copied
        end
    end

    subMenus[menuId] = {
        id = menuId,
        resource = owner,
        title = radial.title ~= nil and sanitizeText(radial.title, 64, nil) or nil,
        items = storedItems,
    }

    if isOxRadialOpen() then
        refreshAfterMutation(menuId)
    end
end

local function oxAddRadialItem(items, parentMenuId)
    if not isBridgeReady() then
        return fallback('addRadialItem', items, parentMenuId)
    end
    if type(items) ~= 'table' or next(items) == nil then return end

    local targetList
    if parentMenuId ~= nil then
        local parent = subMenus[parentMenuId]
        if not parent then
            error('No radial submenu with such parent id found.')
        end
        targetList = parent.items
    else
        targetList = rootItems
    end

    local owner = getInvokingOwner()
    local incoming = isItemArray(items) and items or { items }
    local prefix = parentMenuId and ('ox:' .. tostring(parentMenuId) .. ':') or 'ox:root:'

    for i = 1, #incoming do
        local copied = copyOxItem(incoming[i], owner, prefix .. (#targetList + 1))
        if copied then
            local replaced = false
            if copied.id ~= nil then
                for j = 1, #targetList do
                    if targetList[j].id == copied.id then
                        targetList[j] = copied
                        replaced = true
                        break
                    end
                end
            end
            if not replaced then
                targetList[#targetList + 1] = copied
            end
        end
    end

    if isOxRadialOpen() then
        if (parentMenuId == nil and currentMenuId == nil) or (parentMenuId ~= nil and currentMenuId == parentMenuId) then
            refreshCurrentView()
        end
    end
end

local function oxRemoveRadialItem(id, parentMenuId)
    if not isBridgeReady() then
        return fallback('removeRadialItem', id, parentMenuId)
    end

    local targetList
    if parentMenuId ~= nil then
        local parent = subMenus[parentMenuId]
        if not parent then
            error('No radial sub menu with such parent id found.')
        end
        targetList = parent.items
    else
        targetList = rootItems
    end

    local removed = false
    for i = 1, #targetList do
        if targetList[i].id == id then
            table.remove(targetList, i)
            removed = true
            break
        end
    end

    if removed and isOxRadialOpen() then
        refreshAfterMutation(parentMenuId)
    end
end

local function oxClearRadialItems()
    if not isBridgeReady() then
        return fallback('clearRadialItems')
    end

    rootItems = {}
    if isOxRadialOpen() then
        local wasSubmenu = currentMenuId ~= nil
        menuHistory = {}
        currentMenuId = nil
        if wasSubmenu then
            transitionToCurrentView(nil)
        else
            refreshCurrentView()
        end
    end
end

local function oxHideRadial()
    if not isBridgeReady() then
        return fallback('hideRadial')
    end
    if not isOxRadialOpen() then return end

    local bridge = getRadialBridge()
    if bridge then
        bridge.close(activeSession, false)
    else
        handleBridgeClose()
    end
end

local function oxDisableRadial(state)
    if not isBridgeReady() then
        return fallback('disableRadial', state)
    end
    isDisabled = not not state
    if isDisabled and isOxRadialOpen() then
        local bridge = getRadialBridge()
        if bridge then
            bridge.close(activeSession, true)
        else
            handleBridgeClose()
        end
    end
end

local function oxGetCurrentRadialId()
    if not isBridgeReady() then
        return fallback('getCurrentRadialId')
    end
    if not isOxRadialOpen() then return nil end
    return currentMenuId
end

AddEventHandler('onClientResourceStop', function(resourceName)
    if resourceName == CURRENT_RESOURCE then
        rootItems = {}
        subMenus = {}
        menuHistory = {}
        currentMenuId = nil
        activeSession = nil
        isDisabled = false
        return
    end

    local rootChanged = false
    for i = #rootItems, 1, -1 do
        if rootItems[i].resource == resourceName then
            table.remove(rootItems, i)
            rootChanged = true
        end
    end

    local changedMenus = {}
    for id, menu in pairs(subMenus) do
        if menu.resource == resourceName then
            subMenus[id] = nil
            changedMenus[id] = 'removed'
        else
            local menuItemsChanged = false
            for i = #menu.items, 1, -1 do
                if menu.items[i].resource == resourceName then
                    table.remove(menu.items, i)
                    menuItemsChanged = true
                end
            end
            if menuItemsChanged then
                changedMenus[id] = 'updated'
            end
        end
    end

    if not isOxRadialOpen() then return end

    local bridge = getRadialBridge()
    if currentMenuId == nil then
        if rootChanged then
            if #rootItems == 0 and bridge then
                bridge.close(activeSession, true)
            else
                refreshCurrentView()
            end
        end
        return
    end

    -- Walk history from root downward to confirm the full active path still exists.
    local pathBrokenAt = nil
    for i = 1, #menuHistory do
        local entry = menuHistory[i]
        local parentExists = entry.menuId == nil or subMenus[entry.menuId] ~= nil
        local childExists = subMenus[entry.targetMenu] ~= nil
        if not parentExists or not childExists or not menuHasLinkTo(entry.menuId, entry.targetMenu) then
            pathBrokenAt = i
            break
        end
    end

    if pathBrokenAt ~= nil then
        local fallbackMenu = menuHistory[pathBrokenAt].menuId
        if fallbackMenu ~= nil and subMenus[fallbackMenu] == nil then
            fallbackMenu = nil
            menuHistory = {}
        else
            for j = #menuHistory, pathBrokenAt, -1 do
                menuHistory[j] = nil
            end
        end
        currentMenuId = fallbackMenu
        if currentMenuId == nil and #rootItems == 0 and bridge then
            bridge.close(activeSession, true)
        else
            transitionToCurrentView(nil)
        end
    elseif subMenus[currentMenuId] == nil then
        menuHistory = {}
        currentMenuId = nil
        if #rootItems == 0 and bridge then
            bridge.close(activeSession, true)
        else
            transitionToCurrentView(nil)
        end
    elseif changedMenus[currentMenuId] == 'updated' then
        refreshCurrentView()
    end
end)

local radialKey = GetConvar and GetConvar('cortex_ox_radial_key', 'F1') or 'F1'
if type(radialKey) ~= 'string' or radialKey == '' then radialKey = 'F1' end

RegisterCommand('+cortex_ox_radial', function()
    if not isBridgeReady() then return end
    if isDisabled then return end

    if isOxRadialOpen() then
        oxHideRadial()
        return
    end

    if #rootItems == 0 or IsNuiFocused() or IsPauseMenuActive() then return end
    openOxRadial()
end, false)
RegisterCommand('-cortex_ox_radial', function() end, false)
RegisterKeyMapping('+cortex_ox_radial', 'Cortex: Radial menu (ox_lib)', 'keyboard', radialKey)

OxBridge.define('radial', 'registerRadial', oxRegisterRadial)
OxBridge.define('radial', 'addRadialItem', oxAddRadialItem)
OxBridge.define('radial', 'removeRadialItem', oxRemoveRadialItem)
OxBridge.define('radial', 'clearRadialItems', oxClearRadialItems)
OxBridge.define('radial', 'hideRadial', oxHideRadial)
OxBridge.define('radial', 'disableRadial', oxDisableRadial)
OxBridge.define('radial', 'getCurrentRadialId', oxGetCurrentRadialId)
