local GetNumResources = GetNumResources
local GetResourceByFindIndex = GetResourceByFindIndex
local GetResourceKvpString = GetResourceKvpString
local GetResourceState = GetResourceState
local SetResourceKvp = SetResourceKvp
local DeleteResourceKvp = DeleteResourceKvp

local CURRENT_RESOURCE = GetCurrentResourceName()
local SETTINGS_PREFIX = 'cortex:'
local CORTEX_TAB_ID = 'cortex'
local SERVER_DEFAULT_CONVAR = 'cortex_default:%s:%s'
local MAX_TABS = 32
local MAX_FIELDS = 128
local MAX_OPTIONS = 64
local MAX_SETTINGS_PER_TAB = 128
local MAX_GROUP_LENGTH = 32
local CORTEX_GROUP = 'Everyday'
local DEFAULT_TAB_GROUPS = {
    ['cortex-hud'] = 'Everyday',
    ['cortex-chat'] = 'Everyday',
    ['cortex-inventory'] = 'Everyday',
    ['cortex-emotemenu'] = 'Everyday',
    ['cortex-pinpoint'] = 'Everyday',
    ['cortex-banking'] = 'Everyday',
    ['cortex-flashlight'] = 'Equipment',
    ['cortex-arges'] = 'Equipment',
    gunsmith = 'Equipment',
    ['cortex-megaphone'] = 'Equipment',
    ['cortex-radar'] = 'Equipment',
    ['cortex-radio'] = 'Equipment',
    ['cortex-thrusters'] = 'Equipment',
    ['cortex-drone'] = 'Equipment',
    polcam = 'Equipment',
    ['cortex-minigames'] = 'Activities',
    ['cortex-rewind'] = 'Activities',
    ['cortex-admin'] = 'Staff',
}

local registeredTabs = {}
local registeredOrder = {}
local settingIndex = {}
local settingListeners = {}
local discoveredResources = {}
local lazyProbedResources = {}
local LAZY_PROBE_RETRY_MS = 1000
local discoveryDirty = true

local settingsOpen = false
local previewSnapshot = nil
local settingsSession = nil
local settingsOwner = nil
local settingsReady = false
local fallbackGeneration = 0
local rollbackPreviewValues
local SETTINGS_READY_TIMEOUT = 10000

local function getInvokingOwner()
    local owner = GetInvokingResource and GetInvokingResource() or nil
    return owner or CURRENT_RESOURCE
end

local function getRegistrationOwner(fallback)
    local owner = GetInvokingResource and GetInvokingResource() or nil
    return owner or fallback
end

local function boundedString(value, maxLength, allowEmpty)
    return type(value) == 'string'
        and (allowEmpty or value ~= '')
        and #value <= maxLength
        and not value:find('\0', 1, true)
end

local function safeObjectKey(value, maxLength)
    return boundedString(value, maxLength, false)
        and not value:find('%c')
        and value ~= '__proto__'
        and value ~= 'prototype'
        and value ~= 'constructor'
end

local function resolveTabGroup(tabId, group)
    if boundedString(group, MAX_GROUP_LENGTH, false) and not group:find('%c') and group:find('%S') then
        return group
    end
    return DEFAULT_TAB_GROUPS[tabId]
end

local function safeErrorText(value)
    local ok, text = pcall(tostring, value)
    if not ok or type(text) ~= 'string' then return '<unprintable error>' end
    if #text > 512 then return text:sub(1, 512) .. '...' end
    return text
end

local function isFiniteNumber(value)
    return type(value) == 'number' and value == value and value ~= math.huge and value ~= -math.huge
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

local function acquireSettingsModal(owner)
    if type(lib._acquireModal) == 'function' then return lib._acquireModal('settings', owner) end
    fallbackGeneration = fallbackGeneration + 1
    return fallbackGeneration
end

local function focusSettingsModal(session)
    if type(lib._focusModal) == 'function' then return lib._focusModal('settings', session, false) end
    SetNuiFocus(true, true)
    return true
end

local function matchesSettingsModal(data)
    if not settingsOpen or not settingsSession then return false end
    if type(lib._matchesModal) == 'function' then
        return type(data) == 'table' and lib._matchesModal('settings', settingsSession, data.session)
    end
    return type(data) == 'table' and (data.session == nil or data.session == settingsSession)
end

local function releaseSettingsFocus()
    local session = settingsSession
    settingsOpen = false
    settingsSession = nil
    settingsOwner = nil
    settingsReady = false
    if type(lib._releaseModal) == 'function' then
        if session then lib._releaseModal('settings', session) end
    else
        SetNuiFocus(false, false)
    end
    if rawget(lib, '_settingsVisibilityChanged') then lib._settingsVisibilityChanged(false) end
end

---@type { value: string, label: string, name: string, set: string }[]
local NOTIFY_SOUND_CATALOG = {
    { value = 'mp_idle_kick', label = 'MP Idle Kick', name = 'MP_IDLE_KICK', set = 'HUD_FRONTEND_DEFAULT_SOUNDSET' },
    { value = 'mp_award', label = 'MP Award', name = 'MP_AWARD', set = 'HUD_FRONTEND_DEFAULT_SOUNDSET' },
    { value = 'highlight_nav', label = 'Highlight Nav', name = 'HIGHLIGHT_NAV_UP_DOWN', set = 'HUD_FRONTEND_DEFAULT_SOUNDSET' },
    { value = 'error_fe', label = 'Error', name = 'ERROR', set = 'HUD_FRONTEND_MP_SOUNDSET' },
    { value = 'timer', label = 'Timer', name = 'TIMER', set = 'HUD_FRONTEND_DEFAULT_SOUNDSET' },
    { value = 'atm_window', label = 'ATM Window', name = 'ATM_WINDOW', set = 'HUD_FRONTEND_DEFAULT_SOUNDSET' },
    { value = 'dropped', label = 'Dropped', name = 'Dropped', set = 'HUD_FRONTEND_MP_COLLECTABLE_SOUNDS' },
    { value = 'radio_off_high', label = 'Radio Off High', name = 'Off_High', set = 'MP_RADIO_SFX' },
    { value = 'radio_retune_high', label = 'Radio Retune High', name = 'Retune_High', set = 'MP_RADIO_SFX' },
    { value = 'lose_1st_biker', label = 'Lose 1st (Biker)', name = 'Lose_1st', set = 'GTAO_Biker_Modes_Soundset' },
    { value = 'lose_1st_fm', label = 'Lose 1st (FM Events)', name = 'Lose_1st', set = 'GTAO_FM_Events_Soundset' },
    { value = 'object_collect_remote', label = 'Object Collect Remote', name = 'Object_Collect_Remote', set = 'GTAO_FM_Events_Soundset' },
    { value = 'popup_confirm_success', label = 'Popup Confirm Success', name = 'Popup_Confirm_Success', set = 'GTAO_Exec_SecuroServ_Computer_Sounds' },
}

local DEFAULT_NOTIFY_SOUND_PRESET = NOTIFY_SOUND_CATALOG[1] and NOTIFY_SOUND_CATALOG[1].value or 'mp_idle_kick'

local function catalogToFieldOptions()
    local opts = {}

    for index = 1, #NOTIFY_SOUND_CATALOG do
        local entry = NOTIFY_SOUND_CATALOG[index]
        opts[#opts + 1] = {
            value = entry.value,
            label = entry.label,
            name = entry.name,
            set = entry.set,
        }
    end

    return opts
end

local function normalizeSoundOptions(options)
    local normalized = {}

    if not isDenseArray(options or {}, MAX_OPTIONS) then return nil end

    for _, option in ipairs(options or {}) do
        if type(option) == 'table' then
            local value = option.value
            local name = option.name
            local set = option.set

            if value ~= nil
                and (type(value) == 'string' or type(value) == 'number' or type(value) == 'boolean')
                and (type(value) ~= 'number' or isFiniteNumber(value))
                and boundedString(option.label or tostring(value), 128, false)
                and boundedString(name, 128, false)
                and boundedString(set, 128, false)
            then
                normalized[#normalized + 1] = {
                    value = value,
                    label = option.label or tostring(value),
                    name = name,
                    set = set,
                }
            else
                return nil
            end
        else
            return nil
        end
    end

    return normalized
end

-- Built-in player preferences. Every key is per-client KVP under `cortex:<key>`,
-- readable through lib.getSetting and announced through cortex-lib:settingChanged.
-- The four dynamic_* keys keep their historical names so shared appearance
-- (client/presentation.lua) and existing player values carry over unchanged.
local cortexDefaults = {
    uiScale = 100,
    textSize = 'standard',
    dynamic_accent = '#8fcbbf',
    dynamic_opacity = 92,
    dynamic_motion = 'system',
    dynamic_layout = true,
    controlHints = true,
    radialStyle = 'wheel',
    notifyPosition = 'right',
    notifyDuration = 'standard',
    notifyLimit = 5,
    notifyQuiet = false,
    notifySound = true,
    notifySoundPreset = DEFAULT_NOTIFY_SOUND_PRESET,
    promptMarkers = true,
    promptScale = 'standard',
    targetScale = 'standard',
    invertScroll = false,
    showPercent = true,
    progressPosition = 'auto',
    progressStyle = 'auto',
    progressSize = 'standard',
    volumetricLights = false,
}

local SECTION_INTERFACE = 'Interface'
local SECTION_NOTIFICATIONS = 'Notifications'
local SECTION_PROMPTS = 'Prompts'
local SECTION_PROGRESS = 'Progress'
local SECTION_GRAPHICS = 'Graphics'

