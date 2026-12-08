local MAX_DIALOG_FIELDS = 32
local MAX_DIALOG_OPTIONS = 512
local MAX_DIALOG_TIMEOUT = 600000
local MIN_DIALOG_TIMEOUT = 1000
local MAX_CONTEXT_NUMBER = 1e9
local MAX_CONTEXT_TIMESTAMP = 8.64e15

local VALID_SIZES = { xs = true, sm = true, md = true, lg = true, xl = true }
local VALID_COLOR_FORMATS = {
    hex = true, hexa = true, rgb = true, rgba = true, hsl = true, hsla = true,
}
local SUPPORTED_INPUT_TYPES = {
    input = true,
    number = true,
    checkbox = true,
    select = true,
    slider = true,
    ['multi-select'] = true,
    date = true,
    ['date-range'] = true,
    time = true,
    textarea = true,
    color = true,
}

local function clip(value, limit)
    if #value <= limit then return value end
    local cut = limit
    while cut > 0 and ((value:byte(cut + 1) or 0) & 0xC0) == 0x80 do cut = cut - 1 end
    return value:sub(1, cut)
end

local function utf8Len(value)
    if utf8 and utf8.len then
        local len = utf8.len(value)
        if len then return len end
    end
    return #value
end

local function isFinite(value)
    return type(value) == 'number' and value == value and value ~= math.huge and value ~= -math.huge
end

local function scalarText(value, limit)
    if value == nil then return nil end
    local kind = type(value)
    if kind == 'number' then
        if not isFinite(value) then return nil end
        return clip(tostring(value), limit)
    end
    if kind == 'boolean' then return tostring(value) end
    if kind ~= 'string' or value:find('\0', 1, true) then return nil end
    return clip(value, limit)
end

local function nonEmptyText(value, limit)
    local text = scalarText(value, limit)
    if text == nil or text == '' then return nil end
    return text
end

local function toFiniteBound(value)
    if not isFinite(value) or math.abs(value) > MAX_CONTEXT_NUMBER then return nil end
    return value
end

local function toPositiveBound(value)
    if not isFinite(value) or value <= 0 or value > MAX_CONTEXT_NUMBER then return nil end
    return value
end

local function toIntRange(value, minVal, maxVal)
    if not isFinite(value) then return nil end
    local int = math.floor(value)
    if int ~= value or int < minVal or int > maxVal then return nil end
    return int
end

local function toDateBound(value)
    if isFinite(value) and math.abs(value) <= MAX_CONTEXT_TIMESTAMP then return value end
    return nonEmptyText(value, 64)
end

