local RESOURCE = GetCurrentResourceName()
local holders = {}
local anonymous = 0

local function payload(text, notifyType, duration, subTitle, notifyPosition)
    local title, description
    if type(text) == 'table' then
        title = text.text or 'Placeholder'
        description = text.caption
    elseif subTitle then
        title = text
        description = subTitle
    else
        description = text
    end
    return {
        id = title,
        title = title,
        description = description,
        duration = duration,
        type = notifyType,
        position = notifyPosition,
    }
end

local function notify(source, text, notifyType, duration, subTitle, notifyPosition, notifyStyle, notifyIcon, notifyIconColor)
    local data = payload(text, notifyType, duration, subTitle, notifyPosition)
    data.style, data.icon, data.iconColor = notifyStyle, notifyIcon, notifyIconColor
    if OxBridge.enabled('notify') then
        TriggerClientEvent('cortex-lib:oxbridge:notify', source, data)
        return
    end
    TriggerClientEvent('ox_lib:notify', source, data)
end

AddEventHandler('__cfx_export_qbx_core_Notify', function(setCB)
    if OxBridge.externalBridgeActive() then return end
    setCB(notify)
    anonymous = anonymous + 1
    local consumer = GetInvokingResource() or ('#' .. anonymous)
    holders[consumer] = setCB
    SetTimeout(0, function()
        if holders[consumer] == setCB and not OxBridge.externalBridgeActive() then
            pcall(setCB, notify)
        end
    end)
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= RESOURCE then return end
    for _, setCB in pairs(holders) do pcall(setCB, nil) end
    holders = {}
end)

AddEventHandler('onServerResourceStop', function(resource)
    if resource == RESOURCE then return end
    if resource == 'qbx_core' then
        holders = {}
    else
        holders[resource] = nil
    end
end)
