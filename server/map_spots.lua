local kinds = { vending = true, computer = true, radio = true, caseboard = true, whiteboard = true }
local modes = { open = true, charge = true, issue = true }
local limits = { x = { -20000, 20000 }, y = { -20000, 20000 }, z = { -500, 3000 }, heading = { -36000, 36000 } }
local maps, entries, products, drafts, rates = {}, {}, {}, {}, {}
local revision = 0
local previewEvent = 'cortex-lib:mapSpots:preview'

local function validNumber(field, value)
    local bounds = limits[field]
    return type(value) == 'number' and value >= bounds[1] and value <= bounds[2]
end

local function position(v)
    return type(v) == 'table' and validNumber('x', v.x) and validNumber('y', v.y) and validNumber('z', v.z)
end

local function check(spot)
    if type(spot) ~= 'table' or not kinds[spot.kind] then return 'missing or unsupported kind' end
    if type(spot.id) ~= 'string' or #spot.id > 32 or not spot.id:match('^[a-z0-9_-]+$') then
        return 'id must be 1-32 lowercase letters, digits, underscores or dashes'
    end
    if not position(spot) or not validNumber('heading', spot.heading) then
        return 'expected world x, y, z and heading in degrees'
    end
    if spot.label ~= nil and (type(spot.label) ~= 'string' or #spot.label > 64 or spot.label:find('%c')) then
        return 'invalid label'
    end
    if spot.fallback ~= nil and (type(spot.fallback) ~= 'string' or #spot.fallback > 64 or not spot.fallback:match('^[%w_%-]+$')) then
        return 'fallback must name a static map prop'
    end
    if spot.fallbackAt ~= nil and not position(spot.fallbackAt) then return 'fallbackAt needs world x, y and z' end
    if spot.kind == 'radio' and spot.mode ~= nil and not modes[spot.mode] then return 'mode must be open, charge or issue' end
end

local function validField(kind, field, value)
    if limits[field] then return validNumber(field, value) end
    if field == 'disabled' then return value == true end
    if field == 'mode' then return kind == 'radio' and modes[value] end
    if field == 'job' and (kind == 'whiteboard' or kind == 'caseboard' or kind == 'radio') then
        return value == false or type(value) == 'string' and #value <= 32 and value:match('^[%w_%-]+$')
    end
    return field == 'group' and kind == 'computer' and type(value) == 'string'
        and #value <= 64 and value:match('^[%w_%-]+$')
end

local function copy(data)
    local result = {}
    for k, v in pairs(data) do result[k] = v end
    return result
end

local function effective(entry, changes)
    local base = entry.base
    local spot = copy(base)
    for k, v in pairs(changes) do
        if k ~= 'disabled' then spot[k] = v or nil end
    end
    if spot.fallback and not spot.fallbackAt and (spot.x ~= base.x or spot.y ~= base.y or spot.z ~= base.z) then
        spot.fallbackAt = { x = base.x, y = base.y, z = base.z }
    end
    if spot.kind == 'radio' and spot.mode == nil then spot.mode = 'open' end
    spot.heading = spot.heading % 360.0
    return spot
end

local function loadChanges(entry)
    local raw = GetResourceKvpString(entry.store)
    if not raw then return {} end
    local ok, changes = pcall(json.decode, raw)
    if not ok or type(changes) ~= 'table' then return end
    for field, value in pairs(changes) do
        if not validField(entry.base.kind, field, value) then return end
    end
    return changes
end

local function persist(entry, changes)
    local encoded
    if next(changes) then
        encoded = json.encode(changes)
        SetResourceKvp(entry.store, encoded)
    else
        DeleteResourceKvp(entry.store)
    end
    return GetResourceKvpString(entry.store) == encoded
end

local function allowed(src)
    return src == 0 or IsPlayerAceAllowed(tostring(src), 'command.cxspots')
end

local function tell(src, message, lines)
    if src == 0 then
        print('[cxspots] ' .. message)
        for _, line in ipairs(lines or {}) do print(type(line) == 'table' and line.text or line) end
    else
        TriggerClientEvent('cortex-lib:mapSpots:message', src, message, lines)
    end
end

local function cancel(src, message)
    drafts[src] = nil
    if src ~= 0 then TriggerClientEvent(previewEvent, src, false) end
    if message then tell(src, message) end
end

local function prepare(entry, changes)
    revision = revision + 1
    local row = { spot = effective(entry, changes), disabled = changes.disabled == true, revision = revision }
    entry.row = row
    entry.reason = nil
    entry.status = row.disabled and 'disabled' or products[entry.base.kind] and 'pending' or 'missing product'
    return row
end

local function send(entry, changes)
    local row = prepare(entry, changes)
    local product = products[entry.base.kind]
    if product then TriggerEvent(product .. ':mapSpots:apply', { row }) end
end

local function finish(entry, accepted, reason)
    local edit = entry.edit
    entry.edit = nil
    local valid = drafts[edit.src] == edit and allowed(edit.src) and GetResourceState(entry.base.resource) == 'started'
    if accepted and valid then
        local ok, saved = pcall(persist, entry, edit.changes)
        if ok and saved then
            entry.changes, entry.broken = edit.changes, nil
            cancel(edit.src, ('Saved %s (%s).'):format(entry.base.key, entry.status))
            return
        end
        reason = 'could not verify server storage'
    end
    if drafts[edit.src] == edit then
        cancel(edit.src, valid and ('Change rejected. ' .. (reason or 'Registration failed.')) or 'Edit cancelled.')
    end
    send(entry, entry.changes)
end

AddEventHandler('cortex-lib:mapSpots:result', function(owner, key, version, accepted, reason)
    local entry = entries[key]
    if not entry or owner ~= products[entry.base.kind] or entry.row.revision ~= version then return end
    entry.status = accepted and (entry.row.disabled and 'disabled' or 'accepted') or 'rejected'
    if not accepted then
        entry.reason = reason
        print(('^3[cortex-lib] %s rejected by %s: %s^7'):format(key, owner, reason))
    end
    if entry.edit then finish(entry, accepted, reason) end
end)

exports('watchMapSpots', function(kind)
    local owner = GetInvokingResource()
    assert(owner and kinds[kind] and not products[kind], 'duplicate or invalid map spot watcher')
    products[kind] = owner
    local rows = {}
    for _, map in pairs(maps) do
        for _, entry in ipairs(map.spots) do
            if entry.base.kind == kind then rows[#rows + 1] = prepare(entry, entry.changes) end
        end
    end
    return rows
end)

local function start(resource)
    local path = GetResourceMetadata(resource, 'cortex_spots', 0)
    if not path or maps[resource] or GetResourceState(resource) ~= 'started' then return end
    local map = { spots = {}, errors = {} }
    maps[resource] = map
    local function reject(reason)
        local message = ('%s %s rejected: %s'):format(resource, path, reason)
        map.errors[#map.errors + 1] = message
        print('^3[cortex-lib] ' .. message .. '^7')
    end
    if #resource > 64 or resource:find(':') or GetNumResourceMetadata(resource, 'cortex_spots') ~= 1
        or not path:match('^[%w_%-]+%.json$') then
        return reject('use one JSON file at the map root and a resource name of at most 64 bytes')
    end
    local raw = LoadResourceFile(resource, path)
    if not raw or #raw > 65536 then return reject('missing file or larger than 64 KiB') end
    local ok, list = pcall(json.decode, raw)
    if not ok or type(list) ~= 'table' or not raw:match('^%s*%[') then return reject('expected a JSON array') end
    local count = 0
    for index in pairs(list) do
        if type(index) ~= 'number' or index > 256 then return reject('expected an array of up to 256 spots') end
        count = math.max(count, index)
    end
    local batches = {}
    for i = 1, count do
        local spot = list[i]
        local reason = check(spot)
        if reason then
            reject(('[%d] %s'):format(i, reason))
        else
            spot.resource, spot.key = resource, resource .. ':' .. spot.id
            if entries[spot.key] then
                reject(('[%d] duplicate id %s'):format(i, spot.id))
            else
                local entry = { base = spot, store = 'cortex-lib:spots:1:' .. spot.kind .. ':' .. spot.key }
                entry.changes = loadChanges(entry)
                if not entry.changes then
                    entry.changes, entry.broken = { disabled = true }, true
                    print('^3[cortex-lib] Invalid override, disabled ' .. spot.key .. '. Use /cxspots reset.^7')
                end
                entries[spot.key] = entry
                map.spots[#map.spots + 1] = entry
                local row = prepare(entry, entry.changes)
                local product = products[spot.kind]
                if product then
                    batches[product] = batches[product] or {}
                    table.insert(batches[product], row)
                end
            end
        end
    end
    for product, rows in pairs(batches) do TriggerEvent(product .. ':mapSpots:apply', rows) end
end

AddEventHandler('onResourceStop', function(resource)
    local map = maps[resource]
    if map then
        maps[resource] = nil
        for _, entry in ipairs(map.spots) do entries[entry.base.key] = nil end
        for src, draft in pairs(drafts) do
            if draft.entry.base.resource == resource then cancel(src, 'Map stopped. Draft discarded.') end
        end
    end
    for kind, owner in pairs(products) do
        if owner == resource then
            products[kind] = nil
            for _, entry in pairs(entries) do
                if entry.base.kind == kind then
                    if entry.edit then finish(entry, false, 'Product stopped.') else prepare(entry, entry.changes) end
                end
            end
        end
    end
end)

AddEventHandler('onServerResourceStart', start)
for i = 0, GetNumResources() - 1 do
    local name = GetResourceByFindIndex(i)
    if name then start(name) end
end

local function describe(spot)
    local text = ('%s %s  %.3f %.3f %.3f  h %.2f'):format(spot.key, spot.kind, spot.x, spot.y, spot.z, spot.heading)
    for _, k in ipairs({ 'model', 'preset', 'type', 'job', 'group', 'mode', 'fallback' }) do
        if type(spot[k]) == 'string' then text = text .. ' ' .. k .. '=' .. spot[k]:sub(1, 64) end
    end
    return text
end

local function report(src, filter, page)
    local lines = {}
    local counts = { accepted = 0, rejected = 0, pending = 0, ['missing product'] = 0, disabled = 0 }
    for name, map in pairs(maps) do
        if not filter or filter == name then
            for _, err in ipairs(map.errors) do
                lines[#lines + 1] = { text = err }
                counts.rejected = counts.rejected + 1
            end
            for _, entry in ipairs(map.spots) do
                counts[entry.status] = counts[entry.status] + 1
                local detail = entry.broken and ' (invalid override, reset required)' or next(entry.changes) and ' (override)' or ''
                if entry.status == 'missing product' then detail = detail .. ' Start or update cortex-' .. entry.base.kind .. '.' end
                if entry.reason then detail = detail .. ' ' .. entry.reason end
                local spot = entry.row.spot
                lines[#lines + 1] = {
                    text = ('[%s] %s%s'):format(entry.status, describe(spot), detail),
                    model = type(spot.model) == 'string' and #spot.model <= 64 and spot.model or nil,
                    fallback = spot.fallback,
                }
            end
        end
    end
    if #lines == 0 then return tell(src, 'No spots found. Check the running map and its cortex_spots manifest entry.') end
    table.sort(lines, function(a, b) return a.text < b.text end)
    local pages = math.ceil(#lines / 20)
    if not page or page < 1 or page > pages then return tell(src, 'Choose a page from 1 to ' .. pages .. '.') end
    local output = {}
    for i = (page - 1) * 20 + 1, math.min(page * 20, #lines) do output[#output + 1] = lines[i] end
    local summary = ('%d accepted, %d rejected, %d missing product, %d disabled, %d pending. Page %d/%d.'):format(
        counts.accepted, counts.rejected, counts['missing product'], counts.disabled, counts.pending, page, pages)
    tell(src, summary .. (src ~= 0 and ' See F8 for details.' or ''), output)
end

local function show(src, draft)
    local spot = effective(draft.entry, draft.changes)
    draft.updated = GetGameTimer()
    if src ~= 0 then
        TriggerClientEvent(previewEvent, src, {
            x = spot.x, y = spot.y, z = spot.z, heading = spot.heading, resource = spot.resource,
            fallbackAt = spot.fallback and (spot.fallbackAt or { x = spot.x, y = spot.y, z = spot.z }) or nil,
        })
    end
    local state = draft.changes.disabled and 'Disabled' or 'Preview'
    tell(src, ('%s. %s. /cxspots save or cancel.'):format(state, describe(spot)))
end

local function save(src, draft)
    local entry = draft.entry
    if entry.status == 'pending' then return tell(src, 'Wait for this spot to finish loading.') end
    if entry.broken and not draft.reset then return tell(src, 'Use /cxspots reset to clear the invalid override first.') end
    local changed = entry.broken
    for k in pairs(entry.changes) do
        if draft.changes[k] == nil then changed = true end
    end
    for k, v in pairs(draft.changes) do
        if not validField(entry.base.kind, k, v) then return tell(src, 'Invalid ' .. k .. ' for ' .. entry.base.kind .. '.') end
        if v ~= entry.changes[k] then changed = true end
    end
    if not changed then
        return cancel(src, 'No changes to save.')
    end
    for other, session in pairs(drafts) do
        if other ~= src and session.entry == entry then cancel(other, 'Another admin changed this spot. Preview it again.') end
    end
    entry.edit = draft
    if not products[entry.base.kind] then
        prepare(entry, draft.changes)
        finish(entry, true)
        return
    end
    SetTimeout(30000, function()
        if entry.edit == draft and entries[entry.base.key] == entry then finish(entry, false, 'Product timed out.') end
    end)
    send(entry, draft.changes)
end

local function adjust(changes, spot, args)
    local relative = args[1] == 'nudge'
    local fields = { 'x', 'y', 'z', 'heading' }
    if #args ~= 5 then return 'Enter x y z heading, in that order.' end
    for i, field in ipairs(fields) do
        local n = tonumber(args[i + 1])
        if n and relative then n = n + spot[field] end
        if not validNumber(field, n) then return 'Invalid ' .. field .. '.' end
        if not relative or tonumber(args[i + 1]) ~= 0 then changes[field] = n end
    end
end

local function align(src, draft, changes)
    if src == 0 then return 'Use align in game.' end
    local spot = effective(draft.entry, changes)
    local model = spot.kind == 'computer' and spot.model or spot.fallback
    if type(model) ~= 'string' or not model:match('^[%w_%-]+$') or #model > 64 then model = nil end
    local hit = lib.callback.await('cortex-lib:mapSpots:align', src, model)
    local ped = GetPlayerPed(src)
    if not position(hit) or not validNumber('heading', hit.heading) or ped == 0
        or #(GetEntityCoords(ped) - vector3(hit.x, hit.y, hit.z)) > 10.0 then
        return 'Aim at a nearby prop or surface and try again.'
    end
    changes.x, changes.y, changes.z = hit.x, hit.y, hit.z
    if hit.snap == true then changes.heading = hit.heading end
end

local help = {
    '/cxspots list [map|*] [page]    /cxspots preview map:id',
    '/cxspots align    /cxspots pos x y z heading    /cxspots nudge dx dy dz degrees',
    '/cxspots set x|y|z|heading|job|group|mode value    /cxspots set job * (clear job)',
    '/cxspots disable    /cxspots enable    /cxspots reset    /cxspots save    /cxspots cancel',
}

RegisterCommand('cxspots', function(src, args)
    if not allowed(src) then return end
    local now = GetGameTimer()
    if src ~= 0 then
        local rate = rates[src]
        if not rate or (now - rate.start) % 4294967296 >= 1000 then
            rate = { start = now, count = 0 }
            rates[src] = rate
        end
        rate.count = rate.count + 1
        if rate.count > 8 then return end
    end
    local action = args[1] or 'list'
    if action == 'list' then
        local page = math.tointeger(args[3] or 1)
        return report(src, args[2] ~= '*' and args[2] or nil, page)
    end
    if action == 'help' then return tell(src, 'Map spot commands' .. (src ~= 0 and ' in F8.' or '.'), help) end
    local draft = drafts[src]
    if draft and draft.entry.edit == draft then return tell(src, 'Waiting for the product to apply your changes.') end
    if draft and (now - draft.updated) % 4294967296 >= 180000 then
        cancel(src)
        draft = nil
    end
    if action == 'cancel' then return cancel(src, 'Preview closed. No changes saved.') end
    if action == 'preview' or action == 'edit' then
        local entry = entries[args[2]]
        if not entry then return tell(src, 'Use /cxspots preview map:id with a key from /cxspots list.') end
        if entry.edit then return tell(src, 'An admin is saving this spot.') end
        if draft then return tell(src, 'Save or cancel your current preview first.') end
        draft = { src = src, entry = entry, changes = copy(entry.changes), updated = now }
        drafts[src] = draft
        return show(src, draft)
    end
    if not draft then return tell(src, 'Start with /cxspots preview map:id. See /cxspots help.') end
    if action == 'save' then return save(src, draft) end
    local changes = copy(draft.changes)
    local kind = draft.entry.base.kind
    local err
    if action == 'reset' then
        changes, draft.reset = {}, true
    elseif action == 'disable' or action == 'enable' then
        changes.disabled = action == 'disable' or nil
    elseif action == 'pos' or action == 'nudge' then
        err = adjust(changes, effective(draft.entry, changes), args)
    elseif action == 'align' then
        local before = draft.changes
        err = align(src, draft, changes)
        if drafts[src] ~= draft or draft.changes ~= before or draft.entry.edit or not allowed(src) then return end
        if (GetGameTimer() - draft.updated) % 4294967296 >= 180000 then return cancel(src, 'Preview expired.') end
    elseif action == 'set' then
        local field, value = args[2], args[3]
        if limits[field] then value = tonumber(value) end
        if field == 'job' and value == '*' then value = false end
        if #args ~= 3 or not validField(kind, field, value) then
            return tell(src, 'Invalid field or value for ' .. kind .. '. See /cxspots help.')
        end
        changes[field] = value
    else
        return tell(src, 'Use /cxspots help for commands.')
    end
    if err then return tell(src, err) end
    draft.changes = changes
    show(src, draft)
end, true)

AddEventHandler('playerDropped', function()
    local src = tonumber(source)
    drafts[src], rates[src] = nil, nil
end)