local cortexFields = {
    {
        key = 'uiScale', section = SECTION_INTERFACE, type = 'slider',
        label = 'Interface size', min = 80, max = 130, step = 5, suffix = '%',
        description = 'Scales every Cortex menu, dialog, notification, radial menu, progress bar and interaction prompt, from 80% to 130%. Text, spacing and icons grow together. The HUD has its own size setting.',
    },
    {
        key = 'textSize', section = SECTION_INTERFACE, type = 'select', label = 'Text size',
        description = 'Large makes body text about 14% bigger in Cortex menus, dialogs, notifications, the radial menu and on-screen text prompts. Panels and icons keep their size. Use Interface size to scale everything.',
        options = { { value = 'standard', label = 'Standard' }, { value = 'large', label = 'Large' } },
    },
    {
        key = 'dynamic_accent', section = SECTION_INTERFACE, type = 'color', label = 'Shared accent', custom = true,
        description = 'The colour of selected rows, active controls, key caps and tags in every Cortex interface. Pick a swatch or type a hex colour. A colour too dark to read text on is lightened for you. Chat can pin its own.',
        options = {
            { value = '#8fcbbf', label = 'Mint' }, { value = '#9bbcd3', label = 'Blue' },
            { value = '#bea9de', label = 'Lavender' }, { value = '#d8ba82', label = 'Amber' },
            { value = '#ebe9e6', label = 'Paper' },
        },
    },
    {
        key = 'dynamic_opacity', section = SECTION_INTERFACE, type = 'slider', label = 'Surface opacity',
        min = 65, max = 100, step = 1, suffix = '%',
        description = 'How solid the backing of Cortex menus, dialogs and panels is, from 65% to 100%. Lower lets more of the game show through. HUD readouts have no backing and stay the same.',
    },
    {
        key = 'dynamic_motion', section = SECTION_INTERFACE, type = 'select', label = 'Motion',
        description = 'System follows the Windows animation setting. Reduced makes Cortex panels, prompts and notifications appear and move instantly, with no slides or fades. Full always animates, even when Windows asks for less motion.',
        options = {
            { value = 'system', label = 'System' }, { value = 'reduced', label = 'Reduced' },
            { value = 'full', label = 'Full' },
        },
    },
    {
        key = 'dynamic_layout', section = SECTION_INTERFACE, type = 'toggle', label = 'Avoid overlapping overlays',
        description = 'Notifications, interaction prompts, text prompts and the Rewind display step aside so they do not cover chat, the HUD, the minimap or each other. Off leaves each one where its script puts it, even if they overlap.',
    },
    {
        key = 'controlHints', section = SECTION_INTERFACE, type = 'toggle', label = 'Control hints',
        description = 'Shows the row of key hints under menus, the radial menu, Settings and progress bars. Off hides them for a cleaner screen. Interaction prompts and any hint that is the only way to know what to press always stay.',
    },
    {
        key = 'radialStyle', section = SECTION_INTERFACE, type = 'select', label = 'Radial menu style',
        description = 'Wheel places actions on a ring of icons around the centre. Fan lists them as named rows fanned out to the right, and the row you point at shows its description. Both work with the mouse or the arrow keys.',
        options = { { value = 'wheel', label = 'Wheel' }, { value = 'fan', label = 'Fan' } },
    },
    {
        key = 'notifyPosition', section = SECTION_NOTIFICATIONS, type = 'select', label = 'Position',
        description = 'Where notifications stack: the middle, top or bottom of the screen, on the left, right or centre. A script that sends a notification to a set spot still puts it there.',
        options = {
            { value = 'right', label = 'Middle right' },
            { value = 'left', label = 'Middle left' },
            { value = 'top-right', label = 'Top right' },
            { value = 'top-left', label = 'Top left' },
            { value = 'top', label = 'Top centre' },
            { value = 'bottom-right', label = 'Bottom right' },
            { value = 'bottom-left', label = 'Bottom left' },
            { value = 'bottom', label = 'Bottom centre' },
        },
    },
    {
        key = 'notifyDuration', section = SECTION_NOTIFICATIONS, type = 'select', label = 'Display time',
        description = 'How long each notification stays before it leaves. Short cuts the time its script asked for to three quarters, Long makes it one and a half times. Notices that wait for you stay until you deal with them.',
        options = {
            { value = 'short', label = 'Short' }, { value = 'standard', label = 'Standard' },
            { value = 'long', label = 'Long' },
        },
    },
    {
        key = 'notifyLimit', section = SECTION_NOTIFICATIONS, type = 'select', label = 'Visible at once',
        description = 'The most notifications on screen at once. When a new one arrives past the limit, the oldest leaves early. Notices that wait for you are held instead and counted as held at the top of the stack.',
        options = { { value = 3, label = '3' }, { value = 5, label = '5' }, { value = 8, label = '8' } },
    },
    {
        key = 'notifyQuiet', section = SECTION_NOTIFICATIONS, type = 'toggle', label = 'Quiet notifications',
        description = 'Only warnings, errors and notices that need you pop up. Everything else skips the screen and goes straight to recent notices, which you can read again with the Look key.',
    },
    {
        key = 'notifySound', section = SECTION_NOTIFICATIONS, type = 'toggle', label = 'Sound',
        description = 'Plays a short sound when a notification pops up. Only you hear it. Off silences every Cortex notification, including ones whose script picks its own sound.',
    },
    {
        key = 'notifySoundPreset', section = SECTION_NOTIFICATIONS, type = 'soundList', label = 'Sound preset',
        description = 'The sound for notifications that do not bring their own. Choosing one plays it so you can hear it first. A script that sets a specific sound keeps it.',
        options = catalogToFieldOptions(),
        showWhen = { notifySound = true },
    },
    {
        key = 'promptMarkers', section = SECTION_PROMPTS, type = 'toggle', label = 'Distant interaction markers',
        description = 'Shows a small marker over things you can interact with while you are still too far away to use them, so you can spot them from a distance. The full prompt takes its place once you are in range.',
    },
    {
        key = 'promptScale', section = SECTION_PROMPTS, type = 'select', label = 'Prompt size',
        description = 'Size of interaction prompts in the world and key prompts on screen. Small is 88% and Large is 116% of Standard, on top of Interface size.',
        options = {
            { value = 'small', label = 'Small' }, { value = 'standard', label = 'Standard' },
            { value = 'large', label = 'Large' },
        },
    },
    {
        key = 'targetScale', section = SECTION_PROMPTS, type = 'select', label = 'Target menu size',
        description = 'Size of the list shown when you hold the target key and look at something. Small is 82% and Large is 120% of Normal, on top of Interface size.',
        options = {
            { value = 'small', label = 'Small' }, { value = 'standard', label = 'Normal' },
            { value = 'large', label = 'Large' },
        },
    },
    {
        key = 'invertScroll', section = SECTION_PROMPTS, type = 'toggle', label = 'Invert list scroll',
        description = 'When several prompts stack on one spot, the mouse wheel picks between them, as it does in the target menu. On flips the direction, so scrolling down moves up the list.',
    },
    {
        key = 'showPercent', section = SECTION_PROGRESS, type = 'toggle', label = 'Show percentage',
        description = 'Shows how far along an action is as a number, like 45%, next to progress bars and circles. Off leaves just the bar or circle filling up.',
    },
    {
        key = 'progressPosition', section = SECTION_PROGRESS, type = 'select', label = 'Position',
        description = 'Moves every progress bar and circle to the bottom, middle or top of the screen. Set by script uses the spot each script chose, or the bottom when it chose none.',
        options = {
            { value = 'auto', label = 'Set by script' }, { value = 'bottom', label = 'Bottom' },
            { value = 'middle', label = 'Middle' }, { value = 'top', label = 'Top' },
        },
    },
    {
        key = 'progressStyle', section = SECTION_PROGRESS, type = 'select', label = 'Style',
        description = 'Bar shows every action as a horizontal bar filling up, Circle as a ring filling up. Set by script uses whichever one each script chose.',
        options = {
            { value = 'auto', label = 'Set by script' }, { value = 'bar', label = 'Bar' },
            { value = 'circle', label = 'Circle' },
        },
    },
    {
        key = 'progressSize', section = SECTION_PROGRESS, type = 'select', label = 'Size',
        description = 'Scales every progress bar and circle. Small is 85% and Large is 120% of Standard, on top of Interface size.',
        options = {
            { value = 'small', label = 'Small' }, { value = 'standard', label = 'Standard' },
            { value = 'large', label = 'Large' },
        },
    },
    {
        key = 'volumetricLights', section = SECTION_GRAPHICS, type = 'toggle', label = 'Volumetric lights',
        description = 'Flashlights, Arges vehicle spotlights and drone spotlights draw a visible beam of light at night and indoors. '
            .. 'Only your screen changes. It costs frame rate, more with several lights in view, '
            .. 'and how much depends on your PC, so try it and see.',
    },
}

local MAX_ACCENT_SWATCHES = 8
local ACCENT_HEX_PATTERN = '^#%x%x%x%x%x%x$'