local function isValidColorString(value)
    if type(value) ~= 'string' or value == '' or #value > 64 or value:find('\0', 1, true) then return false end
    local trimmed = value:match('^%s*(.-)%s*$')
    local hex = trimmed:match('^#([%x]+)$')
    if hex and (#hex == 3 or #hex == 4 or #hex == 6 or #hex == 8) then return true end
    if trimmed:match('^rgb%(%s*%d+%s*,%s*%d+%s*,%s*%d+%s*%)$') then return true end
    if trimmed:match('^rgba%(%s*%d+%s*,%s*%d+%s*,%s*%d+%s*,%s*%d*%.?%d+%s*%)$') then return true end
    if trimmed:match('^hsl%(%s*%d+%.?%d*%s*,%s*%d+%.?%d*%%%s*,%s*%d+%.?%d*%%%s*%)$') then return true end
    if trimmed:match('^hsla%(%s*%d+%.?%d*%s*,%s*%d+%.?%d*%%%s*,%s*%d+%.?%d*%%%s*,%s*%d*%.?%d+%s*%)$') then return true end
    return false
end

local function normalizeFieldIcon(icon)
    if icon == nil or type(OxBridge.normalizeIcon) ~= 'function' then return nil end
    local iconStr = OxBridge.normalizeIcon(icon)
    if type(iconStr) ~= 'string' or iconStr == '' or iconStr:find('\0', 1, true) then return nil end
    return clip(iconStr, 64)
end

local function normalizeOptions(rawOptions)
    if type(rawOptions) ~= 'table' then return {}, nil, false end
    if #rawOptions > MAX_DIALOG_OPTIONS then return nil, nil, true end
    local options = {}
    local optionDefault = nil
    for index = 1, #rawOptions do
        local entry = rawOptions[index]
        if type(entry) == 'table' then
            local value = entry.value
            local vType = type(value)
            if (vType == 'string' and not value:find('\0', 1, true))
                or (vType == 'number' and isFinite(value))
                or vType == 'boolean'
            then
                local cleanValue = vType == 'string' and clip(value, 512) or value
                local rawLabel = entry.label
                if rawLabel == nil then rawLabel = cleanValue end
                local label = scalarText(rawLabel, 128) or ''
                options[#options + 1] = { value = cleanValue, label = label }
                if entry.default == true and optionDefault == nil then
                    optionDefault = cleanValue
                end
            end
        elseif type(entry) == 'string' and not entry:find('\0', 1, true) then
            local clean = clip(entry, 512)
            options[#options + 1] = { value = clean, label = clip(clean, 128) }
        elseif type(entry) == 'number' and isFinite(entry) then
            options[#options + 1] = { value = entry, label = tostring(entry) }
        elseif type(entry) == 'boolean' then
            options[#options + 1] = { value = entry, label = tostring(entry) }
        end
    end
    return options, optionDefault, false
end

local function findOptionValue(options, candidate)
    if candidate == nil then return nil end
    for index = 1, #options do
        local opt = options[index]
        local val = type(opt) == 'table' and opt.value or opt
        if type(val) == type(candidate) and val == candidate then return val end
    end
    return nil
end

local function roundPrecision(num, precision)
    if precision == nil then return num end
    if precision == 0 then
        return num >= 0 and math.floor(num + 0.5) or math.ceil(num - 0.5)
    end
    return tonumber(string.format('%.' .. precision .. 'f', num)) or num
end

-- ============================================================================
-- ALERT DIALOG BRIDGE
-- ============================================================================

local function alertDialog(data, timeout)
    if not OxBridge.ready('alert') then
        return OxBridge.fallback('alertDialog', data, timeout)
    end
    local alertFn = lib and rawget(lib, 'alertDialog')
    if type(alertFn) ~= 'function' then
        return OxBridge.fallback('alertDialog', data, timeout)
    end
    if type(data) ~= 'table' then return nil end

    local header = scalarText(data.header, 128) or ''
    local content
    if type(data.content) == 'table' then
        content = {}
        for index = 1, math.min(#data.content, 32) do
            local line = scalarText(data.content[index], 512)
            if line ~= nil then content[#content + 1] = line end
        end
    else
        content = scalarText(data.content, 4096) or ''
    end

    local labels
    if type(data.labels) == 'table' then
        labels = {
            confirm = nonEmptyText(data.labels.confirm, 64) or 'CONFIRM',
            cancel = nonEmptyText(data.labels.cancel, 64) or 'CANCEL',
        }
    end

    local resolvedTimeout = timeout ~= nil and timeout or data.timeout
    local normalizedTimeout
    if isFinite(resolvedTimeout) and resolvedTimeout > 0 then
        normalizedTimeout = math.max(MIN_DIALOG_TIMEOUT, math.min(MAX_DIALOG_TIMEOUT, math.floor(resolvedTimeout)))
    end

    local payload = {
        header = header,
        content = content,
        centered = data.centered == true,
        cancel = data.cancel == true,
        overflow = data.overflow == true,
        size = VALID_SIZES[data.size] and data.size or nil,
        labels = labels,
        timeout = normalizedTimeout,
    }

    local result, reason = alertFn(payload)
    if reason ~= nil and reason ~= 'chosen' then
        return nil
    end
    if result == 'confirm' then return 'confirm' end
    if result == 'cancel' then return 'cancel' end
    return nil
end

local function closeAlertDialog(reason)
    if not OxBridge.ready('alert') then
        return OxBridge.fallback('closeAlertDialog', reason)
    end
    local closeFn = lib and rawget(lib, 'closeAlertDialog')
    if type(closeFn) ~= 'function' then
        return OxBridge.fallback('closeAlertDialog', reason)
    end
    return closeFn(reason)
end

-- ============================================================================
-- INPUT DIALOG BRIDGE
-- ============================================================================

local function translateInputRows(rows)
    if #rows > MAX_DIALOG_FIELDS then return nil, nil, nil, true end
    local fields = {}
    local values = {}
    local meta = {}

    for index = 1, #rows do
        local rawRow = rows[index]
        local row = type(rawRow) == 'string'
            and { type = 'input', label = rawRow }
            or rawRow
        if type(row) ~= 'table' then return nil, nil, nil, false end

        local oxType = type(row.type) == 'string' and row.type or 'input'
        if not SUPPORTED_INPUT_TYPES[oxType] then
            return nil, nil, nil, true
        end

        local key = 'f' .. index
        local label = nonEmptyText(row.label, 128) or ('Field ' .. index)
        local description = scalarText(row.description, 512)
        local placeholder = scalarText(row.placeholder, 256)
        local icon = normalizeFieldIcon(row.icon)
        local required = row.required == true
        local disabled = row.disabled == true

        local field = {
            name = key,
            label = label,
            description = description,
            placeholder = placeholder,
            icon = icon,
            required = required,
            disabled = disabled or nil,
        }
        local rowMeta = {
            name = key,
            oxType = oxType,
            returnString = row.returnString == true,
            precision = nil,
        }

        if oxType == 'input' then
            field.type = 'input'
            field.inputType = row.password == true and 'password' or 'text'
            local minLen = toIntRange(row.minLength ~= nil and row.minLength or row.min, 0, 512)
            local maxLen = toIntRange(row.maxLength ~= nil and row.maxLength or row.max, 1, 512)
            if minLen and maxLen and minLen > maxLen then minLen, maxLen = nil, nil end
            field.minLength = minLen
            field.maxLength = maxLen
            if row.default ~= nil then
                local def = scalarText(row.default, 512)
                if def ~= nil and (not required or def ~= '') then
                    local len = utf8Len(def)
                    if (not minLen or len >= minLen) and (not maxLen or len <= maxLen) then
                        values[key] = def
                    end
                end
            end

        elseif oxType == 'number' then
            field.type = 'input'
            field.inputType = 'number'
            local minVal = toFiniteBound(row.min)
            local maxVal = toFiniteBound(row.max)
            if minVal and maxVal and minVal > maxVal then minVal, maxVal = nil, nil end
            field.min = minVal
            field.max = maxVal
            field.step = toPositiveBound(row.step)
            field.precision = toIntRange(row.precision, 0, 6)
            rowMeta.precision = field.precision
            if row.default ~= nil then
                local num = tonumber(row.default)
                if isFinite(num) and math.abs(num) <= MAX_CONTEXT_NUMBER then
                    if (not minVal or num >= minVal) and (not maxVal or num <= maxVal) then
                        values[key] = tostring(roundPrecision(num, field.precision))
                    end
                end
            end

        elseif oxType == 'checkbox' then
            field.type = 'checkbox'
            values[key] = row.checked == true

        elseif oxType == 'select' then
            local options, optDefault, overflowed = normalizeOptions(row.options)
            if overflowed then return nil, nil, nil, true end
            field.type = 'select'
            field.options = options
            field.clearable = row.clearable == true or nil
            field.searchable = row.searchable == true or nil
            local defCandidate = row.default
            if defCandidate == nil then defCandidate = optDefault end
            local matched = findOptionValue(options, defCandidate)
            if matched ~= nil then values[key] = matched end

        elseif oxType == 'multi-select' then
            local options, _, overflowed = normalizeOptions(row.options)
            if overflowed then return nil, nil, nil, true end
            field.type = 'multi-select'
            field.options = options
            field.clearable = row.clearable == true or nil
            field.searchable = row.searchable == true or nil
            field.maxSelectedValues = toIntRange(row.maxSelectedValues, 1, MAX_DIALOG_OPTIONS)
            if row.default ~= nil then
                local source = type(row.default) == 'table' and row.default or { row.default }
                local selected = {}
                local seen = {}
                for defIndex = 1, #source do
                    local matched = findOptionValue(options, source[defIndex])
                    if matched ~= nil then
                        local token = type(matched) .. ':' .. tostring(matched)
                        if not seen[token] then
                            seen[token] = true
                            selected[#selected + 1] = matched
                            if field.maxSelectedValues and #selected >= field.maxSelectedValues then break end
                        end
                    end
                end
                if #selected > 0 then values[key] = selected end
            end

        elseif oxType == 'textarea' then
            field.type = 'textarea'
            field.autosize = row.autosize == true or nil
            local minRows = toIntRange(row.min, 1, 20)
            local maxRows = toIntRange(row.max, 1, 24)
            if minRows and maxRows and minRows > maxRows then minRows, maxRows = nil, nil end
            field.min = minRows
            field.max = maxRows
            local minLen = toIntRange(row.minLength, 0, 4096)
            local maxLen = toIntRange(row.maxLength, 1, 4096)
            if minLen and maxLen and minLen > maxLen then minLen, maxLen = nil, nil end
            field.minLength = minLen
            field.maxLength = maxLen
            if row.default ~= nil then
                local def = scalarText(row.default, 4096)
                if def ~= nil and (not required or def ~= '') then
                    local len = utf8Len(def)
                    if (not minLen or len >= minLen) and (not maxLen or len <= maxLen) then
                        values[key] = def
                    end
                end
            end

        elseif oxType == 'slider' then
            field.type = 'slider'
            local minVal = toFiniteBound(row.min)
            local maxVal = toFiniteBound(row.max)
            if minVal and maxVal and minVal > maxVal then minVal, maxVal = nil, nil end
            field.min = minVal
            field.max = maxVal
            field.step = toPositiveBound(row.step)
            local lo = minVal ~= nil and minVal or 0
            local hi = maxVal ~= nil and maxVal or math.max(lo + 1, 100)
            local def = tonumber(row.default)
            if isFinite(def) then
                values[key] = math.max(lo, math.min(hi, def))
            else
                values[key] = lo
            end

        elseif oxType == 'date' then
            field.type = 'date'
            field.format = nonEmptyText(row.format, 32)
            field.placeholder = field.placeholder or field.format
            field.returnString = row.returnString == true or nil
            field.clearable = row.clearable == true or nil
            field.min = toDateBound(row.min)
            field.max = toDateBound(row.max)
            if row.default == true then
                field.defaultToday = true
            else
                local def = toDateBound(row.default)
                if def ~= nil then values[key] = def end
            end

        elseif oxType == 'date-range' then
            field.type = 'date-range'
            field.format = nonEmptyText(row.format, 32)
            field.placeholder = field.placeholder or field.format
            field.returnString = row.returnString == true or nil
            field.clearable = row.clearable == true or nil
            field.min = toDateBound(row.min)
            field.max = toDateBound(row.max)
            if row.default == true then
                field.defaultToday = true
            elseif type(row.default) == 'table' and #row.default == 2 then
                local d1, d2 = toDateBound(row.default[1]), toDateBound(row.default[2])
                if d1 ~= nil and d2 ~= nil then values[key] = { d1, d2 } end
            end

        elseif oxType == 'time' then
            field.type = 'time'
            field.format = row.format == '24' and '24' or '12'
            field.returnString = row.returnString == true or nil
            field.clearable = row.clearable == true or nil
            if row.default == true then
                field.defaultToday = true
            elseif isFinite(row.default) and math.abs(row.default) <= MAX_CONTEXT_TIMESTAMP then
                values[key] = row.default
            else
                local def = nonEmptyText(row.default, 32)
                if def ~= nil then values[key] = def end
            end

        elseif oxType == 'color' then
            field.type = 'color'
            field.format = VALID_COLOR_FORMATS[row.format] and row.format or 'hex'
            if type(row.default) == 'string' and isValidColorString(row.default) then
                values[key] = clip(row.default, 64)
            end
        end

        fields[index] = field
        meta[index] = rowMeta
    end

    return fields, values, meta, false
end

local function decodeInputResults(meta, result)
    local output = {}
    for index = 1, #meta do
        local info = meta[index]
        local raw = result[info.name]
        local oxType = info.oxType

        if oxType == 'checkbox' then
            output[index] = raw == true
        elseif oxType == 'number' then
            if raw == nil or raw == '' then
                output[index] = nil
            else
                local num = tonumber(raw)
                output[index] = isFinite(num) and roundPrecision(num, info.precision) or nil
            end
        elseif oxType == 'slider' then
            local num = tonumber(raw)
            output[index] = isFinite(num) and num or nil
        elseif oxType == 'input' or oxType == 'textarea' then
            output[index] = raw ~= nil and tostring(raw) or ''
        elseif oxType == 'select' then
            output[index] = raw
        elseif oxType == 'multi-select' then
            if type(raw) == 'table' then
                local list = {}
                for itemIndex = 1, #raw do list[itemIndex] = raw[itemIndex] end
                output[index] = list
            else
                output[index] = nil
            end
        elseif oxType == 'date' or oxType == 'time' then
            if raw == nil or raw == '' then
                output[index] = nil
            elseif info.returnString then
                output[index] = tostring(raw)
            else
                local num = tonumber(raw)
                output[index] = isFinite(num) and num or nil
            end
        elseif oxType == 'date-range' then
            if type(raw) ~= 'table' or #raw ~= 2 then
                output[index] = nil
            elseif info.returnString then
                output[index] = { tostring(raw[1]), tostring(raw[2]) }
            else
                local n1, n2 = tonumber(raw[1]), tonumber(raw[2])
                output[index] = (isFinite(n1) and isFinite(n2)) and { n1, n2 } or nil
            end
        elseif oxType == 'color' then
            output[index] = (type(raw) == 'string' and raw ~= '') and raw or nil
        end
    end
    return output
end

local function inputDialog(heading, rows, options)
    if not OxBridge.ready('input') then
        return OxBridge.fallback('inputDialog', heading, rows, options)
    end
    local contextFn = lib and rawget(lib, 'contextMenu')
    if type(contextFn) ~= 'function' then
        return OxBridge.fallback('inputDialog', heading, rows, options)
    end
    if type(rows) ~= 'table' then return nil end

    local fields, values, meta, shouldFallback = translateInputRows(rows)
    if shouldFallback then
        return OxBridge.fallback('inputDialog', heading, rows, options)
    end
    if not fields then return nil end

    local title = scalarText(heading, 128) or ''
    local allowCancel = not (type(options) == 'table' and options.allowCancel == false)
    local size = type(options) == 'table' and VALID_SIZES[options.size] and options.size or nil

    local result = contextFn({
        title = title,
        fields = fields,
        values = values,
        allowCancel = allowCancel,
        size = size,
    })
    if result == nil then return nil end
    return decodeInputResults(meta, result)
end

local function closeInputDialog()
    if not OxBridge.ready('input') then
        return OxBridge.fallback('closeInputDialog')
    end
    local hideFn = lib and rawget(lib, 'hideContextMenu')
    if type(hideFn) ~= 'function' then
        return OxBridge.fallback('closeInputDialog')
    end
    return hideFn()
end

local function handleNetAlert(data, timeout)
    if type(OxBridge.recordNetCall) == 'function' then OxBridge.recordNetCall('ox_lib:alertDialog') end
    if not OxBridge.ready('alert') then
        if type(OxBridge.recordNetFallback) == 'function' then OxBridge.recordNetFallback('ox_lib:alertDialog') end
        return false
    end
    local alertFn = lib and rawget(lib, 'alertDialog')
    if type(alertFn) ~= 'function' then
        if type(OxBridge.recordNetFallback) == 'function' then OxBridge.recordNetFallback('ox_lib:alertDialog') end
        return false
    end
    alertDialog(data, timeout)
    return true
end

OxBridge.define('alert', 'alertDialog', alertDialog)
OxBridge.define('alert', 'closeAlertDialog', closeAlertDialog)
OxBridge.define('input', 'inputDialog', inputDialog)
OxBridge.define('input', 'closeInputDialog', closeInputDialog)

if type(OxBridge.defineNetEvent) == 'function' then
    OxBridge.defineNetEvent('alert', 'ox_lib:alertDialog')
end
if exports then
    exports('_oxBridgeNetAlert', handleNetAlert)
end
