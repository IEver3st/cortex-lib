local TYPES = { info = 'info', inform = 'info', success = 'success', warning = 'warning', error = 'error' }
local DEFAULT_DURATION = 3000
local MAX_DURATION = 600000
local sequence = 0

local function clip(value, limit)
    if #value <= limit then return value end
    local cut = limit
    while cut > 0 and ((value:byte(cut + 1) or 0) & 0xC0) == 0x80 do cut = cut - 1 end
    return value:sub(1, cut)
end

local function isFinite(value)
    return type(value) == 'number' and value == value and value ~= math.huge and value ~= -math.huge
end

local function text(value, limit)
    if value == nil or value == false then return '' end
    local kind = type(value)
    if kind == 'number' then
        if not isFinite(value) then return nil end
        return clip(tostring(value), limit)
    end
    if kind == 'boolean' then return tostring(value) end
    if kind ~= 'string' or value:find('\0', 1, true) then return nil end
    return clip(value, limit)
end

local function resolveType(notifyType)
    if type(notifyType) ~= 'string' then return 'info' end
    return TYPES[notifyType:lower()] or 'info'
end

local function soundName(value)
    return type(value) == 'string' and #value > 0 and #value <= 128 and value:match('^[%w_%-]+$') ~= nil
end

local function sound(value)
    if type(value) ~= 'table' or value.bank ~= nil then return nil end
    if not soundName(value.name) or not soundName(value.set) then return nil end
    return { name = value.name, set = value.set }
end

local function bankSound(value)
    if type(value) ~= 'table' or value.bank == nil then return nil end
    if type(value.bank) ~= 'string' or value.bank == '' or #value.bank > 128 or value.bank:find('[^%w_%-/]') then return nil end
    if not soundName(value.name) or not soundName(value.set) then return nil end
    return { bank = value.bank, name = value.name, set = value.set }
end

local function soundsOn()
    local getter = lib and rawget(lib, 'getSetting')
    if type(getter) ~= 'function' then return true end
    local ok, enabled = pcall(getter, 'notifySound')
    return not ok or enabled == nil or enabled == true
end

local function playBankSound(value)
    if not soundsOn() then return end
    CreateThread(function()
        local deadline = GetGameTimer() + 10000
        while not RequestScriptAudioBank(value.bank, false) do
            if GetGameTimer() > deadline then return end
            Wait(0)
        end
        local soundId = GetSoundId()
        PlaySoundFrontend(soundId, value.name, value.set, true)
        local stop = GetGameTimer() + 10000
        while not HasSoundFinished(soundId) and GetGameTimer() < stop do Wait(100) end
        ReleaseSoundId(soundId)
        ReleaseNamedScriptAudioBank(value.bank)
    end)
end

local function noticeId(value)
    if isFinite(value) then value = tostring(value) end
    if type(value) == 'string' and value ~= '' and not value:find('\0', 1, true) then
        return clip(value, 128)
    end
    sequence = sequence + 1
    return ('ox:%d'):format(sequence)
end

local function translate(data, notifyType)
    if type(data) == 'string' then data = { description = data } end
    if type(data) ~= 'table' then return nil end
    local title, description = text(data.title, 128), text(data.description, 2048)
    if not title or not description or (title == '' and description == '') then return nil end
    local duration = tonumber(data.duration)
    if not duration or duration ~= duration or duration <= 0 then duration = DEFAULT_DURATION end
    if duration < 1 or duration > MAX_DURATION then return nil end

    local noticeSound
    if data.sound == false or (type(data.sound) == 'table' and data.sound.bank ~= nil) then
        noticeSound = false
    else
        noticeSound = sound(data.sound)
    end

    return {
        id = noticeId(data.id),
        title = title,
        description = description,
        duration = math.floor(duration),
        type = resolveType(notifyType),
        showDuration = data.showDuration ~= false,
        sound = noticeSound,
    }
end

local function draw(data, notifyType)
    local notifyFn = lib and rawget(lib, 'notify')
    if type(notifyFn) ~= 'function' then return false end
    local payload = translate(data, notifyType)
    if not payload then return false end
    local ok, result = pcall(notifyFn, payload)
    if not ok or type(result) ~= 'string' then return false end
    local banked = type(data) == 'table' and bankSound(data.sound) or nil
    if banked then playBankSound(banked) end
    return true
end

local function notify(data)
    if OxBridge.ready('notify') and draw(data, type(data) == 'table' and (data.type or data.status) or nil) then return end
    return OxBridge.fallback('notify', data)
end

local function defaultNotify(data)
    if OxBridge.ready('notify') and draw(data, type(data) == 'table' and (data.status or data.type) or nil) then return end
    return OxBridge.fallback('defaultNotify', data)
end

local function handleNetNotify(data)
    if type(OxBridge.recordNetCall) == 'function' then OxBridge.recordNetCall('ox_lib:notify') end
    if OxBridge.ready('notify') and draw(data, type(data) == 'table' and (data.type or data.status) or nil) then
        return true
    end
    if type(OxBridge.recordNetFallback) == 'function' then OxBridge.recordNetFallback('ox_lib:notify') end
    return false
end

local function handleNetDefaultNotify(data)
    if type(OxBridge.recordNetCall) == 'function' then OxBridge.recordNetCall('ox_lib:defaultNotify') end
    if OxBridge.ready('notify') and draw(data, type(data) == 'table' and (data.status or data.type) or nil) then
        return true
    end
    if type(OxBridge.recordNetFallback) == 'function' then OxBridge.recordNetFallback('ox_lib:defaultNotify') end
    return false
end

OxBridge.define('notify', 'notify', notify)
OxBridge.define('notify', 'defaultNotify', defaultNotify)

if type(OxBridge.defineNetEvent) == 'function' then
    OxBridge.defineNetEvent('notify', 'ox_lib:notify')
    OxBridge.defineNetEvent('notify', 'ox_lib:defaultNotify')
end
if exports then
    exports('_oxBridgeNetNotify', handleNetNotify)
    exports('_oxBridgeNetDefaultNotify', handleNetDefaultNotify)
end

RegisterNetEvent('cortex-lib:oxbridge:notify', function(data)
    if type(data) ~= 'table' then return end
    if OxBridge.enabled('notify') then
        if draw(data, data.type or data.status) then return end
        if OxBridge.oxPresent() and OxBridge.original('notify') then
            OxBridge.fallback('notify', data)
            return
        end
    end
    TriggerEvent('ox_lib:notify', data)
end)