local function applyServerAccents()
    local field
    for index = 1, #cortexFields do
        if cortexFields[index].key == 'dynamic_accent' then field = cortexFields[index] break end
    end
    if not field then return end

    local merged, seen = {}, {}
    local function add(value, label)
        value = value:lower()
        if seen[value] or #merged >= MAX_ACCENT_SWATCHES then return end
        seen[value] = true
        merged[#merged + 1] = { value = value, label = label }
    end

    for entry in GetConvar('cortex_lib_accents', ''):gmatch('[^;]+') do
        local label, hex = entry:match('^%s*(.-)%s*=%s*(#%x%x%x%x%x%x)%s*$')
        if label and label ~= '' and #label <= 24 and not label:find('%c') then add(hex, label) end
    end
    local default = GetConvar(SERVER_DEFAULT_CONVAR:format(CORTEX_TAB_ID, 'dynamic_accent'),
        GetConvar('cortex_lib_accent_default', '')):lower()
    local hasDefault = default:match(ACCENT_HEX_PATTERN) ~= nil
    if #merged == 0 and not hasDefault then return end
    if hasDefault and not seen[default] then
        local known = false
        for _, option in ipairs(field.options) do
            if option.value:lower() == default then known = true break end
        end
        if not known then add(default, 'Server') end
    end
    for _, option in ipairs(field.options) do add(option.value, option.label) end
    field.options = merged
    if hasDefault then cortexDefaults.dynamic_accent = default end
end

applyServerAccents()

local radialStyleDefault = GetConvar('cortex_lib_radial_style', '')
if radialStyleDefault == 'wheel' or radialStyleDefault == 'fan' then cortexDefaults.radialStyle = radialStyleDefault end

-- Enum values stay readable through lib.getSetting; the NUI receives multipliers.
local NOTIFY_DURATION_SCALE = { short = 0.75, standard = 1.0, long = 1.5 }
local PREF_KEYS = {
    uiScale = true, textSize = true, notifyDuration = true, notifyLimit = true, showPercent = true,
    promptMarkers = true, promptScale = true, targetScale = true, controlHints = true, invertScroll = true, radialStyle = true,
    progressPosition = true, progressStyle = true, progressSize = true,
}
local PROGRESS_POSITIONS = { bottom = true, middle = true, top = true }
local PROGRESS_STYLES = { bar = true, circle = true }
local PROGRESS_SIZES = { small = true, large = true }

-- The retired "Dynamic UI" tab stored under its own registry prefix. Its four
-- kept settings move to the Cortex namespace once; its per-resource
-- "independent appearance" switches no longer exist and are removed.
local LEGACY_DYNAMIC_PREFIX = SETTINGS_PREFIX .. 'cortex-dynamic:'
local NOTIFY_POSITION_MIGRATION_KEY = SETTINGS_PREFIX .. 'migrated:notifyPositionRight'
local MIGRATED_DYNAMIC_KEYS = { 'dynamic_accent', 'dynamic_opacity', 'dynamic_motion', 'dynamic_layout' }
local RETIRED_DYNAMIC_KEYS = {
    'cortex-lib', 'cortex-chat', 'cortex-hud', 'cortex-polcam', 'cortex-rewind', 'cortex-admin',
    'cortex-emotemenu', 'cortex_mdtsv', 'cortex_soundtool', 'cortex-death', 'gsd-arges', 'opticom',
}

local cortexSettings = {}

local function shallowCopy(tbl)
    local out = {}

    for key, value in pairs(tbl or {}) do
        out[key] = value
    end

    return out
end

local function hasArrayEntries(tbl)
    return type(tbl) == 'table' and next(tbl) ~= nil
end

local function normalizeStoragePrefix(tabId, candidate)
    if candidate == nil then return SETTINGS_PREFIX .. tabId .. ':' end
    if not boundedString(candidate, 96, false)
        or not candidate:match('^[%w_:%-%.]+:$')
    then
        return nil
    end
    return candidate
end

local function decodeStoredValue(stored, defaultValue)
    if stored == nil then return defaultValue end

    if type(defaultValue) == 'boolean' then
        if stored == 'true' then return true end
        if stored == 'false' then return false end
        return defaultValue
    end
    if type(defaultValue) == 'number' then
        local decoded = tonumber(stored)
        return isFiniteNumber(decoded) and decoded or defaultValue
    end
    if type(defaultValue) == 'string' and not boundedString(stored, 4096, true) then return defaultValue end
    return stored
end

local function readStoredValue(key)
    local ok, value = pcall(GetResourceKvpString, key)
    if not ok then return false, nil end
    return true, value
end

local function serializeStoredValue(value)
    if type(value) == 'boolean' then return value and 'true' or 'false' end
    return tostring(value)
end

local function writeStoredValue(prefix, key, value)
    local ok, err = pcall(SetResourceKvp, prefix .. key, serializeStoredValue(value))
    return ok, err
end

local function loadStoredValue(prefix, key, defaultValue, migrateLegacy)
    local readOk, stored = readStoredValue(prefix .. key)
    if not readOk then return defaultValue end

    if stored == nil and migrateLegacy and prefix ~= SETTINGS_PREFIX then
        local legacyOk
        legacyOk, stored = readStoredValue(SETTINGS_PREFIX .. key)
        if legacyOk and stored ~= nil then
            writeStoredValue(prefix, key, decodeStoredValue(stored, defaultValue))
        end
    end

    return decodeStoredValue(stored, defaultValue)
end

local function saveStoredValue(prefix, key, value)
    return writeStoredValue(prefix, key, value)
end

local function saveTabStoredValue(tab, key, value)
    return saveStoredValue(tab.kvpPrefix, key, value)
end

local function migrateRetiredDynamicTab()
    for index = 1, #MIGRATED_DYNAMIC_KEYS do
        local key = MIGRATED_DYNAMIC_KEYS[index]
        local legacyOk, legacy = readStoredValue(LEGACY_DYNAMIC_PREFIX .. key)
        if legacyOk and legacy ~= nil then
            local currentOk, current = readStoredValue(SETTINGS_PREFIX .. key)
            local moved = currentOk and current ~= nil
            if currentOk and current == nil then
                -- Copy the raw string; reloadCortexSettings validates it against the field.
                moved = pcall(SetResourceKvp, SETTINGS_PREFIX .. key, legacy)
            end
            if moved and type(DeleteResourceKvp) == 'function' then
                pcall(DeleteResourceKvp, LEGACY_DYNAMIC_PREFIX .. key)
            end
        end
    end
    if type(DeleteResourceKvp) ~= 'function' then return end
    for index = 1, #RETIRED_DYNAMIC_KEYS do
        local storageKey = LEGACY_DYNAMIC_PREFIX .. 'dynamic_independent_' .. RETIRED_DYNAMIC_KEYS[index]
        local ok, value = readStoredValue(storageKey)
        if ok and value ~= nil then pcall(DeleteResourceKvp, storageKey) end
    end
end

local function migrateNotifyPositionDefault()
    local flagOk, flag = readStoredValue(NOTIFY_POSITION_MIGRATION_KEY)
    if not flagOk or flag ~= nil then return end
    local storedOk, stored = readStoredValue(SETTINGS_PREFIX .. 'notifyPosition')
    if not storedOk then return end
    if stored == 'top-right' then
        if type(DeleteResourceKvp) ~= 'function' then return end
        if not pcall(DeleteResourceKvp, SETTINGS_PREFIX .. 'notifyPosition') then return end
    end
    pcall(SetResourceKvp, NOTIFY_POSITION_MIGRATION_KEY, 'true')
end

local function ensureRegisteredOrder(tabId)
    for index = 1, #registeredOrder do
        if registeredOrder[index] == tabId then
            return
        end
    end

    registeredOrder[#registeredOrder + 1] = tabId
end

local function rebuildSettingIndex()
    settingIndex = {}

    for index = 1, #registeredOrder do
        local tabId = registeredOrder[index]
        local tab = registeredTabs[tabId]
        if tab then
            for key in pairs(tab.defaults or {}) do
                if settingIndex[key] == nil then
                    settingIndex[key] = tabId
                elseif settingIndex[key] ~= tabId then
                    settingIndex[key] = false
                end
            end
        end
    end
end

local function unregisterTab(tabId)
    local tab = registeredTabs[tabId]

    if not tab then
        return
    end

    registeredTabs[tabId] = nil

    for index = #registeredOrder, 1, -1 do
        if registeredOrder[index] == tabId then
            table.remove(registeredOrder, index)
            break
        end
    end
    rebuildSettingIndex()
end

local function resourceHasRegisteredTab(resourceName)
    for _, tab in pairs(registeredTabs) do
        if tab and tab.resource == resourceName then
            return true
        end
    end

    return false
end

-- A colour field marked `custom` also takes any #rrggbb value, stored lowercase.
local function customColor(field, value)
    if not field or field.type ~= 'color' or field.custom ~= true or type(value) ~= 'string' then return nil end
    return value:match('^#%x%x%x%x%x%x$') and value:lower() or nil
end

local function normalizeFieldType(fieldType)
    if fieldType == 'checkbox' then
        return 'toggle'
    end

    if fieldType == 'action' then
        return 'buttons'
    end

    return fieldType
end

local function normalizeOptions(options)
    local normalized = {}

    if not isDenseArray(options or {}, MAX_OPTIONS) then return nil end

    for _, option in ipairs(options or {}) do
        if type(option) == 'table' then
            local value = option.value
            local label = option.label

            if value ~= nil
                and (type(value) == 'string' or type(value) == 'number' or type(value) == 'boolean')
                and (type(value) ~= 'number' or isFiniteNumber(value))
                and boundedString(label or tostring(value), 128, true)
            then
                normalized[#normalized + 1] = {
                    value = value,
                    label = label or tostring(value)
                }
            else
                return nil
            end
        else
            return nil
        end
    end

    return normalized
end

local function normalizeButtons(setting)
    local buttons = {}
    local source = setting.buttons or setting.actions or {}

    if not isDenseArray(source, MAX_OPTIONS) then return nil end

    for _, button in ipairs(source) do
        if type(button) == 'table' then
            local value = button.value
            if value == nil then value = button.action end
            if value == nil then value = button.key end

            if value ~= nil
                and (type(value) == 'string' or type(value) == 'number' or type(value) == 'boolean')
                and (type(value) ~= 'number' or isFiniteNumber(value))
                and boundedString(tostring(value), 128, false)
                and boundedString(button.label or tostring(value), 128, false)
            then
                buttons[#buttons + 1] = {
                    value = value,
                    label = button.label or tostring(value)
                }
            else
                return nil
            end
        else
            return nil
        end
    end

    return buttons
end

local VALID_INPUT_TYPES = {
    text = true,
    number = true,
    email = true,
    password = true,
    search = true,
    url = true,
}

local function sanitizeModernField(field)
    local fieldType = normalizeFieldType(field.type)
    local label = field.label or field.key
    if not safeObjectKey(field.key, 128)
        or not boundedString(label, 128, false)
        or not boundedString(fieldType, 32, false)
        or (field.description ~= nil and not boundedString(field.description, 512, true))
        or (field.section ~= nil and not boundedString(field.section, 128, true))
        or (field.category ~= nil and not boundedString(field.category, 32, false))
        or (field.advanced ~= nil and type(field.advanced) ~= 'boolean')
        or (field.custom ~= nil and type(field.custom) ~= 'boolean')
    then
        return nil
    end

    local normalized = {
        key = field.key,
        label = label,
        description = field.description,
        type = fieldType,
        section = field.section,
        category = field.category and field.category:lower() or nil,
        advanced = field.advanced == true,
        custom = fieldType == 'color' and field.custom == true or nil,
    }

    if field.showWhen ~= nil then
        if type(field.showWhen) ~= 'table' then return nil end
        normalized.showWhen = {}
        local count = 0
        for key, value in pairs(field.showWhen) do
            count = count + 1
            if count > 8 or not safeObjectKey(key, 128)
                or not (type(value) == 'boolean'
                    or (type(value) == 'string' and boundedString(value, 128, true))
                    or (type(value) == 'number' and isFiniteNumber(value)))
            then return nil end
            normalized.showWhen[key] = value
        end
        if count == 0 then return nil end
    end

    if fieldType == 'select' or fieldType == 'color' then
        normalized.options = normalizeOptions(field.options)
        if not normalized.options then return nil end
    elseif fieldType == 'soundList' then
        normalized.options = normalizeSoundOptions(field.options)
        if not normalized.options then return nil end
    elseif fieldType == 'slider' then
        local minValue = tonumber(field.min)
        local maxValue = tonumber(field.max)
        local step = field.step == nil and 1 or tonumber(field.step)
        if not isFiniteNumber(minValue) or not isFiniteNumber(maxValue) or not isFiniteNumber(step)
            or minValue > maxValue or step <= 0
            or (field.suffix ~= nil and not boundedString(field.suffix, 24, true))
        then
            return nil
        end
        normalized.min = minValue
        normalized.max = maxValue
        normalized.step = step
        normalized.suffix = field.suffix
    elseif fieldType == 'buttons' then
        normalized.buttons = normalizeButtons(field)
        if not normalized.buttons then return nil end
    elseif fieldType == 'text' or fieldType == 'input' then
        if (field.placeholder ~= nil and not boundedString(field.placeholder, 256, true))
            or (field.maxLength ~= nil and (type(field.maxLength) ~= 'number'
                or math.tointeger(field.maxLength) == nil or field.maxLength < 1 or field.maxLength > 4096))
            or (field.inputType ~= nil and not VALID_INPUT_TYPES[field.inputType])
        then
            return nil
        end
        normalized.placeholder = field.placeholder
        normalized.maxLength = field.maxLength
        normalized.inputType = field.inputType
    end

    return normalized
end

local function normalizeLegacyField(setting, section)
    local fieldType = normalizeFieldType(setting.type)
    local field = {
        key = setting.key,
        label = setting.label or setting.key,
        description = setting.description,
        type = fieldType,
        section = section,
        category = type(setting.category) == 'string' and #setting.category <= 32 and setting.category ~= '' and setting.category or nil,
        hidden = setting.hidden == true,
        advanced = setting.advanced,
        showWhen = setting.showWhen,
    }

    if fieldType == 'select' or fieldType == 'color' then
        field.options = normalizeOptions(setting.options)
    elseif fieldType == 'soundList' then
        field.options = normalizeSoundOptions(setting.options)
    elseif fieldType == 'slider' then
        field.min = setting.min
        field.max = setting.max
        field.step = setting.step
        field.suffix = setting.suffix
    elseif fieldType == 'buttons' then
        field.buttons = normalizeButtons(setting)
    elseif fieldType == 'text' or fieldType == 'input' then
        if setting.placeholder ~= nil then field.placeholder = setting.placeholder end
        if setting.maxLength ~= nil then field.maxLength = setting.maxLength end
        if setting.inputType ~= nil then field.inputType = setting.inputType end
    end

    return sanitizeModernField(field)
end

local function buildLegacyTab(scriptId, definition, kvpPrefix)
    local fields = {}
    local defaults = {}
    local used = {}
    local settingsByKey = {}

    for _, setting in ipairs(definition.settings or {}) do
        if setting.key then
            settingsByKey[setting.key] = setting
        end
    end

    for _, section in ipairs(definition.sections or {}) do
        for _, key in ipairs(section.keys or {}) do
            local setting = settingsByKey[key]

            if setting and not used[key] then
                defaults[key] = setting.default
                if setting.hidden ~= true then
                    local normalized = normalizeLegacyField(setting, section.label)
                    if not normalized then return nil end
                    fields[#fields + 1] = normalized
                end
                used[key] = true
            end
        end
    end

    for _, setting in ipairs(definition.settings or {}) do
        local key = setting.key

        if key and not used[key] then
            defaults[key] = setting.default
            if setting.hidden ~= true then
                local normalized = normalizeLegacyField(setting, setting.section)
                if not normalized then return nil end
                fields[#fields + 1] = normalized
            end
            used[key] = true
        end
    end

    return {
        id = scriptId,
        label = definition.label or scriptId,
        icon = definition.icon,
        group = resolveTabGroup(scriptId, definition.group),
        kvpPrefix = kvpPrefix,
        fields = fields,
        defaults = defaults,
        values = {},
    }
end

local function buildModernTab(tabId, label, icon, kvpPrefix, fields, defaults, group)
    local normalizedFields = {}
    local normalizedDefaults = shallowCopy(defaults)

    for _, field in ipairs(fields or {}) do
        if not safeObjectKey(field.key, 128) then return nil end

        if field.hidden == true then
            if normalizedDefaults[field.key] == nil and field.default ~= nil then
                normalizedDefaults[field.key] = field.default
            end
            goto continue
        end

        local normalized = sanitizeModernField(field)
        if not normalized then return nil end

        normalizedFields[#normalizedFields + 1] = normalized

        if normalizedDefaults[field.key] == nil and field.default ~= nil then
            normalizedDefaults[field.key] = field.default
        end

        ::continue::
    end

    return {
        id = tabId,
        label = label or tabId,
        icon = icon,
        group = resolveTabGroup(tabId, group),
        kvpPrefix = kvpPrefix,
        fields = normalizedFields,
        defaults = normalizedDefaults,
        values = {},
    }
end

local function validateLegacyDefinition(definition)
    if type(definition) ~= 'table'
        or not isDenseArray(definition.settings or {}, MAX_SETTINGS_PER_TAB)
        or not isDenseArray(definition.sections or {}, MAX_FIELDS)
    then
        return false
    end

    local seen = {}
    for index = 1, #(definition.settings or {}) do
        local setting = definition.settings[index]
        if type(setting) ~= 'table' or not safeObjectKey(setting.key, 128) or seen[setting.key] then return false end
        seen[setting.key] = true
    end

    for index = 1, #(definition.sections or {}) do
        local section = definition.sections[index]
        if type(section) ~= 'table'
            or (section.label ~= nil and not boundedString(section.label, 128, true))
            or not isDenseArray(section.keys or {}, MAX_SETTINGS_PER_TAB)
        then
            return false
        end
        for keyIndex = 1, #(section.keys or {}) do
            if not safeObjectKey(section.keys[keyIndex], 128) then return false end
        end
    end
    return true
end

local VALID_FIELD_TYPES = {
    toggle = true,
    select = true,
    color = true,
    soundList = true,
    slider = true,
    buttons = true,
    text = true,
    input = true,
}

local function fieldAcceptsValue(field, value)
    if field.type == 'toggle' then return type(value) == 'boolean' end
    if field.type == 'slider' then
        return isFiniteNumber(value) and value >= field.min and value <= field.max
    end
    if field.type == 'select' or field.type == 'color' or field.type == 'soundList' then
        if customColor(field, value) then return true end
        for index = 1, #(field.options or {}) do
            local optionValue = field.options[index].value
            if type(optionValue) == type(value) and optionValue == value then return true end
        end
        return false
    end
    if field.type == 'text' or field.type == 'input' then
        local maxLength = field.maxLength or 256
        return boundedString(value, maxLength, true)
    end
    return field.type == 'buttons' and value == nil
end

local function findCortexField(key)
    for index = 1, #cortexFields do
        if cortexFields[index].key == key then return cortexFields[index] end
    end
    return nil
end

local SERVER_BOOLEANS = { ['true'] = true, ['1'] = true, on = true, ['false'] = false, ['0'] = false, off = false }

local function parseServerDefault(field, raw)
    if field.type == 'toggle' then return SERVER_BOOLEANS[raw:lower()] end
    if field.type == 'slider' then return tonumber(raw) end
    if field.type == 'select' or field.type == 'color' or field.type == 'soundList' then
        for _, option in ipairs(field.options or {}) do
            local value = option.value
            if tostring(value) == raw or (type(value) == 'number' and tonumber(raw) == value) then return value end
        end
        return customColor(field, raw)
    end
    if field.type == 'text' or field.type == 'input' then return raw end
    return nil
end

local warnedServerDefaults = {}
local function applyServerDefaults(tabId, fields, defaults)
    local applied = {}
    for index = 1, #fields do
        local field = fields[index]
        local convar = SERVER_DEFAULT_CONVAR:format(tabId, field.key)
        local raw = field.type ~= 'buttons' and GetConvar(convar, '') or ''
        if raw ~= '' then
            local value = parseServerDefault(field, raw)
            if value ~= nil and fieldAcceptsValue(field, value) then
                defaults[field.key] = value
                applied[field.key] = true
            elseif not warnedServerDefaults[convar] then
                warnedServerDefaults[convar] = true
                print(('^3[cortex-lib]^7 %s "%s" is not a valid value for %s; using the script default.'):format(
                    convar, raw, field.label or field.key))
            end
        end
    end
    return applied
end

local cortexServerDefaults = applyServerDefaults(CORTEX_TAB_ID, cortexFields, cortexDefaults)

-- Stored values are untrusted: an edited or stale KVP falls back to the default.
local function reloadCortexSettings()
    for key, defaultValue in pairs(cortexDefaults) do
        local value = loadStoredValue(SETTINGS_PREFIX, key, defaultValue, false)
        local field = findCortexField(key)
        if field and not fieldAcceptsValue(field, value) then value = defaultValue end
        cortexSettings[key] = value
    end
end

local function validateTab(tab)
    if type(tab) ~= 'table'
        or not safeObjectKey(tab.id, 64)
        or tab.id == CORTEX_TAB_ID
        or not boundedString(tab.label, 128, false)
        or (tab.icon ~= nil and not boundedString(tab.icon, 64, true))
        or (tab.group ~= nil and not boundedString(tab.group, MAX_GROUP_LENGTH, false))
        or not boundedString(tab.kvpPrefix, 96, false)
        or not isDenseArray(tab.fields, MAX_FIELDS)
        or type(tab.defaults) ~= 'table'
    then
        return false, 'invalid_tab'
    end

    local defaultCount = 0
    for key, value in pairs(tab.defaults) do
        defaultCount = defaultCount + 1
        if defaultCount > MAX_SETTINGS_PER_TAB
            or not safeObjectKey(key, 128)
            or (type(value) == 'number' and not isFiniteNumber(value))
            or (type(value) == 'string' and not boundedString(value, 4096, true))
            or (type(value) ~= 'nil' and type(value) ~= 'boolean' and type(value) ~= 'number' and type(value) ~= 'string')
        then
            return false, 'invalid_defaults'
        end
    end

    local keys = {}
    for index = 1, #tab.fields do
        local field = tab.fields[index]
        if type(field) ~= 'table'
            or not safeObjectKey(field.key, 128)
            or keys[field.key]
            or not boundedString(field.label or field.key, 128, false)
            or not VALID_FIELD_TYPES[field.type]
            or (field.description ~= nil and not boundedString(field.description, 512, true))
        then
            return false, 'invalid_fields'
        end

        keys[field.key] = true
        if (field.type == 'select' or field.type == 'color' or field.type == 'soundList')
            and not isDenseArray(field.options or {}, MAX_OPTIONS)
        then
            return false, 'invalid_options'
        end
        if field.type == 'buttons' and not isDenseArray(field.buttons or {}, MAX_OPTIONS) then
            return false, 'invalid_buttons'
        end
        if field.type == 'select' or field.type == 'color' or field.type == 'soundList' then
            for optionIndex = 1, #field.options do
                local option = field.options[optionIndex]
                if type(option) ~= 'table' or option.value == nil
                    or (type(option.value) ~= 'string' and type(option.value) ~= 'number' and type(option.value) ~= 'boolean')
                    or (type(option.value) == 'number' and not isFiniteNumber(option.value))
                    or not boundedString(option.label or tostring(option.value), 128, true)
                then
                    return false, 'invalid_options'
                end
            end
        end
        if field.type == 'buttons' then
            for buttonIndex = 1, #field.buttons do
                local button = field.buttons[buttonIndex]
                if type(button) ~= 'table' or button.value == nil
                    or not boundedString(tostring(button.value), 128, false)
                    or not boundedString(button.label or tostring(button.value), 128, false)
                then
                    return false, 'invalid_buttons'
                end
            end
        end
        if field.type == 'slider' then
            local minValue = tonumber(field.min)
            local maxValue = tonumber(field.max)
            local step = field.step == nil and 1 or tonumber(field.step)
            if not isFiniteNumber(minValue) or not isFiniteNumber(maxValue) or not isFiniteNumber(step)
                or minValue > maxValue or step <= 0
            then
                return false, 'invalid_slider'
            end
            field.min, field.max, field.step = minValue, maxValue, step
        end
        if field.type ~= 'buttons' then
            local defaultValue = tab.defaults[field.key]
            if defaultValue == nil then return false, 'missing_default' end
            if not fieldAcceptsValue(field, defaultValue) then return false, 'invalid_default' end
        end
    end

    return true
end

local function validateTabStorageKeys(tab)
    for key in pairs(tab.defaults) do
        local storageKey = tab.kvpPrefix .. key

        for cortexKey in pairs(cortexDefaults) do
            if storageKey == SETTINGS_PREFIX .. cortexKey then
                return false, 'reserved_storage_key'
            end
        end

        for existingId, existing in pairs(registeredTabs) do
            if existingId ~= tab.id and existing then
                for existingKey in pairs(existing.defaults or {}) do
                    if storageKey == existing.kvpPrefix .. existingKey then
                        return false, 'storage_key_collision'
                    end
                end
            end
        end
    end

    return true
end

local function canMigrateLegacyValue(tab, key)
    if cortexDefaults[key] ~= nil then return false end

    for existingId, existing in pairs(registeredTabs) do
        if existingId ~= tab.id and existing and existing.defaults and existing.defaults[key] ~= nil then
            return false
        end
    end
    return true
end

-- Stored values are untrusted, as for the Cortex tab: a stale or edited KVP (an option the tab no
-- longer offers, a slider value outside a narrowed range) falls back to the default. Otherwise the
-- NUI sends it back with every Save and the whole batch is rejected, so nothing can be saved.
local CHECKED_FIELD_TYPES = { toggle = true, slider = true, select = true, color = true, soundList = true,
    text = true, input = true }
local function tabFieldAccepts(field, value)
    if not field or not CHECKED_FIELD_TYPES[field.type] then return true end
    if field.type == 'slider' then
        local minValue, maxValue = tonumber(field.min), tonumber(field.max)
        return isFiniteNumber(value) and (not minValue or value >= minValue) and (not maxValue or value <= maxValue)
    end
    return fieldAcceptsValue(field, value)
end

local function reloadTabValues(tab)
    tab.values = {}

    for key, defaultValue in pairs(tab.defaults or {}) do
        local value = loadStoredValue(
            tab.kvpPrefix,
            key,
            defaultValue,
            canMigrateLegacyValue(tab, key)
        )
        local field = nil
        for index = 1, #(tab.fields or {}) do
            if tab.fields[index].key == key then field = tab.fields[index]; break end
        end
        if not tabFieldAccepts(field, value) then value = defaultValue end
        tab.values[key] = value
    end
end

local function registerTab(tab, resourceName)
    local valid, err = validateTab(tab)
    if not valid then return false, err end

    valid, err = validateTabStorageKeys(tab)
    if not valid then return false, err end

    local owner = resourceName or tab.resource or tab.id
    local existing = registeredTabs[tab.id]
    if existing and existing.resource ~= owner then return false, 'owned_by_other_resource' end
    if not existing and #registeredOrder >= MAX_TABS then return false, 'capacity_exceeded' end
    if settingsOpen then
        local session = settingsSession
        rollbackPreviewValues()
        releaseSettingsFocus()
        SendNUIMessage({ action = 'settingsClose', data = { session = session, reason = 'registry_changed' } })
    end
    if existing then unregisterTab(tab.id) end

    ensureRegisteredOrder(tab.id)
    tab.resource = owner
    tab.serverDefaults = applyServerDefaults(tab.id, tab.fields, tab.defaults)
    reloadTabValues(tab)
    registeredTabs[tab.id] = tab
    rebuildSettingIndex()
    return true
end

local function emitSettingChanged(key, value, tabId)
    TriggerEvent('cortex-lib:settingChanged', key, value, tabId)

    local listeners = settingListeners[key]
    local changedTab = registeredTabs[tabId]
    local changedOwner = tabId == CORTEX_TAB_ID and CURRENT_RESOURCE
        or (changedTab and changedTab.resource)

    -- Built-in Cortex settings are globally readable, but direct callback registrations stay
    -- owner-scoped just like consumer tabs. The public settingChanged event remains observable.
    if listeners and changedOwner then
        for index = 1, #listeners do
            local listener = listeners[index]
            if listener.owner == changedOwner then
                pcall(listener.callback, value, key, tabId)
            end
        end
    end
end

local function emitTabChanged(tabId, changes)
    if next(changes) == nil then
        return
    end

    TriggerEvent('cortex-lib:settingsChanged', tabId, changes)

    for key, value in pairs(changes) do
        emitSettingChanged(key, value, tabId)
    end
end

local function tryRegisterResourceDefinition(resourceName)
    if not resourceName or resourceName == CURRENT_RESOURCE then
        return
    end

    if GetResourceState(resourceName) ~= 'started' then
        return
    end

    if discoveredResources[resourceName] then
        return
    end

    if resourceHasRegisteredTab(resourceName) then
        discoveredResources[resourceName] = true
        return
    end

    local okDefinition, definition = pcall(function()
        return exports[resourceName]:getSettingsDefinition()
    end)

    if not okDefinition then
        local message = safeErrorText(definition):lower()
        if message:find('no such export', 1, true) or message:find('does not have export', 1, true) then
            discoveredResources[resourceName] = true
        end
        return
    end
    if definition == nil then discoveredResources[resourceName] = true; return end
    if not validateLegacyDefinition(definition) then return end

    local prefix = normalizeStoragePrefix(resourceName, definition.kvpPrefix)
    local tab = prefix and buildLegacyTab(resourceName, definition, prefix) or nil
    local registered = tab and registerTab(tab, resourceName) or false
    if registered then discoveredResources[resourceName] = true end
end

local function refreshDiscoveredSettingsTabs(force)
    if not force and not discoveryDirty then return end
    discoveryDirty = false
    local resourceCount = GetNumResources()

    for index = 0, resourceCount - 1 do
        local resourceName = GetResourceByFindIndex(index)
        tryRegisterResourceDefinition(resourceName)
    end
end

local function buildTabsPayload()
    refreshDiscoveredSettingsTabs(true)
    reloadCortexSettings()

    local tabs = {
        {
            id = CORTEX_TAB_ID,
            label = 'CORTEX',
            group = CORTEX_GROUP,
            fields = cortexFields,
            values = shallowCopy(cortexSettings),
            defaults = shallowCopy(cortexDefaults),
        }
    }

    for index = 1, #registeredOrder do
        local tabId = registeredOrder[index]
        local tab = registeredTabs[tabId]

        if tab then
            reloadTabValues(tab)
            tabs[#tabs + 1] = {
                id = tab.id,
                label = tab.label,
                icon = tab.icon,
                group = tab.group,
                fields = tab.fields,
                values = shallowCopy(tab.values),
                defaults = shallowCopy(tab.defaults),
            }
        end
    end

    return tabs
end

local function getTabState(tabId)
    if tabId == CORTEX_TAB_ID then
        return cortexFields, cortexDefaults, cortexSettings
    end

    local tab = registeredTabs[tabId]
    if not tab then
        return nil, nil, nil
    end

    return tab.fields, tab.defaults, tab.values
end

local function findTabField(fields, key)
    for index = 1, #(fields or {}) do
        local field = fields[index]
        if field and field.key == key then
            return field
        end
    end

    return nil
end

local function normalizeNuiSettingValue(tabId, key, value)
    if not safeObjectKey(tabId, 64) then
        return false, nil
    end

    if not safeObjectKey(key, 128) then
        return false, nil
    end

    local fields, defaults, values = getTabState(tabId)
    if not defaults or not values then
        return false, nil
    end

    local field = findTabField(fields, key)
    local defaultValue = defaults[key]
    local currentValue = values[key]

    if not field and defaultValue == nil and currentValue == nil then
        return false, nil
    end

    local fieldType = field and field.type or nil

    if fieldType == 'toggle' then
        if type(value) ~= 'boolean' then
            return false, nil
        end

        return true, value
    end

    if fieldType == 'slider' then
        if type(value) ~= 'number' or value ~= value or value == math.huge or value == -math.huge then
            return false, nil
        end

        local minValue = tonumber(field.min)
        local maxValue = tonumber(field.max)
        if (minValue and value < minValue) or (maxValue and value > maxValue) then
            return false, nil
        end

        return true, value
    end

    if fieldType == 'select' or fieldType == 'color' or fieldType == 'soundList' then
        if type(value) ~= 'string' and type(value) ~= 'number' and type(value) ~= 'boolean' then
            return false, nil
        end

        for _, option in ipairs(field.options or {}) do
            if option.value ~= nil and type(option.value) == type(value) and option.value == value then
                return true, option.value
            end
        end

        local custom = customColor(field, value)
        if custom then return true, custom end
        return false, nil
    end

    if fieldType == 'text' or fieldType == 'input' then
        if type(value) ~= 'string' or value:find('\0', 1, true) then
            return false, nil
        end

        local maxLength = math.min(4096, math.max(1, tonumber(field.maxLength) or 256))
        if #value > maxLength then
            return false, nil
        end

        return true, value
    end

    local expectedValue = defaultValue
    if expectedValue == nil then
        expectedValue = currentValue
    end

    if expectedValue == nil or type(value) ~= type(expectedValue) then
        return false, nil
    end

    if type(value) == 'number' and (value ~= value or value == math.huge or value == -math.huge) then
        return false, nil
    end

    if type(value) == 'string' and (#value > 4096 or value:find('\0', 1, true)) then
        return false, nil
    end

    if type(value) ~= 'boolean' and type(value) ~= 'number' and type(value) ~= 'string' then
        return false, nil
    end

    return true, value
end

local function buildUiPrefs()
    local scale = tonumber(cortexSettings.uiScale) or cortexDefaults.uiScale
    local limit = math.tointeger(tonumber(cortexSettings.notifyLimit)) or cortexDefaults.notifyLimit
    return {
        scale = math.floor(math.max(80, math.min(130, scale)) + 0.5) / 100,
        textSize = cortexSettings.textSize == 'large' and 'large' or 'standard',
        notifyDuration = NOTIFY_DURATION_SCALE[cortexSettings.notifyDuration] or 1.0,
        notifyLimit = limit,
        showPercent = cortexSettings.showPercent ~= false,
        promptMarkers = cortexSettings.promptMarkers ~= false,
        promptScale = (cortexSettings.promptScale == 'small' or cortexSettings.promptScale == 'large')
            and cortexSettings.promptScale or 'standard',
        targetScale = (cortexSettings.targetScale == 'small' or cortexSettings.targetScale == 'large')
            and cortexSettings.targetScale or 'standard',
        controlHints = cortexSettings.controlHints ~= false,
        invertScroll = cortexSettings.invertScroll == true,
        radialStyle = cortexSettings.radialStyle == 'fan' and 'fan' or 'wheel',
        progressPosition = PROGRESS_POSITIONS[cortexSettings.progressPosition] and cortexSettings.progressPosition or 'auto',
        progressStyle = PROGRESS_STYLES[cortexSettings.progressStyle] and cortexSettings.progressStyle or 'auto',
        progressSize = PROGRESS_SIZES[cortexSettings.progressSize] and cortexSettings.progressSize or 'standard',
    }
end

-- The runtime (preview-inclusive) values drive the shared NUI. Rollback and
-- Save both flow through here, so the NUI always matches lib.getSetting.
local function pushUiPrefs()
    SendNUIMessage({ action = 'cortex:prefs', data = { prefs = buildUiPrefs() } })
end
lib._getUiPrefs = buildUiPrefs

local function notifyCortexRuntimeChanges(changes)
    if changes.notifyPosition then
        SendNUIMessage({
            action = 'notifySetPosition',
            data = { position = changes.notifyPosition }
        })
    end
    for key in pairs(changes) do
        if PREF_KEYS[key] then pushUiPrefs(); break end
    end
end

local function applyRuntimeTabValues(tabId, values)
    if type(values) ~= 'table' then
        return 0
    end

    local _, _, runtimeValues = getTabState(tabId)
    if not runtimeValues then
        return 0
    end

    local changes = {}
    local applied = 0
    local inspected = 0

    for key, value in pairs(values) do
        inspected = inspected + 1
        if inspected > 128 then
            break
        end

        local valid, normalized = normalizeNuiSettingValue(tabId, key, value)
        if valid and runtimeValues[key] ~= normalized then
            runtimeValues[key] = normalized
            changes[key] = normalized
            applied = applied + 1
        end
    end

    if tabId == CORTEX_TAB_ID then
        notifyCortexRuntimeChanges(changes)
    end

    emitTabChanged(tabId, changes)
    return applied
end

local function beginPreviewSession()
    previewSnapshot = {
        [CORTEX_TAB_ID] = shallowCopy(cortexSettings)
    }

    for index = 1, #registeredOrder do
        local tabId = registeredOrder[index]
        local tab = registeredTabs[tabId]
        if tab then
            previewSnapshot[tabId] = shallowCopy(tab.values)
        end
    end
end

local function previewTabValue(tabId, key, value)
    if not settingsOpen or not previewSnapshot then
        return false
    end

    local valid, normalized = normalizeNuiSettingValue(tabId, key, value)
    if not valid then
        return false
    end

    applyRuntimeTabValues(tabId, { [key] = normalized })
    return true
end

rollbackPreviewValues = function()
    local snapshot = previewSnapshot
    previewSnapshot = nil

    if not snapshot then
        return 0
    end

    local restored = 0
    for tabId, values in pairs(snapshot) do
        restored = restored + applyRuntimeTabValues(tabId, values)
    end

    return restored
end

local function findOwnedTabForKey(owner, key)
    for index = 1, #registeredOrder do
        local candidateId = registeredOrder[index]
        local candidate = registeredTabs[candidateId]
        if candidate and candidate.resource == owner and candidate.defaults[key] ~= nil then
            return candidateId, candidate
        end
    end
    return nil, nil
end

local function ensureOwnerDiscovered(owner)
    if owner == CURRENT_RESOURCE or discoveredResources[owner] then return false end
    local now = GetGameTimer()
    local lastProbe = lazyProbedResources[owner]
    if lastProbe and now >= lastProbe and now - lastProbe < LAZY_PROBE_RETRY_MS then return false end
    if GetResourceState(owner) ~= 'started' then return false end
    lazyProbedResources[owner] = now
    tryRegisterResourceDefinition(owner)
    return true
end

local function resolveTabForKey(key)
    local owner = getInvokingOwner()
    local tabId = settingIndex[key]
    if owner == CURRENT_RESOURCE then
        if type(tabId) == 'string' then return tabId, registeredTabs[tabId] end
        if tabId ~= false then return nil, nil end
    end

    local foundId, found = findOwnedTabForKey(owner, key)
    if found or not ensureOwnerDiscovered(owner) then return foundId, found end
    return findOwnedTabForKey(owner, key)
end

-- A consumer tab that declares a key with the same name as a built-in Cortex
-- preference keeps its own value; built-ins answer everyone else.
local function ownsTabKey(key)
    if getInvokingOwner() == CURRENT_RESOURCE then return false end
    local _, tab = resolveTabForKey(key)
    return tab ~= nil
end

local function setTrackedSetting(key, value)
    if not safeObjectKey(key, 128) then return false end

    if cortexDefaults[key] ~= nil and not ownsTabKey(key) then
        local valid, normalized = normalizeNuiSettingValue(CORTEX_TAB_ID, key, value)
        if not valid then return false end

        local stored = saveStoredValue(SETTINGS_PREFIX, key, normalized)
        if not stored then return false end
        cortexSettings[key] = normalized
        notifyCortexRuntimeChanges({ [key] = normalized })
        emitSettingChanged(key, normalized, CORTEX_TAB_ID)
        return true
    end

    local tabId, tab = resolveTabForKey(key)

    if not tab then
        return false
    end

    local valid, normalized = normalizeNuiSettingValue(tabId, key, value)
    if not valid then return false end
    local stored = saveTabStoredValue(tab, key, normalized)
    if not stored then return false end
    tab.values[key] = normalized
    emitTabChanged(tabId, { [key] = normalized })
    return true
end

local function applyTabValues(tabId, values)
    if type(values) ~= 'table' then
        return 0
    end

    local changes = {}
    local applied = 0
    local inspected = 0

    if tabId == CORTEX_TAB_ID then
        for key, value in pairs(values or {}) do
            inspected = inspected + 1
            if inspected > 128 then
                break
            end

            local valid, normalized = normalizeNuiSettingValue(tabId, key, value)
            if valid then
                local changed = cortexSettings[key] ~= normalized
                local stored, writeError = saveStoredValue(SETTINGS_PREFIX, key, normalized)
                if not stored then error(('kvp_write_failed:%s'):format(safeErrorText(writeError))) end
                cortexSettings[key] = normalized
                if changed then
                    changes[key] = normalized
                end
                applied = applied + 1
            end
        end

        notifyCortexRuntimeChanges(changes)

        emitTabChanged(tabId, changes)
        return applied
    end

    local tab = registeredTabs[tabId]

    if not tab then
        return 0
    end

    for key, value in pairs(values or {}) do
        inspected = inspected + 1
        if inspected > 128 then
            break
        end

        local valid, normalized = normalizeNuiSettingValue(tabId, key, value)
        if valid then
            local changed = tab.values[key] ~= normalized
            local stored, writeError = saveTabStoredValue(tab, key, normalized)
            if not stored then error(('kvp_write_failed:%s'):format(safeErrorText(writeError))) end
            tab.values[key] = normalized
            if changed then
                changes[key] = normalized
            end
            applied = applied + 1
        end
    end

    emitTabChanged(tabId, changes)
    return applied
end

local function commitPreviewValues(tabs)
    local committed = 0
    local inspected = 0

    if type(tabs) == 'table' then
        for tabId, values in pairs(tabs) do
            inspected = inspected + 1
            if inspected > 64 then
                break
            end

            if type(tabId) == 'string' and type(values) == 'table' then
                committed = committed + applyTabValues(tabId, values)
            end
        end
    end

    return committed
end

local function capturePersistedValues(tabs)
    local originals = {}
    for tabId, values in next, tabs do
        local prefix
        if tabId == CORTEX_TAB_ID then
            prefix = SETTINGS_PREFIX
        else
            local tab = registeredTabs[tabId]
            prefix = tab and tab.kvpPrefix or nil
        end
        if not prefix then return nil, 'missing_tab' end

        for key in next, values do
            local storageKey = prefix .. key
            if originals[storageKey] == nil then
                local ok, value = readStoredValue(storageKey)
                if not ok then return nil, 'kvp_read_failed' end
                originals[storageKey] = { present = value ~= nil, value = value }
            end
        end
    end
    return originals
end

local function restorePersistedValues(originals)
    local restored = true
    for storageKey, original in next, originals or {} do
        local ok
        if original.present then
            ok = pcall(SetResourceKvp, storageKey, original.value)
        elseif type(DeleteResourceKvp) == 'function' then
            ok = pcall(DeleteResourceKvp, storageKey)
        else
            ok = false
        end
        if not ok then restored = false end
    end
    return restored
end

local function validatePreviewSubmission(tabs)
    if type(tabs) ~= 'table' then return nil end
    local normalizedTabs = {}
    local tabCount = 0

    for tabId, values in next, tabs do
        tabCount = tabCount + 1
        if type(tabId) ~= 'string' or not boundedString(tabId, 64, false)
            or tabCount > MAX_TABS + 1 or type(values) ~= 'table'
        then
            return nil
        end
        local fields, tabDefaults = getTabState(tabId)
        if not fields or not tabDefaults then
            pcall(print, ('^3[cortex-lib]^7 settings save rejected: unknown tab %s'):format(tostring(tabId)))
            return nil
        end

        local normalizedValues = {}
        local valueCount = 0
        for key, value in next, values do
            valueCount = valueCount + 1
            local valid, normalized = normalizeNuiSettingValue(tabId, key, value)
            if valueCount > MAX_SETTINGS_PER_TAB or not valid then
                pcall(print, ('^3[cortex-lib]^7 settings save rejected: %s.%s = %s'):format(
                    tostring(tabId), tostring(key), tostring(value)))
                return nil
            end
            normalizedValues[key] = normalized
        end
        normalizedTabs[tabId] = normalizedValues
    end
    return normalizedTabs
end

local function changedSubmissionValues(tabs)
    local changed = {}
    for tabId, values in next, tabs do
        local baseline = previewSnapshot and previewSnapshot[tabId]
        local _, _, runtimeValues = getTabState(tabId)
        local tabChanges
        for key, value in next, values do
            if not baseline or baseline[key] ~= value or not runtimeValues or runtimeValues[key] ~= value then
                tabChanges = tabChanges or {}
                tabChanges[key] = value
            end
        end
        if tabChanges then changed[tabId] = tabChanges end
    end
    return changed
end

function lib.getSetting(key)
    if cortexDefaults[key] ~= nil and not ownsTabKey(key) then
        return cortexSettings[key]
    end

    local _, tab = resolveTabForKey(key)

    if tab then
        return tab.values[key]
    end

    return nil
end

function lib.getAllSettings()
    local out = shallowCopy(cortexSettings)

    local owner = getInvokingOwner()
    ensureOwnerDiscovered(owner)
    for key, indexedTabId in pairs(settingIndex) do
        local tabId, tab
        if owner == CURRENT_RESOURCE and type(indexedTabId) == 'string' then
            tabId, tab = indexedTabId, registeredTabs[indexedTabId]
        else
            tabId, tab = resolveTabForKey(key)
        end
        if tabId and tab then out[key] = tab.values[key] end
    end

    return out
end

function lib.setSetting(key, value)
    return setTrackedSetting(key, value)
end

function lib.saveSetting(key, value)
    return setTrackedSetting(key, value)
end

function lib.getTabSetting(tabId, key)
    local tab = registeredTabs[tabId]
    if not tab and ensureOwnerDiscovered(getInvokingOwner()) then tab = registeredTabs[tabId] end
    if not tab or (getInvokingOwner() ~= CURRENT_RESOURCE and tab.resource ~= getInvokingOwner()) then
        return nil
    end

    return tab.values[key]
end

function lib.getNotifySoundCatalog()
    local catalog = {}
    for index = 1, #NOTIFY_SOUND_CATALOG do catalog[index] = shallowCopy(NOTIFY_SOUND_CATALOG[index]) end
    return catalog
end

local HOSTED_FIELD_TYPES = {
    toggle = true, slider = true, select = true, color = true, soundList = true, text = true, input = true,
}
local HOSTED_ACTION_CLOSE_MS = 500

local SETTINGS_HOSTS = {}
local SETTINGS_HOST_ORDER = {}
for name in GetConvar('cortex_lib_settings_hosts', 'cortex-pause'):gmatch('[^%s,;]+') do
    if not SETTINGS_HOSTS[name] then SETTINGS_HOST_ORDER[#SETTINGS_HOST_ORDER + 1] = name end
    SETTINGS_HOSTS[name] = true
end

local hostedAction = nil

local function isSettingsHost(owner)
    return type(owner) == 'string' and owner ~= CURRENT_RESOURCE and SETTINGS_HOSTS[owner] == true
end

local function activeSettingsHost()
    for index = 1, #SETTINGS_HOST_ORDER do
        local name = SETTINGS_HOST_ORDER[index]
        if name ~= CURRENT_RESOURCE and GetResourceState(name) == 'started' then return name end
    end
    return nil
end

local function openHostedSettings()
    local host = activeSettingsHost()
    if not host then return nil end
    local called, opened = pcall(function() return exports[host]:openSettings() end)
    if not called or type(opened) ~= 'boolean' then return nil end
    return opened
end

local function isSettingsButton(tabId, fieldKey, action)
    local fields = type(tabId) == 'string' and getTabState(tabId) or nil
    local field = fields and findTabField(fields, fieldKey) or nil
    if not field or field.type ~= 'buttons' then return false end
    local actionType = type(action)
    if actionType ~= 'string' and actionType ~= 'boolean'
        and not (actionType == 'number' and isFiniteNumber(action)) then return false end
    if not boundedString(tostring(action), 128, false) then return false end
    for index = 1, #(field.buttons or {}) do
        local buttonValue = field.buttons[index].value
        if type(buttonValue) == actionType and buttonValue == action then return true end
    end
    return false
end

function lib.getSettingsSchema()
    if not isSettingsHost(GetInvokingResource and GetInvokingResource() or nil) then return nil, 'not_allowed' end
    return buildTabsPayload()
end

function lib.setHostedSetting(tabId, key, value)
    if not isSettingsHost(GetInvokingResource and GetInvokingResource() or nil) then return false, 'not_allowed' end
    if settingsOpen then return false, 'settings_open' end
    if not safeObjectKey(tabId, 64) or not safeObjectKey(key, 128) then return false, 'invalid_key' end
    if tabId ~= CORTEX_TAB_ID and not registeredTabs[tabId] then return false, 'unknown_tab' end
    local fields, _, values = getTabState(tabId)
    local field = findTabField(fields, key)
    if not field or not HOSTED_FIELD_TYPES[field.type] then return false, 'unsupported_field' end
    local valid, normalized = normalizeNuiSettingValue(tabId, key, value)
    if not valid then return false, 'invalid_value' end
    local ok, err = pcall(applyTabValues, tabId, { [key] = normalized })
    if not ok then return false, safeErrorText(err) end
    return true, values[key]
end

function lib.runHostedAction(tabId, key, action)
    local host = GetInvokingResource and GetInvokingResource() or nil
    if not isSettingsHost(host) then return false, 'not_allowed' end
    if settingsOpen then return false, 'settings_open' end
    if not safeObjectKey(tabId, 64) or not safeObjectKey(key, 128) then return false, 'invalid_key' end
    if not isSettingsButton(tabId, key, action) then return false, 'invalid_action' end
    hostedAction = { host = host, untilAt = GetGameTimer() + HOSTED_ACTION_CLOSE_MS }
    TriggerEvent('cortex-lib:settingsAction', tabId, action, key, action)
    return true
end

function lib.onSettingChange(key, callback)
    local mt = type(callback) == 'table' and getmetatable(callback)
    local callable = type(callback) == 'function'
        or type(mt) == 'table' and type(rawget(mt,'__call')) == 'function'
    if not safeObjectKey(key, 128) or not callable then
        return false
    end

    local listeners = settingListeners[key]

    if not listeners then
        listeners = {}
        settingListeners[key] = listeners
    end

    listeners[#listeners + 1] = {
        owner = getInvokingOwner(),
        callback = callback,
    }
    return true
end

function lib.registerSettingsScript(scriptId, definition)
    if not safeObjectKey(scriptId, 64)
        or scriptId == CORTEX_TAB_ID
        or not validateLegacyDefinition(definition)
    then
        return false
    end

    local prefix = normalizeStoragePrefix(scriptId, definition.kvpPrefix)
    if not prefix then return false, 'invalid_kvp_prefix' end
    local tab = buildLegacyTab(scriptId, definition, prefix)
    if not tab then return false, 'invalid_fields' end
    return registerTab(tab, getRegistrationOwner(scriptId))
end

function lib.registerSettings(tabId, tabLabel, kvpPrefix, fields, defaults, options)
    if type(tabLabel) == 'table' and kvpPrefix == nil then
        return lib.registerSettingsScript(tabId, tabLabel)
    end

    local resolvedFields = fields
    local resolvedDefaults = defaults
    local resolvedOptions = options
    local resolvedIcon = nil
    local resolvedPrefix = nil

    if type(kvpPrefix) == 'table' then
        resolvedFields = kvpPrefix
        resolvedDefaults = fields
        resolvedOptions = defaults
    elseif type(kvpPrefix) == 'string' then
        if kvpPrefix:sub(-1) == ':' then
            resolvedPrefix = kvpPrefix
        else
            resolvedIcon = kvpPrefix
        end
    end

    if not safeObjectKey(tabId, 64)
        or tabId == CORTEX_TAB_ID
        or not boundedString(tabLabel or tabId, 128, false)
        or (resolvedIcon ~= nil and not boundedString(resolvedIcon, 64, true))
    then
        return false
    end

    if not isDenseArray(resolvedFields or {}, MAX_FIELDS) or type(resolvedDefaults or {}) ~= 'table' then
        return false
    end
    for index = 1, #(resolvedFields or {}) do
        if type(resolvedFields[index]) ~= 'table' then return false end
    end

    resolvedPrefix = normalizeStoragePrefix(tabId, resolvedPrefix)
    if not resolvedPrefix then return false, 'invalid_kvp_prefix' end
    local group = type(resolvedOptions) == 'table' and resolvedOptions.group or nil
    local tab = buildModernTab(tabId, tabLabel, resolvedIcon, resolvedPrefix, resolvedFields or {}, resolvedDefaults or {}, group)
    if not tab then return false, 'invalid_fields' end
    return registerTab(tab, getRegistrationOwner(tabId))
end

local function openSettingsSurface(page)
    if settingsOpen then
        return false
    end

    if type(IsPauseMenuActive) == 'function' and IsPauseMenuActive() then return false end

    local tabs = buildTabsPayload()
    local owner = getInvokingOwner()
    local session = acquireSettingsModal(owner)
    if not session then return false end

    beginPreviewSession()
    settingsOpen = true
    settingsSession = session
    settingsOwner = owner
    settingsReady = false
    if rawget(lib, '_settingsVisibilityChanged') then lib._settingsVisibilityChanged(true) end

    SendNUIMessage({
        action = 'settingsOpen',
        data = { tabs = tabs, session = session, page = page or 'settings',
            pause = rawget(lib, '_getPausePayload') and lib._getPausePayload() or nil }
    })
    if type(SetTimeout) == 'function' then
        SetTimeout(SETTINGS_READY_TIMEOUT, function()
            if settingsOpen and settingsSession == session and not settingsReady then
                rollbackPreviewValues()
                releaseSettingsFocus()
                if rawget(lib, '_pauseReadinessFailed') then lib._pauseReadinessFailed() end
                SendNUIMessage({ action = 'settingsClose', data = {
                    session = session, reason = 'settings_ready_timeout',
                } })
            end
        end)
    end
    return true
end

-- Private entry points share the existing preview and modal lifecycle. A native
-- handoff must discard previews before another UI can take focus.
lib._openSettingsSurface = openSettingsSurface
lib._closeSettingsForPause = function(session)
    if not matchesSettingsModal({ session = session }) then return false end
    rollbackPreviewValues()
    releaseSettingsFocus()
    SendNUIMessage({ action = 'settingsClose', data = { session = session } })
    return true
end

function lib.openSettings()
    if not isSettingsHost(GetInvokingResource and GetInvokingResource() or nil) then
        local hosted = openHostedSettings()
        if hosted ~= nil then return hosted end
    end
    return openSettingsSurface('settings')
end

function lib.openSettingsMenu()
    return lib.openSettings()
end

local function closeHostedSettingsAfterAction(owner)
    local pending = hostedAction
    if not pending or isSettingsHost(owner) or GetGameTimer() > pending.untilAt then return end
    hostedAction = nil
    SetTimeout(0, function()
        if GetResourceState(pending.host) ~= 'started' then return end
        pcall(function() exports[pending.host]:closeSettings() end)
    end)
end

function lib.closeSettings()
    local wasOpen = settingsOpen
    local session = settingsSession
    local owner = getInvokingOwner()
    if wasOpen and settingsOwner ~= owner then return false end

    if wasOpen then
        rollbackPreviewValues()
        releaseSettingsFocus()
        SendNUIMessage({ action = 'settingsClose', data = { session = session } })
        return
    end

    closeHostedSettingsAfterAction(owner)
end

function lib.closeSettingsMenu()
    return lib.closeSettings()
end

migrateRetiredDynamicTab()
migrateNotifyPositionDefault()
reloadCortexSettings()

-- The shared NUI asks for preferences once it has mounted (and again after a
-- cortex-lib restart reloads the page). No session: prefs are not modal state.
RegisterNUICallback('cortexPrefsReady', function(_, cb)
    pushUiPrefs()
    SendNUIMessage({ action = 'notifySetPosition', data = { position = cortexSettings.notifyPosition } })
    cb({ ok = true })
end)

RegisterNUICallback('settingsReady', function(data, cb)
    if not matchesSettingsModal(data) then cb({ ok = false, error = 'stale_session' }); return end
    local ok = focusSettingsModal(settingsSession)
    if ok then
        settingsReady = true
    else
        local session = settingsSession
        rollbackPreviewValues()
        releaseSettingsFocus()
        SendNUIMessage({ action = 'settingsClose', data = { session = session, reason = 'focus_failed' } })
    end
    cb({ ok = ok, error = ok and nil or 'focus_failed' })
end)

RegisterNUICallback('settingsSave', function(data, cb)
    if not matchesSettingsModal(data) or not previewSnapshot or type(data.tabs) ~= 'table' then
        cb({ ok = false, error = 'stale_session' })
        return
    end

    if data.keepOpen ~= nil and type(data.keepOpen) ~= 'boolean' then
        cb({ ok = false, error = 'invalid_settings' })
        return
    end

    local tabs = validatePreviewSubmission(data.tabs)
    if not tabs then
        cb({ ok = false, error = 'invalid_settings' })
        return
    end
    tabs = changedSubmissionValues(tabs)

    local persistedOriginals, captureError = capturePersistedValues(tabs)
    if not persistedOriginals then
        cb({ ok = false, error = captureError or 'commit_failed' })
        return
    end

    local ok, committed = pcall(function()
        return commitPreviewValues(tabs)
    end)
    if not ok then
        local persistedRestored = restorePersistedValues(persistedOriginals)
        rollbackPreviewValues()
        beginPreviewSession()
        pcall(print, ('^1[cortex-lib]^7 settings save failed: %s'):format(safeErrorText(committed)))
        cb({ ok = false, error = 'commit_failed', persistedRestored = persistedRestored })
        return
    end

    if data.keepOpen == true then
        -- Apply commits a new rollback baseline without releasing this session.
        beginPreviewSession()
        cb({ ok = true, committed = committed, applied = true })
        return
    end

    local session = settingsSession
    previewSnapshot = nil
    releaseSettingsFocus()
    SendNUIMessage({ action = 'settingsClose', data = { session = session } })
    cb({ ok = true, committed = committed })
end)

RegisterNUICallback('settingsCancel', function(data, cb)
    if not matchesSettingsModal(data) then cb({ ok = false, error = 'stale_session' }); return end

    local session = settingsSession
    local restored = rollbackPreviewValues()
    releaseSettingsFocus()
    SendNUIMessage({ action = 'settingsClose', data = { session = session } })
    cb({ ok = true, restored = restored })
end)

RegisterNUICallback('settingsPreview', function(data, cb)
    local tabId = data and data.tabId or nil
    local key = data and data.key or nil
    local value = data and data.value
    local applied = 0
    local ok = false

    if matchesSettingsModal(data) and type(tabId) == 'string' then
        if type(data.values) == 'table' then
            local inspected = 0
            local normalizedValues = {}
            ok = getTabState(tabId) ~= nil
            for candidateKey, candidateValue in pairs(data.values) do
                inspected = inspected + 1
                local valid, normalized = normalizeNuiSettingValue(tabId, candidateKey, candidateValue)
                if inspected > MAX_SETTINGS_PER_TAB or not valid then ok = false; break end
                normalizedValues[candidateKey] = normalized
            end
            if ok then applied = applyRuntimeTabValues(tabId, normalizedValues) end
        else
            ok = previewTabValue(tabId, key, value)
            applied = ok and 1 or 0
        end
    end

    cb({ ok = ok, applied = applied })
end)

RegisterNUICallback('settingsPreviewSound', function(data, cb)
    if not matchesSettingsModal(data) then cb({ ok = false, error = 'stale_session' }); return end

    local allowed = false
    for index = 1, #NOTIFY_SOUND_CATALOG do
        local entry = NOTIFY_SOUND_CATALOG[index]
        if entry.name == data.name and entry.set == data.set then allowed = true; break end
    end
    if not allowed then cb({ ok = false, error = 'invalid_sound' }); return end

    local soundId = GetSoundId()
    PlaySoundFrontend(soundId, data.name, data.set, true)
    ReleaseSoundId(soundId)
    cb({ ok = true })
end)

RegisterNUICallback('settingsAction', function(data, cb)
    if not matchesSettingsModal(data) then cb({ ok = false, error = 'stale_session' }); return end

    local tabId = data.tabId
    local fieldKey = data.key
    local action = data.value
    if action == nil then action = data.key end

    if not isSettingsButton(tabId, fieldKey, action) then cb({ ok = false, error = 'invalid_action' }); return end

    TriggerEvent('cortex-lib:settingsAction', tabId, action, fieldKey, data.value)
    cb({ ok = true })
end)

local function closeSettingsForModal(generation, reason)
    if settingsSession ~= generation then return end

    rollbackPreviewValues()
    settingsOpen = false
    settingsSession = nil
    settingsOwner = nil
    settingsReady = false
    if rawget(lib, '_settingsVisibilityChanged') then lib._settingsVisibilityChanged(false) end
    SendNUIMessage({ action = 'settingsClose', data = { session = generation, reason = reason } })
end
local pendingModalSurfaces = rawget(lib, '_pendingModalSurfaces') or {}
pendingModalSurfaces.settings = closeSettingsForModal
rawset(lib, '_pendingModalSurfaces', pendingModalSurfaces)
if type(lib._registerModalSurface) == 'function' then lib._registerModalSurface('settings', closeSettingsForModal) end

AddEventHandler('onResourceStart', function(resourceName)
    discoveryDirty = true
    if resourceName == CURRENT_RESOURCE then
        refreshDiscoveredSettingsTabs(true)
        return
    end

    discoveredResources[resourceName] = nil
    lazyProbedResources[resourceName] = nil
    tryRegisterResourceDefinition(resourceName)
end)

AddEventHandler('onResourceStop', function(resourceName)
    discoveryDirty = true
    discoveredResources[resourceName] = nil
    lazyProbedResources[resourceName] = nil

    local stoppedTabs = {}
    for tabId, tab in pairs(registeredTabs) do
        if tab and tab.resource == resourceName then
            stoppedTabs[#stoppedTabs + 1] = tabId
        end
    end

    for index = 1, #stoppedTabs do
        unregisterTab(stoppedTabs[index])
    end

    local removedListener = false
    for key, listeners in pairs(settingListeners) do
        for index = #listeners, 1, -1 do
            if listeners[index].owner == resourceName then table.remove(listeners, index); removedListener = true end
        end
        if #listeners == 0 then settingListeners[key] = nil end
    end

    if settingsOpen and (resourceName == CURRENT_RESOURCE or settingsOwner == resourceName or #stoppedTabs > 0) then
        local session = settingsSession
        rollbackPreviewValues()
        releaseSettingsFocus()
        SendNUIMessage({ action = 'settingsClose', data = { session = session, reason = 'resource_stop' } })
    end
end)

exports('registerSettings', lib.registerSettings)
exports('registerSettingsScript', lib.registerSettingsScript)
exports('openSettings', lib.openSettings)
exports('openSettingsMenu', lib.openSettingsMenu)
exports('closeSettings', lib.closeSettings)
exports('closeSettingsMenu', lib.closeSettingsMenu)
exports('getSetting', lib.getSetting)
exports('getAllSettings', lib.getAllSettings)
exports('setSetting', lib.setSetting)
exports('saveSetting', lib.saveSetting)
exports('getTabSetting', lib.getTabSetting)
exports('onSettingChange', lib.onSettingChange)
exports('getNotifySoundCatalog', lib.getNotifySoundCatalog)
exports('getSettingsSchema', lib.getSettingsSchema)
exports('setHostedSetting', lib.setHostedSetting)
exports('runHostedAction', lib.runHostedAction)

local function printServerDefaults()
    refreshDiscoveredSettingsTabs(true)
    local lines = {}
    local function collect(tabId, fields, defaults, values, serverDefaults)
        for index = 1, #fields do
            local key = fields[index].key
            local value = values[key]
            if value ~= nil and (value ~= defaults[key] or serverDefaults[key]) then
                local text = serializeStoredValue(value)
                if text ~= '' and not text:find('["%c]') then
                    lines[#lines + 1] = ('setr %s "%s"'):format(SERVER_DEFAULT_CONVAR:format(tabId, key), text)
                end
            end
        end
    end
    collect(CORTEX_TAB_ID, cortexFields, cortexDefaults, cortexSettings, cortexServerDefaults)
    for index = 1, #registeredOrder do
        local tab = registeredTabs[registeredOrder[index]]
        if tab then collect(tab.id, tab.fields, tab.defaults, tab.values, tab.serverDefaults) end
    end
    if #lines == 0 then
        print('^3[cortex-lib]^7 Your settings match the defaults. Change and save some first.')
        return
    end
    print('^2[cortex-lib]^7 Put these in server.cfg above ensure cortex-lib:')
    for index = 1, #lines do print(lines[index]) end
end

RegisterCommand('cortexsettings', function(_, args)
    if args and args[1] == 'defaults' then return printServerDefaults() end
    lib.openSettings()
end, false)
-- I opens Settings on every server, with or without cortex-hud. Players rebind
-- it in Settings > Key Bindings > FiveM; `setr cortex_lib_settings_key <key>`
-- changes the default ('' registers it unbound). FiveM keeps a player's first
-- default, so a later convar change only reaches new players.
RegisterKeyMapping('cortexsettings', 'Cortex: open settings', 'keyboard', GetConvar('cortex_lib_settings_key', 'I'))

return {
    registerSettings = lib.registerSettings,
    registerSettingsScript = lib.registerSettingsScript,
    openSettings = lib.openSettings,
    openSettingsMenu = lib.openSettingsMenu,
    closeSettings = lib.closeSettings,
    closeSettingsMenu = lib.closeSettingsMenu,
    getSetting = lib.getSetting,
    getAllSettings = lib.getAllSettings,
    setSetting = lib.setSetting,
    saveSetting = lib.saveSetting,
    getTabSetting = lib.getTabSetting,
    onSettingChange = lib.onSettingChange,
    getNotifySoundCatalog = lib.getNotifySoundCatalog,
}
