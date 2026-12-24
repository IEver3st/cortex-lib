-- Presentation for the shared interaction registry. Gameplay resources own
-- their commands/actions; cortex-lib owns the one consistent NUI surface.
--
-- World prompts have two tiers:
--   prompt  inside anchor.maxDistance: key disc + label, may become visible
--   marker  between maxDistance and anchor.markerDistance: a small dot, never
--           visible, never authorization
-- Prompt-tier anchors that project close together merge into one list. The
-- focused list (nearest screen centre, with a key shared by two or more rows)
-- takes the mouse wheel to move its selection; the selected row wins its key
-- through the registry-private preference.

local math_abs = math.abs
local math_floor = math.floor
local math_huge = math.huge
local math_max = math.max
local math_min = math.min
local math_sqrt = math.sqrt

local DoesEntityExist = DoesEntityExist
local GetActiveScreenResolution = GetActiveScreenResolution
local GetEntityBoneIndexByName = GetEntityBoneIndexByName
local GetEntityBonePosition_2 = GetEntityBonePosition_2
local GetEntityCoords = GetEntityCoords
local GetEntityModel = GetEntityModel
local GetOffsetFromEntityInWorldCoords = GetOffsetFromEntityInWorldCoords
local GetSafeZoneSize = GetSafeZoneSize
local PlayerPedId = PlayerPedId
local SendNUIMessage = SendNUIMessage
local Wait = Wait
local World3dToScreen2d = World3dToScreen2d
local GetGameTimer = GetGameTimer
local _SetDrawOrigin = SetDrawOrigin
local _ClearDrawOrigin = ClearDrawOrigin
local _DrawSprite = DrawSprite
local _IsPauseMenuActive = type(IsPauseMenuActive) == 'function' and IsPauseMenuActive or nil
local _IsPlayerFreeAiming = type(IsPlayerFreeAiming) == 'function' and IsPlayerFreeAiming or nil
local _PlayerId = type(PlayerId) == 'function' and PlayerId or nil
local _DisableControlAction = type(DisableControlAction) == 'function' and DisableControlAction or nil
local _IsDisabledControlJustPressed = type(IsDisabledControlJustPressed) == 'function' and IsDisabledControlJustPressed or nil
local _IsNuiFocused = type(IsNuiFocused) == 'function' and IsNuiFocused or nil
local wheelSupported = _DisableControlAction ~= nil and _IsDisabledControlJustPressed ~= nil
local cachedPlayerId = nil
local playerCache = lib.cache
-- Opt-in capture labels (client/profile.lua); nil outside the game.
local profile = rawget(lib, '_profile')

-- Prompts within this fraction of screen height of a list head merge into it.
local LIST_MERGE_RATIO = 0.06
-- Co-located prompts on the same entity stay merged even when the camera is very close.
local SAME_ENTITY_MERGE_SQUARED = 0.35 * 0.35
-- Markers closer than this merge into one marker (and hide under a prompt).
local MARKER_MERGE_RATIO = 0.035
local MAX_WORLD_ITEMS = 16
local REACH_HYSTERESIS_RATIO = 0.05
local PROMPT_EXIT_MARGIN = 0.15
local PROMPT_NEAR_SQUARED = 1.5 * 1.5
local PROMPT_NEAR_EXIT_SQUARED = 1.8 * 1.8
local PROMPT_LOOK_RATIO = 0.16
local PROMPT_LOOK_EXIT_RATIO = 0.21

-- Adaptive cadence. Anything on screen, markers included, is tracked every
-- frame: a marker updated at a lower rate trails the camera and swims when it
-- turns. Anchors in range but off screen are checked at ~30 Hz, and nothing
-- in range at all polls slowly by distance.
local MARKER_WAIT_MS = 33
local IDLE_NEAR_WAIT_MS = 50
local IDLE_FAR_WAIT_MS = 250
local IDLE_FAR_GAP = 8.0

-- Control indices from docs.fivem.net/docs/game-references/controls:
-- 14 INPUT_WEAPON_WHEEL_NEXT, 15 INPUT_WEAPON_WHEEL_PREV,
-- 16 INPUT_SELECT_NEXT_WEAPON, 17 INPUT_SELECT_PREV_WEAPON,
-- 99 INPUT_VEH_SELECT_NEXT_WEAPON, 115 INPUT_VEH_FLY_SELECT_NEXT_WEAPON,
-- 261 INPUT_PREV_WEAPON, 262 INPUT_NEXT_WEAPON (all mouse wheel),
-- 241 INPUT_CURSOR_SCROLL_UP, 242 INPUT_CURSOR_SCROLL_DOWN.

local started = true
local nuiReady = false
local lastSafezone = -1.0
local lastWidth = -1
local lastHeight = -1
local lastScreenItems = nil
local worldInteractions = {}
-- Entity reads are shared only within one renderer pass. Definitions bind
-- their scratch slots during refresh, so lists at the same entity/bone/offset
-- do not repeat natives or allocate lookup tables on every frame.
local worldEntityReads = {}
local worldFrameItems = {}
local worldFrameMessage = { action = 'interaction:world', data = { items = worldFrameItems } }
local emptyWorldFrameMessage = { action = 'interaction:world', data = { items = {} } }
-- While only positions move (camera turn, walking), the NUI gets a flat
-- [x, y, distance, ...] array for its current items instead of every item's
-- full definition. Each NUI message is costly; its size is the part we control.
local worldPositions = {}
local worldMoveMessage = { action = 'interaction:worldMove', data = { p = worldPositions } }
-- An anchor entity's model is re-checked every this many frames (~250ms at 60
-- FPS); handle reuse by a different model hides the prompt within that window.
local MODEL_CHECK_FRAMES = 15
-- An anchor found beyond its outer range is not resolved again until it could
-- have closed the gap at this relative speed (m/ms, i.e. 100 m/s), so far
-- registrations stop costing natives every frame. Capped so a stale skip is
-- short.
local CULL_SPEED_M_PER_MS = 0.1
local CULL_MAX_MS = 500
-- Each SendNUIMessage costs ~150 us regardless of size, so position-only
-- updates go out at most about 60 times a second (every other frame at
-- 110 FPS; every frame at 60 FPS and below). Structural changes are never
-- held back, and a held move is sent on the next allowed frame because the
-- comparison is always against what was last sent.
local MOVE_SEND_INTERVAL_MS = 15
-- While prompts/markers are drawn natively (SetDrawOrigin resolves at render
-- time with the live camera), full projection/clustering/arbitration runs at
-- 20 Hz unless input, registry state, holds, or DUI lifecycle need a full pass.
local FAST_REBUILD_MS = 50
local frameNow, lastMoveSentAt = 0, nil
local fast = {
    passAt = -math_huge,
    waitMs = -1,
    frameCount = 0,
    markerCount = 0,
    clusterCount = 0,
    focused = false,
    anyHold = false,
    markerFading = false,
    nearBottom = false,
    drawnMoving = false,
    width = -1,
    height = -1,
    wheelDelta = nil,
}
local frameDescriptors = {}
local lastFrameDescriptors = {}
local lastWorldCount = 0
local worldFrameVisible = false
-- Whether the NUI world layer currently holds items (it is emptied while the
-- DUI draws them).
local nuiWorldShown = false
local worldFrameDirty = true
-- Prompts and lists are drawn by the game from a DUI texture once it has
-- painted them (client/interaction_dui.lua): pinned to their anchors at render
-- time, with no per-frame NUI traffic. Until then, or if it fails, the NUI
-- layer draws. `duiFeed`: the DUI gets content (loading or drawing);
-- `duiMode`: it draws.
local worldDui = rawget(lib, '_interactionDui')
local duiFeed, duiMode = false, false
-- The NUI's wheel hint reads its world items; from the DUI it has none, so
-- the renderer sends the hint itself.
local worldListHint, listHintShown = false, false
local listHintMessage = { action = 'interaction:worldHint', data = { show = false } }
local worldWorkerRunning = false
local startWorldWorker

-- Player preferences (Cortex settings tab). nil means default.
local markersEnabled = true
local invertScroll = false
local uiScale, promptScale = 1.0, 1.0
local PROMPT_SCALES = { small = 0.88, standard = 1.0, large = 1.16 }

-- The Cortex tab stores UI scale as 80-130 (%), like the NUI's --cx-scale.
local function percentScale(value)
    value = tonumber(value)
    if not value then return 1.0 end
    return math_floor(math_max(80, math_min(130, value)) + 0.5) / 100
end

local MARKER_TXD, MARKER_TEXTURE = 'cortex_lib_marker', 'ring'
local MARKER_PIXELS = 64
local MARKER_UNITS = 20
local MARKER_RING_OUTER_UNITS, MARKER_RING_INNER_UNITS, MARKER_SHADOW_UNITS = 6, 3, 3
local MARKER_FADE_IN_MS = 240
local markerTextureReady = false
local nativeMarkers = {}

local function coverage(edge)
    return math_max(0.0, math_min(1.0, edge + 0.5))
end

local function ensureMarkerTexture()
    if markerTextureReady then return true end
    local txd = CreateRuntimeTxd(MARKER_TXD)
    local texture = CreateRuntimeTexture(txd, MARKER_TEXTURE, MARKER_PIXELS, MARKER_PIXELS)
    if not texture then return false end
    local perUnit = MARKER_PIXELS / MARKER_UNITS
    local centre = MARKER_PIXELS / 2
    local outer, inner = MARKER_RING_OUTER_UNITS * perUnit, MARKER_RING_INNER_UNITS * perUnit
    local ringBlur = MARKER_SHADOW_UNITS * perUnit
    for py = 0, MARKER_PIXELS - 1 do
        for px = 0, MARKER_PIXELS - 1 do
            local dx, dy = px + 0.5 - centre, py + 0.5 - centre
            local d = math_sqrt(dx * dx + dy * dy)
            local paper = coverage(outer - d) * coverage(d - inner)
            local shadow = 0.0
            if d > outer then
                local t = math_min(1.0, (d - outer) / ringBlur)
                shadow = 0.6 * (1.0 - t * t * (3.0 - 2.0 * t))
            elseif d < inner then
                shadow = 0.45
            end
            local under = shadow * (1.0 - paper)
            local alpha = paper + under
            local r, g, b = 0, 0, 0
            if alpha > 0.0 then
                r = (240 * paper + 8 * under) / alpha
                g = (240 * paper + 9 * under) / alpha
                b = (233 * paper + 11 * under) / alpha
            end
            SetRuntimeTexturePixel(texture, px, py, math_floor(r + 0.5), math_floor(g + 0.5), math_floor(b + 0.5),
                math_floor(alpha * 255 + 0.5))
        end
    end
    CommitRuntimeTexture(texture)
    markerTextureReady = true
    return true
end

-- Draws this frame's marker heads and caches their sprite sizes for fast redraws.
local function drawMarkers(count, width, height, unit)
    if count == 0 or not ensureMarkerTexture() then return false end
    local scaleUnit = (unit or math_max(0.72, math_min(width, height) / 1080) * uiScale) * promptScale
    local invW, invH = 1.0 / width, 1.0 / height
    local anyFading = false
    for index = 1, count do
        local marker = nativeMarkers[index]
        local size = MARKER_UNITS * scaleUnit * marker.scale
        local wNorm, hNorm = size * invW, size * invH
        local alpha255 = math_floor(marker.alpha * 255 + 0.5)
        marker.wNorm, marker.hNorm, marker.alpha255 = wNorm, hNorm, alpha255
        if marker.fading then anyFading = true end
        _SetDrawOrigin(marker.x, marker.y, marker.z, 0)
        _DrawSprite(MARKER_TXD, MARKER_TEXTURE, 0.0, 0.0, wNorm, hNorm, 0.0, 255, 255, 255, alpha255)
    end
    _ClearDrawOrigin()
    return anyFading
end

local function drawPreparedMarkers(count, now)
    if count == 0 or not markerTextureReady then return end
    local stillFading = false
    for index = 1, count do
        local marker = nativeMarkers[index]
        local alpha255 = marker.alpha255
        if fast.markerFading and marker.fading then
            local fadeIn = (now - marker.since) / MARKER_FADE_IN_MS
            if fadeIn >= 1.0 then
                fadeIn = 1.0
                marker.fading = false
            else
                stillFading = true
            end
            alpha255 = math_floor(marker.baseAlpha * fadeIn * 255 + 0.5)
            marker.alpha255 = alpha255
        end
        _SetDrawOrigin(marker.x, marker.y, marker.z, 0)
        _DrawSprite(MARKER_TXD, MARKER_TEXTURE, 0.0, 0.0, marker.wNorm, marker.hNorm, 0.0, 255, 255, 255, alpha255)
    end
    _ClearDrawOrigin()
    fast.markerFading = stillFading
end

-- Character select (LocalPlayer.state.cortexCharacterSelect) hides every
-- prompt and marker; entries stay registered and return when it clears.
local characterSelect = LocalPlayer and LocalPlayer.state and LocalPlayer.state.cortexCharacterSelect == true or false
local inventoryOpen = LocalPlayer and LocalPlayer.state and LocalPlayer.state.invOpen == true or false
local suppressed = characterSelect or inventoryOpen
local worldSuppressed = LocalPlayer and LocalPlayer.state and LocalPlayer.state.cortexMinigame == true or false

-- List selection and registry preference, by descriptor key (never handles).
local selectedKey = nil
local preferenceKey = nil

-- Registry events raised while the renderer is mid-frame are deferred so the
-- descriptor list is never replaced under the frame that is using it.
local processing = false
local refreshPending = false
local frameStamp = 0
local readStamp = 0
local proj = { count = 0, x = {}, y = {}, z = {}, on = {}, sx = {}, sy = {} }
local rebuildVisibleKeys

-- Reused per-frame scratch space (allocation-free steady state).
local promptCandidates = {}
local markerCandidates = {}
local clusters = {}
local clusterCount = 0
local markerHeads = {}
local clusterOrder = {}
local cellOrder = {}
local reachOwnerCluster = {}
local reachOwnerStamp = {}
local lastOwnerGroup = {}
local lastOwnerStamp = {}
local reachClaims = {}
local reachKeys = {}
local reachCount = 0
local HELD_ELSEWHERE = {}
local LIST_EXPAND_MS = 2000
local expandedGroup, expandedUntil = nil, 0
local descriptorsByGroup = {}

local function send(message)
    if nuiReady then
        SendNUIMessage(message)
    end
end

local function setListHint(show)
    if show == listHintShown then return end
    listHintShown = show
    listHintMessage.data.show = show
    send(listHintMessage)
end

local function readPreferences()
    local getter = rawget(lib, 'getSetting')
    local nextMarkers, nextInvert = true, false

    if type(getter) == 'function' then
        local ok, value = pcall(getter, 'promptMarkers')
        if ok and value == false then nextMarkers = false end
        ok, value = pcall(getter, 'invertScroll')
        if ok and value == true then nextInvert = true end
        ok, value = pcall(getter, 'uiScale')
        uiScale = ok and percentScale(value) or 1.0
        ok, value = pcall(getter, 'promptScale')
        promptScale = ok and PROMPT_SCALES[value] or 1.0
    end

    if nextMarkers ~= markersEnabled then worldFrameDirty = true end
    markersEnabled = nextMarkers
    invertScroll = nextInvert
end

local function setPresentationState(item, visible, distance)
    if type(lib._setInteractionPresentationState) ~= 'function' then return end
    lib._setInteractionPresentationState(item.owner, item.id, visible == true, distance)
end

local function setWorldPresentationState(descriptor, visible, distance)
    local nextVisible = visible == true
    local nextDistance = nextVisible and distance or nil
    if descriptor.presentationVisible == nextVisible
        and descriptor.presentationDistance == nextDistance
    then
        return
    end

    descriptor.presentationVisible = nextVisible
    descriptor.presentationDistance = nextDistance
    setPresentationState(descriptor.frameItem, nextVisible, nextDistance)
end

local function applyReach(count)
    for index = count + 1, reachCount do
        reachKeys[index] = nil
    end
    reachCount = count

    local setter = lib._setInteractionReach
    if type(setter) == 'function' then setter(reachKeys, count) end
end

-- Ask the registry to let this row win its key (nil clears). Idempotent.
local function applyPreference(descriptor)
    local key = descriptor and descriptor.key or nil
    if key == preferenceKey then return end
    preferenceKey = key

    local setter = lib._setInteractionPreference
    if type(setter) ~= 'function' then return end
    if descriptor then
        setter(descriptor.owner, descriptor.id)
    else
        setter(nil)
    end
end

-- Screen prompts communicate a single key press. Hold state is intentionally
-- forwarded only for anchored world prompts, where the ring is visible.
local function copyPresentationItem(item, includeHold)
    local panel = item.panel

    return {
        id = item.id,
        owner = item.owner,
        label = item.label,
        key = item.key,
        panel = type(panel) == 'table' and {
            id = panel.id,
            label = panel.label,
            variant = panel.variant,
            marker = panel.marker,
        } or nil,
        holdDuration = includeHold and item.holdDuration or nil,
        holdActive = includeHold and item.holdActive == true or false,
        holdRevision = includeHold and (item.holdRevision or 0) or 0,
        note = includeHold and item.note or nil,
        blocked = includeHold and item.blocked == true or nil,
    }
end

local function presentationPanelsEqual(left, right)
    if left == nil or right == nil then return left == right end
    return left.id == right.id
        and left.label == right.label
        and left.variant == right.variant
        and left.marker == right.marker
end

local function presentationItemsEqual(left, right)
    if left == right then return true end
    if not left or not right or #left ~= #right then return false end

    for index = 1, #left do
        local leftItem = left[index]
        local rightItem = right[index]

        if leftItem.id ~= rightItem.id
            or leftItem.owner ~= rightItem.owner
            or leftItem.label ~= rightItem.label
            or leftItem.key ~= rightItem.key
            or not presentationPanelsEqual(leftItem.panel, rightItem.panel)
            or leftItem.holdDuration ~= rightItem.holdDuration
            or leftItem.holdActive ~= rightItem.holdActive
            or leftItem.holdRevision ~= rightItem.holdRevision
        then
            return false
        end
    end

    return true
end

local function clearArray(items, fromIndex)
    for index = #items, fromIndex or 1, -1 do
        items[index] = nil
    end
end

local function hideWorldPresentations()
    for index = 1, #worldInteractions do
        setWorldPresentationState(worldInteractions[index], false)
    end

    for index = 1, #lastFrameDescriptors do
        setWorldPresentationState(lastFrameDescriptors[index], false)
    end
end

local function hideWorldFrame(keepReach)
    hideWorldPresentations()
    selectedKey = nil
    applyPreference(nil)
    if not keepReach then applyReach(0) end

    if nuiWorldShown then
        send(emptyWorldFrameMessage)
        nuiWorldShown = false
    end
    setListHint(false)
    if worldDui then worldDui.clear(frameNow) end

    clearArray(worldFrameItems)
    clearArray(frameDescriptors)
    clearArray(lastFrameDescriptors)
    lastWorldCount = 0
    worldFrameVisible = false
    fast.waitMs = -1
    fast.frameCount = 0
    fast.clusterCount = 0
    fast.markerCount = 0
    fast.focused = false
    fast.wheelDelta = nil
    if rebuildVisibleKeys then rebuildVisibleKeys() end
end

local function defaultMarkerDistance(maxDistance)
    return math_min(25.0, math_max(maxDistance + 4.0, maxDistance * 2.5))
end

local function prepareWorldInteraction(item, previous)
    local anchor = item.anchor
    if type(anchor) ~= 'table' then return nil end

    local offset = type(anchor.offset) == 'table' and anchor.offset or {}
    local offsetX = tonumber(offset.x) or 0.0
    local offsetY = tonumber(offset.y) or 0.0
    local offsetZ = tonumber(offset.z) or 0.0
    local maxDistance = tonumber(anchor.maxDistance) or 3.0
    local markerDistance = tonumber(anchor.markerDistance) or defaultMarkerDistance(maxDistance)
    local hasMarkerTier = markerDistance > maxDistance
    local key = item.owner .. '\0' .. item.id
    local descriptor = {
        key = key,
        owner = item.owner,
        id = item.id,
        groupId = item.owner .. ':' .. item.id,
        keyUpper = item.blocked == true and ('\1' .. key)
            or (type(item.key) == 'string' and item.key:upper() or ''),
        blocked = item.blocked == true,
        collapsible = (tonumber(item.more) or 0) > 0,
        type = anchor.type,
        maxDistance = maxDistance,
        alwaysPrompt = anchor.alwaysPrompt == true,
        maxDistanceSquared = maxDistance * maxDistance,
        promptExitDistance = maxDistance + PROMPT_EXIT_MARGIN,
        promptExitSquared = (maxDistance + PROMPT_EXIT_MARGIN) * (maxDistance + PROMPT_EXIT_MARGIN),
        markerDistance = hasMarkerTier and markerDistance or maxDistance,
        markerDistanceSquared = hasMarkerTier and markerDistance * markerDistance or 0.0,
        frameItem = copyPresentationItem(item, true),
        -- A definition replacement (including a label-only change) resets
        -- registry visibility. Seed the write cache from that current state,
        -- not the old descriptor, so the next projection restores visibility
        -- even when the player and anchor have not moved at all.
        presentationVisible = item.visible == true,
        presentationDistance = item.visible == true and item.distance or nil,
    }
    descriptor.frameItem.tier = 'prompt'
    if previous then
        descriptor.reachStamp = previous.reachStamp
        descriptor.promptStamp = previous.promptStamp
        descriptor.attendStamp = previous.attendStamp
        descriptor.markerSince = previous.markerSince
        descriptor.markerStamp = previous.markerStamp
    end

    if anchor.type == 'world' then
        local x = tonumber(anchor.x)
        local y = tonumber(anchor.y)
        local z = tonumber(anchor.z)
        if not x or not y or not z then return nil end

        descriptor.x = x + offsetX
        descriptor.y = y + offsetY
        descriptor.z = z + offsetZ
        return descriptor
    end

    if anchor.type ~= 'entity' and anchor.type ~= 'entity-bone' then return nil end

    local entity = tonumber(anchor.entity)
    if not entity or entity <= 0 then return nil end
    if anchor.type == 'entity-bone' and type(anchor.bone) ~= 'string' then return nil end

    descriptor.entity = entity
    descriptor.expectedModel = tonumber(anchor.model)
    descriptor.offsetX = offsetX
    descriptor.offsetY = offsetY
    descriptor.offsetZ = offsetZ
    descriptor.hasOffset = offsetX ~= 0.0 or offsetY ~= 0.0 or offsetZ ~= 0.0

    if anchor.type == 'entity' then return descriptor end

    descriptor.bone = anchor.bone
    if previous
        and previous.type == 'entity-bone'
        and previous.entity == entity
        and previous.bone == anchor.bone
    then
        descriptor.entityModel = previous.entityModel
        descriptor.boneIndex = previous.boneIndex
    end

    return descriptor
end

local function sendCurrentInteractions(force)
    local items = lib.getInteractions and select(1, lib.getInteractions()) or {}
    local screenItems = {}
    local nextWorldInteractions = {}
    local nextEntityReads = {}
    local previousWorldByKey = {}
    local nextWorldByKey = {}
    local nextDescriptorsByGroup = {}
    local screenKeys = {}

    for index = 1, #worldInteractions do
        local descriptor = worldInteractions[index]
        previousWorldByKey[descriptor.key] = descriptor
    end

    for index = 1, #items do
        local item = items[index]
        local keyUpper = type(item.key) == 'string' and item.key:upper() or ''

        if suppressed or (worldSuppressed and type(item.anchor) == 'table') then
            setPresentationState(item, false)
        elseif type(item.anchor) == 'table' then
            -- Anchored entries are projected even when they lose arbitration:
            -- they can appear as list rows or markers, never as a pressable
            -- prompt of their own.
            local descriptorKey = item.owner .. '\0' .. item.id
            local descriptor = prepareWorldInteraction(item, previousWorldByKey[descriptorKey])
            if descriptor then
                if descriptor.entity then
                    local reads = nextEntityReads[descriptor.entity]
                    if not reads then
                        reads = { offsets = {}, bones = {} }
                        nextEntityReads[descriptor.entity] = reads
                    end
                    descriptor.entityReads = reads

                    if descriptor.hasOffset then
                        local offsetReads
                        for offsetIndex = 1, #reads.offsets do
                            local offset = reads.offsets[offsetIndex]
                            if offset.x == descriptor.offsetX and offset.y == descriptor.offsetY
                                and offset.z == descriptor.offsetZ
                            then
                                offsetReads = offset
                                break
                            end
                        end
                        if not offsetReads then
                            offsetReads = {
                                x = descriptor.offsetX, y = descriptor.offsetY, z = descriptor.offsetZ,
                            }
                            reads.offsets[#reads.offsets + 1] = offsetReads
                        end
                        descriptor.offsetReads = offsetReads
                    end

                    if descriptor.bone then
                        local boneReads = reads.bones[descriptor.bone]
                        if not boneReads then
                            boneReads = {}
                            reads.bones[descriptor.bone] = boneReads
                        end
                        descriptor.boneReads = boneReads
                    end
                end
                descriptor.outrankedByScreen = not descriptor.blocked and screenKeys[keyUpper] == true
                nextWorldInteractions[#nextWorldInteractions + 1] = descriptor
                nextWorldByKey[descriptorKey] = true
                nextDescriptorsByGroup[descriptor.groupId] = descriptor
            elseif not previousWorldByKey[descriptorKey] then
                setPresentationState(item, false)
            end
        elseif item.active ~= false then
            screenKeys[keyUpper] = true
            screenItems[#screenItems + 1] = copyPresentationItem(item)
            setPresentationState(item, nuiReady)
        else
            screenKeys[keyUpper] = true
            setPresentationState(item, false)
        end
    end

    for index = 1, #worldInteractions do
        local descriptor = worldInteractions[index]
        if not nextWorldByKey[descriptor.key] then setWorldPresentationState(descriptor, false) end
    end

    worldInteractions = nextWorldInteractions
    worldEntityReads = nextEntityReads
    descriptorsByGroup = nextDescriptorsByGroup
    worldFrameDirty = true
    clearArray(lastFrameDescriptors)
    lastWorldCount = -1

    -- The registry drops a preference whose entry disappeared.
    local getPreference = lib._getInteractionPreference
    if type(getPreference) == 'function' then
        local owner, id = getPreference()
        preferenceKey = owner and (owner .. '\0' .. id) or nil
    end

    if #worldInteractions == 0 then
        if worldFrameVisible then hideWorldFrame() end
        applyReach(0)
    end

    if force or not presentationItemsEqual(screenItems, lastScreenItems) then
        lastScreenItems = screenItems
        send({ action = 'interaction:update', data = { items = screenItems } })
        if rebuildVisibleKeys then rebuildVisibleKeys() end
    end
    startWorldWorker()
end

local function refresh(force)
    if processing then
        refreshPending = true
        return
    end

    processing = true
    sendCurrentInteractions(force)
    processing = false

    while refreshPending do
        refreshPending = false
        processing = true
        sendCurrentInteractions(false)
        processing = false
    end
end

local function sendLayout(force)
    local safezone = tonumber(GetSafeZoneSize()) or 1.0
    local width, height = GetActiveScreenResolution()

    width = math_max(1, tonumber(width) or 1920)
    height = math_max(1, tonumber(height) or 1080)
    safezone = math_max(0.0, math_min(1.0, safezone))

    if not force
        and math_abs(safezone - lastSafezone) < 0.0005
        and width == lastWidth
        and height == lastHeight
    then
        return
    end

    lastSafezone = safezone
    lastWidth = width
    lastHeight = height

    local normalizedInset = (1.0 - safezone) * 0.5

    send({
        action = 'interaction:layout',
        data = {
            safezone = safezone,
            insetRight = math_floor((width * normalizedInset) + 0.5),
            insetBottom = math_floor((height * normalizedInset) + 0.5),
            screenWidth = width,
            screenHeight = height,
        },
    })
end

local function readEntityCoords(entity, reads)
    if reads.coordsStamp ~= readStamp then
        reads.coords = GetEntityCoords(entity)
        reads.coordsStamp = readStamp
    end
    return reads.coords
end

local function readEntityOffset(descriptor)
    local reads = descriptor.offsetReads
    if reads.stamp ~= readStamp then
        reads.coords = GetOffsetFromEntityInWorldCoords(
            descriptor.entity, descriptor.offsetX, descriptor.offsetY, descriptor.offsetZ
        )
        reads.stamp = readStamp
    end
    return reads.coords
end

local function resolveAnchor(descriptor)
    if descriptor.type == 'world' then
        return descriptor.x, descriptor.y, descriptor.z
    end

    local entity = descriptor.entity
    local reads = descriptor.entityReads
    if reads.existsStamp ~= readStamp then
        reads.exists = DoesEntityExist(entity)
        reads.existsStamp = readStamp
    end
    if not reads.exists then
        descriptor.entityModel = nil
        descriptor.boneIndex = nil
        descriptor.modelStamp = nil
        return nil
    end

    local entityModel = descriptor.modelSeen
    if not descriptor.modelStamp or frameStamp - descriptor.modelStamp >= MODEL_CHECK_FRAMES
        or frameStamp < descriptor.modelStamp
    then
        -- Keep each descriptor's existing model-check schedule. Only coalesce
        -- requests made in this pass, never extend the 15-pass freshness window.
        if reads.modelStamp ~= readStamp then
            reads.model = GetEntityModel(entity)
            reads.modelStamp = readStamp
        end
        entityModel = reads.model
        descriptor.modelSeen = entityModel
        descriptor.modelStamp = frameStamp
    end
    if descriptor.expectedModel and descriptor.expectedModel ~= entityModel then return nil end

    if descriptor.type == 'entity' then
        local coords
        if descriptor.hasOffset then
            coords = readEntityOffset(descriptor)
        else
            coords = readEntityCoords(entity, reads)
        end

        if not coords then return nil end
        return coords.x, coords.y, coords.z
    end

    local boneReads = descriptor.boneReads
    if descriptor.boneIndex == nil or descriptor.entityModel ~= entityModel then
        descriptor.entityModel = entityModel
        if boneReads.lookupStamp ~= readStamp then
            boneReads.index = GetEntityBoneIndexByName(entity, descriptor.bone)
            boneReads.lookupStamp = readStamp
        end
        local boneIndex = boneReads.index
        descriptor.boneIndex = boneIndex ~= -1 and boneIndex or nil
    end

    local boneIndex = descriptor.boneIndex
    if boneIndex == nil then return nil end

    if boneReads.positionStamp ~= readStamp or boneReads.positionIndex ~= boneIndex then
        boneReads.coords = GetEntityBonePosition_2(entity, boneIndex)
        boneReads.positionStamp = readStamp
        boneReads.positionIndex = boneIndex
    end
    local coords = boneReads.coords
    if not coords then return nil end

    if not descriptor.hasOffset then
        return coords.x, coords.y, coords.z
    end

    local entityCoords = readEntityCoords(entity, reads)
    local offsetCoords = readEntityOffset(descriptor)
    if not entityCoords or not offsetCoords then return coords.x, coords.y, coords.z end

    return coords.x + offsetCoords.x - entityCoords.x,
        coords.y + offsetCoords.y - entityCoords.y,
        coords.z + offsetCoords.z - entityCoords.z
end

local function projectPoint(x, y, z)
    local px, py, pz = proj.x, proj.y, proj.z
    local count = proj.count
    for index = 1, count do
        if px[index] == x and py[index] == y and pz[index] == z then
            return proj.on[index], proj.sx[index], proj.sy[index]
        end
    end
    local onScreen, screenX, screenY = World3dToScreen2d(x, y, z)
    count = count + 1
    proj.count = count
    px[count], py[count], pz[count] = x, y, z
    proj.on[count], proj.sx[count], proj.sy[count] = onScreen, screenX, screenY
    return onScreen, screenX, screenY
end

-- Returns a ped that exists, or nil. The cache can trail a respawn or model
-- swap by up to 100ms, so a stale handle falls back to PlayerPedId.
local function getPlayerPed()
    local ped = playerCache and playerCache.ped or nil
    if type(ped) == 'number' and ped > 0 and DoesEntityExist(ped) then return ped end
    ped = PlayerPedId()
    if type(ped) == 'number' and ped > 0 and DoesEntityExist(ped) then return ped end
    return nil
end

local function isFiniteNumber(value)
    return type(value) == 'number'
        and value == value
        and value ~= math_huge
        and value ~= -math_huge
end

local function readCoords(coords)
    return coords.x, coords.y, coords.z
end

local function finiteCoords(coords)
    if coords == nil then return nil end
    local kind = type(coords)
    local x, y, z
    if kind == 'vector3' or (kind == 'table' and getmetatable(coords) == nil) then
        x, y, z = coords.x, coords.y, coords.z
    else
        local ok
        ok, x, y, z = pcall(readCoords, coords)
        if not ok then return nil end
    end
    if not isFiniteNumber(x) or not isFiniteNumber(y) or not isFiniteNumber(z) then
        return nil
    end
    return x, y, z
end

local function acquireCluster(index)
    local cluster = clusters[index]
    if not cluster then
        cluster = { rows = {} }
        clusters[index] = cluster
    end
    cluster.count = 0
    cluster.selectedIndex = 1
    cluster.defaultIndex = 1
    cluster.choosable = false
    cluster.collapsed = false
    cluster.folded = 0
    cluster.shownCount = 0
    cluster.shownSelected = 1
    return cluster
end

local function getPlayerId()
    local pid = playerCache and playerCache.playerId
    if pid ~= nil then return pid end
    if cachedPlayerId == nil and _PlayerId then cachedPlayerId = _PlayerId() end
    return cachedPlayerId
end

-- True while the wheel may be taken: never over the pause menu or while the
-- player is free-aiming (weapon switching stays theirs).
local function canTakeWheel()
    if not wheelSupported then return false end
    if _IsPauseMenuActive and _IsPauseMenuActive() then return false end
    if _IsPlayerFreeAiming then
        local pid = getPlayerId()
        if pid ~= nil and _IsPlayerFreeAiming(pid) then return false end
    end
    return true
end

-- Returns -1 (up), 1 (down) or 0 after blocking the native wheel inputs.
local function readWheel()
    _DisableControlAction(0, 14, true)
    _DisableControlAction(0, 15, true)
    _DisableControlAction(0, 16, true)
    _DisableControlAction(0, 17, true)
    if not playerCache or playerCache.vehicle ~= 0 then
        _DisableControlAction(0, 99, true)
        _DisableControlAction(0, 115, true)
    end
    _DisableControlAction(0, 261, true)
    _DisableControlAction(0, 262, true)

    local delta = 0
    if _IsDisabledControlJustPressed(0, 15) or _IsDisabledControlJustPressed(0, 17)
        or _IsDisabledControlJustPressed(0, 241)
    then
        delta = delta - 1
    end
    if _IsDisabledControlJustPressed(0, 14) or _IsDisabledControlJustPressed(0, 16)
        or _IsDisabledControlJustPressed(0, 242)
    then
        delta = delta + 1
    end
    if invertScroll then delta = -delta end
    return delta
end

local function rowsShareKey(cluster)
    local rows = cluster.rows
    for left = 1, cluster.count - 1 do
        local keyUpper = rows[left].keyUpper
        for right = left + 1, cluster.count do
            if rows[right].keyUpper == keyUpper then return true end
        end
    end
    return false
end

local function rowIsActive(descriptor, preferred, stamp)
    if preferred and preferred.keyUpper == descriptor.keyUpper then
        return preferred == descriptor
    end
    return descriptor.reachStamp == stamp
end

local function demoteToMarker(descriptor, markerCount)
    descriptor.tier = 'marker'
    markerCount = markerCount + 1
    markerCandidates[markerCount] = descriptor
    return markerCount
end

local function clusterFocusScore(cluster, screenWidth, screenHeight)
    local rows = cluster.rows
    for rowIndex = 1, cluster.count do
        if rows[rowIndex].frameItem.holdActive then return -math_huge end
    end

    local dx = cluster.head.pixelX - (screenWidth * 0.5)
    local dy = cluster.head.pixelY - (screenHeight * 0.5)
    return math_sqrt((dx * dx) + (dy * dy))
end

local function orderClustersByFocus(screenWidth, screenHeight)
    for clusterIndex = 1, clusterCount do
        local cluster = clusters[clusterIndex]
        cluster.focusScore = clusterFocusScore(cluster, screenWidth, screenHeight)

        local position = clusterIndex
        while position > 1 and clusterOrder[position - 1].focusScore > cluster.focusScore do
            clusterOrder[position] = clusterOrder[position - 1]
            position = position - 1
        end
        clusterOrder[position] = cluster
    end
    clearArray(clusterOrder, clusterCount + 1)
end

local function claimReach(descriptor, owner, stamp, claimCount)
    local keyUpper = descriptor.keyUpper
    reachOwnerCluster[keyUpper] = owner
    reachOwnerStamp[keyUpper] = stamp
    descriptor.reachStamp = stamp
    descriptor.reachOwner = owner
    claimCount = claimCount + 1
    reachClaims[claimCount] = descriptor
    return claimCount
end

local function incumbentOwner(keyUpper, challenger, stamp, margin)
    if lastOwnerStamp[keyUpper] ~= stamp - 1 then return nil end

    local incumbent = descriptorsByGroup[lastOwnerGroup[keyUpper]]
    if not incumbent or incumbent.tier ~= 'prompt' or incumbent.clusterStamp ~= stamp then return nil end

    local home = incumbent.frameCluster
    if home == challenger or home.count == 0 then return nil end
    if home.focusScore - challenger.focusScore > margin then return nil end
    return incumbent
end

local function stageItem(frameCount, descriptor, item, pixelX, pixelY, centimetres, flags, group)
    frameCount = frameCount + 1
    worldFrameItems[frameCount] = item
    frameDescriptors[frameCount] = descriptor
    descriptor.framePixelX = pixelX
    descriptor.framePixelY = pixelY
    descriptor.frameCentimetres = centimetres
    descriptor.frameFlags = flags
    descriptor.frameGroup = group
    return frameCount
end

-- Returns frameCount, frameChanged, waitMs.
local function buildWorldFrame()
    local ped = getPlayerPed()
    if not ped then
        hideWorldFrame()
        return 0, false, IDLE_NEAR_WAIT_MS
    end

    local pedCoords = GetEntityCoords(ped)
    local pedX, pedY, pedZ = finiteCoords(pedCoords)
    if not pedX then
        hideWorldFrame()
        return 0, false, IDLE_NEAR_WAIT_MS
    end

    frameStamp = frameStamp + 1
    readStamp = readStamp + 1
    proj.count = 0
    local stamp = frameStamp
    -- A player-anchored list can reuse the reads just validated above. This
    -- expires with the pass, including after a respawn or cache fallback.
    local pedReads = worldEntityReads[ped]
    if pedReads then
        pedReads.exists, pedReads.existsStamp = true, readStamp
        pedReads.coords, pedReads.coordsStamp = pedCoords, readStamp
    end
    local now = GetGameTimer()
    frameNow = now
    local profiling = profile and profile.enabled
    if profiling then profile.enter('cortex-lib:world-anchors') end
    local screenWidth = lastWidth > 0 and lastWidth or 1920
    local screenHeight = lastHeight > 0 and lastHeight or 1080
    -- The NUI's --u and --ix in screen pixels (ui/core/kit.css).
    local unit = math_max(0.72, math_min(screenWidth, screenHeight) / 1080) * uiScale
    local promptUnit = unit * promptScale
    local duiState = worldDui ~= nil and worldDui.update(now, promptUnit) or false
    duiFeed = duiState ~= false
    if not duiFeed and duiMode then worldDui.clear(now) end
    if (duiState == 'draw') ~= duiMode then
        -- Hand every row to the other layer in full.
        duiMode = duiState == 'draw'
        worldFrameDirty = true
    end
    local promptCount, markerCount = 0, 0
    local anyInRange = false
    local anyHoldActive = false
    local nearestGap = math_huge

    -- 1. Project every anchor inside its outer range.
    for index = 1, #worldInteractions do
        local descriptor = worldInteractions[index]
        descriptor.worldIndex = index
        descriptor.tier = nil
        if descriptor.frameItem.holdActive then anyHoldActive = true end
        local x, y, z
        local culledUntil = descriptor.culledUntil
        if culledUntil and now >= descriptor.culledAt and now < culledUntil then
            -- Still provably out of range: count its shrinking gap only.
            local gap = descriptor.culledGap - (now - descriptor.culledAt) * CULL_SPEED_M_PER_MS
            if gap < nearestGap then nearestGap = gap end
        else
            descriptor.culledUntil = nil
            x, y, z = resolveAnchor(descriptor)
        end

        if x and isFiniteNumber(x) and isFiniteNumber(y) and isFiniteNumber(z) then
            local dx = pedX - x
            local dy = pedY - y
            local dz = pedZ - z
            local distanceSquared = (dx * dx) + (dy * dy) + (dz * dz)
            local promptSquared = descriptor.maxDistanceSquared
            local outer = descriptor.maxDistance
            if descriptor.promptStamp == stamp - 1 then
                promptSquared = descriptor.promptExitSquared
                outer = descriptor.promptExitDistance
            end
            local outerSquared = promptSquared
            if markersEnabled and descriptor.markerDistanceSquared > outerSquared then
                outerSquared = descriptor.markerDistanceSquared
                outer = descriptor.markerDistance
            end

            if distanceSquared <= outerSquared then
                anyInRange = true
                local inPromptRange = distanceSquared <= promptSquared
                if inPromptRange then descriptor.promptStamp = stamp end
                local onScreen, screenX, screenY = projectPoint(x, y, z)

                if onScreen
                    and isFiniteNumber(screenX) and isFiniteNumber(screenY)
                    and screenX >= 0.0 and screenX <= 1.0 and screenY >= 0.0 and screenY <= 1.0
                then
                    descriptor.screenX = screenX
                    descriptor.screenY = screenY
                    descriptor.pixelX = screenX * screenWidth
                    descriptor.pixelY = screenY * screenHeight
                    descriptor.distance = math_sqrt(distanceSquared)
                    descriptor.worldX, descriptor.worldY, descriptor.worldZ = x, y, z

                    local attended = false
                    if inPromptRange then
                        local wasAttended = descriptor.attendStamp == stamp - 1
                        attended = descriptor.alwaysPrompt or descriptor.frameItem.holdActive
                            or distanceSquared <= (wasAttended and PROMPT_NEAR_EXIT_SQUARED or PROMPT_NEAR_SQUARED)
                        if not attended then
                            local lookX = descriptor.pixelX - screenWidth * 0.5
                            local lookY = descriptor.pixelY - screenHeight * 0.5
                            local look = (wasAttended and PROMPT_LOOK_EXIT_RATIO or PROMPT_LOOK_RATIO) * screenHeight
                            attended = (lookX * lookX) + (lookY * lookY) <= look * look
                        end
                    end

                    if attended then
                        descriptor.attendStamp = stamp
                        descriptor.tier = 'prompt'
                        promptCount = promptCount + 1
                        promptCandidates[promptCount] = descriptor
                    else
                        descriptor.tier = 'marker'
                        markerCount = markerCount + 1
                        markerCandidates[markerCount] = descriptor
                    end
                end
            else
                local gap = math_sqrt(distanceSquared) - outer
                if gap < nearestGap then nearestGap = gap end
                local skipMs = math_min(CULL_MAX_MS, gap / CULL_SPEED_M_PER_MS)
                if skipMs >= 1 then
                    descriptor.culledAt = now
                    descriptor.culledUntil = now + skipMs
                    descriptor.culledGap = gap
                end
            end
        end
    end
    -- Promote in-range co-located entity siblings so look-cone enter/exit
    -- hysteresis never splits prompts anchored to the same vehicle/prop point.
    if promptCount > 0 and markerCount > 0 then
        local keptMarkers = 0
        for mIndex = 1, markerCount do
            local descriptor = markerCandidates[mIndex]
            local promoted = false
            if descriptor.promptStamp == stamp and descriptor.entity then
                for pIndex = 1, promptCount do
                    local head = promptCandidates[pIndex]
                    if head.entity == descriptor.entity then
                        local wx = descriptor.worldX - head.worldX
                        local wy = descriptor.worldY - head.worldY
                        local wz = descriptor.worldZ - head.worldZ
                        if (wx * wx) + (wy * wy) + (wz * wz) <= SAME_ENTITY_MERGE_SQUARED then
                            promoted = true
                            break
                        end
                    end
                end
            end
            if promoted then
                descriptor.attendStamp = stamp
                descriptor.tier = 'prompt'
                promptCount = promptCount + 1
                local slot = promptCount
                while slot > 1 and promptCandidates[slot - 1].worldIndex > descriptor.worldIndex do
                    promptCandidates[slot] = promptCandidates[slot - 1]
                    slot = slot - 1
                end
                promptCandidates[slot] = descriptor
            else
                keptMarkers = keptMarkers + 1
                markerCandidates[keptMarkers] = descriptor
            end
        end
        markerCount = keptMarkers
    end
    clearArray(promptCandidates, promptCount + 1)
    if profiling then
        profile.leave()
        profile.enter('cortex-lib:world-lists')
    end

    -- 2. Merge prompt-tier anchors into lists at the highest-ranked head.
    local mergeRadius = LIST_MERGE_RATIO * screenHeight
    local mergeSquared = mergeRadius * mergeRadius
    clusterCount = 0

    for index = 1, promptCount do
        local descriptor = promptCandidates[index]
        local target = nil

        for clusterIndex = 1, clusterCount do
            local cluster = clusters[clusterIndex]
            local head = cluster.head
            local dx = descriptor.pixelX - head.pixelX
            local dy = descriptor.pixelY - head.pixelY
            local merged = (dx * dx) + (dy * dy) <= mergeSquared
            if not merged and descriptor.entity and descriptor.entity == head.entity then
                local wx = descriptor.worldX - head.worldX
                local wy = descriptor.worldY - head.worldY
                local wz = descriptor.worldZ - head.worldZ
                merged = (wx * wx) + (wy * wy) + (wz * wz) <= SAME_ENTITY_MERGE_SQUARED
            end
            if merged then
                target = cluster
                break
            end
        end

        if not target then
            clusterCount = clusterCount + 1
            target = acquireCluster(clusterCount)
            target.head = descriptor
        end

        target.count = target.count + 1
        target.rows[target.count] = descriptor
        descriptor.frameCluster = target
        descriptor.clusterStamp = stamp
    end

    local keptClusters = 0
    for clusterIndex = 1, clusterCount do
        local cluster = clusters[clusterIndex]
        local rows = cluster.rows
        local kept = 0

        for rowIndex = 1, cluster.count do
            local descriptor = rows[rowIndex]
            if descriptor.outrankedByScreen then
                markerCount = demoteToMarker(descriptor, markerCount)
            else
                kept = kept + 1
                rows[kept] = descriptor
            end
        end

        clearArray(rows, kept + 1)
        cluster.count = kept
        if kept > 0 then
            cluster.head = rows[1]
            keptClusters = keptClusters + 1
            if keptClusters ~= clusterIndex then
                clusters[clusterIndex], clusters[keptClusters] = clusters[keptClusters], cluster
            end
        end
    end
    clusterCount = keptClusters

    orderClustersByFocus(screenWidth, screenHeight)
    local claimCount = 0

    for index = 1, #worldInteractions do
        local descriptor = worldInteractions[index]
        if descriptor.frameItem.holdActive and descriptor.tier ~= 'prompt' and descriptor.promptStamp == stamp
            and not descriptor.outrankedByScreen
            and reachOwnerStamp[descriptor.keyUpper] ~= stamp
        then
            claimCount = claimReach(descriptor, HELD_ELSEWHERE, stamp, claimCount)
        end
    end

    local hysteresis = REACH_HYSTERESIS_RATIO * screenHeight
    for orderIndex = 1, clusterCount do
        local cluster = clusterOrder[orderIndex]
        local rows = cluster.rows
        for rowIndex = 1, cluster.count do
            local descriptor = rows[rowIndex]
            if reachOwnerStamp[descriptor.keyUpper] ~= stamp then
                local incumbent = incumbentOwner(descriptor.keyUpper, cluster, stamp, hysteresis)
                if incumbent then
                    claimCount = claimReach(incumbent, incumbent.frameCluster, stamp, claimCount)
                else
                    claimCount = claimReach(descriptor, cluster, stamp, claimCount)
                end
            end
        end
    end

    local cellCount = 0
    for orderIndex = 1, clusterCount do
        local cluster = clusterOrder[orderIndex]
        local rows = cluster.rows
        local kept = 0

        for rowIndex = 1, cluster.count do
            local descriptor = rows[rowIndex]
            if reachOwnerCluster[descriptor.keyUpper] == cluster then
                kept = kept + 1
                rows[kept] = descriptor
            else
                markerCount = demoteToMarker(descriptor, markerCount)
            end
        end

        clearArray(rows, kept + 1)
        cluster.count = kept
        if kept > 0 then
            cluster.head = rows[1]
            cellCount = cellCount + 1
            cellOrder[cellCount] = cluster
        end
    end
    clearArray(cellOrder, cellCount + 1)

    keptClusters = 0
    for clusterIndex = 1, clusterCount do
        local cluster = clusters[clusterIndex]
        if cluster.count > 0 then
            keptClusters = keptClusters + 1
            if keptClusters ~= clusterIndex then
                clusters[clusterIndex], clusters[keptClusters] = clusters[keptClusters], cluster
            end
        end
    end
    clusterCount = keptClusters
    clearArray(markerCandidates, markerCount + 1)

    if duiFeed then worldDui.assign(now, cellOrder, cellCount) end

    local keptClaims = 0
    for claimIndex = 1, claimCount do
        local descriptor = reachClaims[claimIndex]
        local owner = descriptor.reachOwner
        if duiMode and owner ~= HELD_ELSEWHERE and not owner.cell then
            descriptor.reachStamp = nil
        else
            keptClaims = keptClaims + 1
            reachKeys[keptClaims] = descriptor.groupId
            if not descriptor.blocked then
                lastOwnerGroup[descriptor.keyUpper] = descriptor.groupId
                lastOwnerStamp[descriptor.keyUpper] = stamp
            end
        end
    end
    clearArray(reachClaims, claimCount + 1)
    applyReach(keptClaims)

    --    Focus: the list nearest the screen centre that has a real choice.
    local focused = nil
    local focusDistance = math_huge
    for clusterIndex = 1, clusterCount do
        local cluster = clusters[clusterIndex]
        cluster.choosable = cluster.count > 1 and rowsShareKey(cluster) and not (duiMode and not cluster.cell)
        for rowIndex = 1, cluster.count do
            if not cluster.rows[rowIndex].blocked then
                cluster.defaultIndex = rowIndex
                cluster.selectedIndex = rowIndex
                break
            end
        end
        if cluster.choosable then
            local dx = cluster.head.pixelX - (screenWidth * 0.5)
            local dy = cluster.head.pixelY - (screenHeight * 0.5)
            local distance = (dx * dx) + (dy * dy)
            if cluster.focusScore == -math_huge then distance = -1 end
            if distance < focusDistance then
                focused = cluster
                focusDistance = distance
            end
        end
    end

    local takesWheel = false
    local preferred = nil
    if focused then
        local rows = focused.rows
        local selected = focused.defaultIndex
        local holding = false
        for rowIndex = 1, focused.count do
            local descriptor = rows[rowIndex]
            if descriptor.key == selectedKey then selected = rowIndex end
            if descriptor.frameItem.holdActive then holding = true end
        end

        takesWheel = canTakeWheel()
        if takesWheel then
            local delta
            if fast.wheelDelta ~= nil then
                delta = fast.wheelDelta
                fast.wheelDelta = nil
            else
                delta = readWheel()
            end
            -- A hold in progress freezes the selection: scrolling cannot move
            -- a consumer's running hold onto a different row.
            if delta ~= 0 and not holding then
                local target = selected + delta
                while target >= 1 and target <= focused.count and rows[target].blocked do
                    target = target + delta
                end
                if target >= 1 and target <= focused.count then selected = target end
                expandedGroup = focused.head.groupId
                expandedUntil = now + LIST_EXPAND_MS
            end
        end
        fast.wheelDelta = nil

        focused.selectedIndex = selected
        selectedKey = rows[selected].key
        if selected ~= focused.defaultIndex then preferred = rows[selected] end
    else
        selectedKey = nil
    end
    worldListHint = focused ~= nil and takesWheel

    for clusterIndex = 1, clusterCount do
        local cluster = clusters[clusterIndex]
        local collapsible = false
        local folded = 0
        if cluster.choosable then
            local foldKey = cluster.rows[cluster.selectedIndex].keyUpper
            for rowIndex = 1, cluster.count do
                local descriptor = cluster.rows[rowIndex]
                if descriptor.frameItem.holdActive then
                    collapsible = false
                    break
                end
                if descriptor.keyUpper == foldKey then
                    if descriptor.collapsible then collapsible = true end
                    if rowIndex ~= cluster.selectedIndex then folded = folded + 1 end
                end
            end
        end
        if not collapsible or (expandedGroup == cluster.head.groupId and now < expandedUntil) then folded = 0 end
        cluster.folded = folded
        cluster.collapsed = folded > 0
    end

    -- Apply before presentation writes so the registry agrees this frame.
    applyPreference(preferred)
    if profiling then
        profile.leave()
        profile.enter('cortex-lib:world-stage')
    end

    -- 5. Stage prompt rows (list heads carry the anchor for the whole list).
    local frameCount = 0
    local needsEveryFrame = false

    for clusterIndex = 1, clusterCount do
        local cluster = clusters[clusterIndex]
        local head = cluster.head
        local pixelX = math_floor(head.pixelX + 0.5)
        local pixelY = math_floor(head.pixelY + 0.5)
        local centimetres = math_floor(head.distance * 100 + 0.5)
        local isFocused = cluster == focused and takesWheel
        local rowCount = (duiMode and not cluster.cell) and 0 or cluster.count
        needsEveryFrame = true

        local collapsed = cluster.collapsed == true and rowCount > 0
        local folded = collapsed and cluster.folded or 0
        local foldKey = collapsed and cluster.rows[cluster.selectedIndex].keyUpper or nil
        local shown, shownSelected = 0, 1
        for rowIndex = 1, rowCount do
            if frameCount >= MAX_WORLD_ITEMS then break end
            local descriptor = cluster.rows[rowIndex]
            local selected = rowIndex == cluster.selectedIndex
            if selected or descriptor.keyUpper ~= foldKey then
                shown = shown + 1
                if selected then shownSelected = shown end
                local item = descriptor.frameItem
                local active = rowIsActive(descriptor, preferred, stamp)

                item.tier = 'prompt'
                item.group = head.groupId
                item.x = head.screenX
                item.y = head.screenY
                item.distance = head.distance
                item.selected = selected
                item.active = active
                item.focused = isFocused
                item.fade = nil
                item.more = selected and folded > 0 and folded or nil

                local flags = (selected and 2 or 0) + (active and 4 or 0) + (isFocused and 8 or 0) + (selected and folded or 0) * 16
                frameCount = stageItem(frameCount, descriptor, item, pixelX, pixelY, centimetres, flags, head.groupId)
                descriptor.frameStamp = stamp
                -- Only the row that owns its key is visible (actionable).
                setWorldPresentationState(descriptor, active, descriptor.distance)
            end
        end
        cluster.shownCount = shown
        cluster.shownSelected = shownSelected
    end

    -- 6. Markers: merged, hidden under prompts, faded with distance.
    local markerHeadCount = 0
    if markersEnabled then
        local markerRadius = MARKER_MERGE_RATIO * screenHeight
        local markerSquared = markerRadius * markerRadius

        for index = 1, markerCount do
            if markerHeadCount >= MAX_WORLD_ITEMS then break end
            local descriptor = markerCandidates[index]
            local hidden = false

            for clusterIndex = 1, clusterCount do
                local head = clusters[clusterIndex].head
                local dx = descriptor.pixelX - head.pixelX
                local dy = descriptor.pixelY - head.pixelY
                if (dx * dx) + (dy * dy) <= mergeSquared then
                    hidden = true
                    break
                end
            end

            if not hidden then
                for headIndex = 1, markerHeadCount do
                    local head = markerHeads[headIndex]
                    local dx = descriptor.pixelX - head.pixelX
                    local dy = descriptor.pixelY - head.pixelY
                    if (dx * dx) + (dy * dy) <= markerSquared then
                        hidden = true
                        break
                    end
                end
            end

            if not hidden then
                markerHeadCount = markerHeadCount + 1
                markerHeads[markerHeadCount] = descriptor

                local span = descriptor.markerDistance - descriptor.maxDistance
                local near = 1.0
                if span > 0.0 and descriptor.distance > descriptor.maxDistance then
                    near = math_max(0.0, math_min(1.0, (descriptor.markerDistance - descriptor.distance) / span))
                end
                -- A new marker fades in over MARKER_FADE_IN_MS.
                if descriptor.markerStamp ~= stamp - 1 then descriptor.markerSince = now end
                descriptor.markerStamp = stamp
                local elapsed = now - descriptor.markerSince
                local fadeIn = math_min(1.0, elapsed / MARKER_FADE_IN_MS)
                local baseAlpha = 0.42 + near * 0.5

                local marker = nativeMarkers[markerHeadCount]
                if not marker then
                    marker = {}
                    nativeMarkers[markerHeadCount] = marker
                end
                marker.id, marker.owner = descriptor.id, descriptor.owner
                marker.descriptor = descriptor
                marker.x, marker.y, marker.z = descriptor.worldX, descriptor.worldY, descriptor.worldZ
                marker.distance, marker.fade = descriptor.distance, near
                marker.baseAlpha, marker.since = baseAlpha, descriptor.markerSince
                marker.fading = fadeIn < 1.0
                marker.alpha = baseAlpha * fadeIn
                marker.scale = math_max(0.96, math_min(1.02, 1.035 - descriptor.distance * 0.025))
            end
        end
    end
    clearArray(markerHeads, markerHeadCount + 1)
    clearArray(nativeMarkers, markerHeadCount + 1)
    local anyMarkerFading = drawMarkers(markerHeadCount, screenWidth, screenHeight, unit)

    -- Everything not presented as an actionable row is not visible.
    for index = 1, #worldInteractions do
        local descriptor = worldInteractions[index]
        if descriptor.frameStamp ~= stamp then setWorldPresentationState(descriptor, false) end
    end

    clearArray(worldFrameItems, frameCount + 1)
    clearArray(frameDescriptors, frameCount + 1)

    -- 'full' when the item set, flags or grouping changed; 'move' when only
    -- whole-pixel position or centimetre distance did; false when nothing.
    -- Pixel/centimetre resolution keeps idle bone sway and float noise from
    -- re-sending an identical frame to CEF; the sent values stay exact.
    local frameChanged = (worldFrameDirty or frameCount ~= lastWorldCount) and 'full' or false
    if not frameChanged then
        for index = 1, frameCount do
            local descriptor = frameDescriptors[index]
            if lastFrameDescriptors[index] ~= descriptor
                or descriptor.lastSentFlags ~= descriptor.frameFlags
                or descriptor.lastSentGroup ~= descriptor.frameGroup
            then
                frameChanged = 'full'
                break
            end
            if descriptor.lastSentPixelX ~= descriptor.framePixelX
                or descriptor.lastSentPixelY ~= descriptor.framePixelY
                or descriptor.lastSentCentimetres ~= descriptor.frameCentimetres
            then
                frameChanged = 'move'
            end
        end
    end

    local duiDrawnCount, nearBottom = 0, false
    if duiFeed then
        -- Content changes go to the DUI; positions are drawn here every frame.
        worldDui.publish(now, stamp, frameChanged == 'full', promptScale)
        if duiMode then
            duiDrawnCount, nearBottom = worldDui.draw(now, clusters, clusterCount, screenWidth, screenHeight, promptUnit, unit)
        end
    end

    -- Detect whether any drawn entity anchor moved since the previous full pass,
    -- so moving vehicles still update their draw origin every frame while
    -- stationary props/vehicles skip entity natives on fast draw frames.
    local drawnMoving = false
    for clusterIndex = 1, clusterCount do
        local head = clusters[clusterIndex].head
        if head.entity then
            if head.prevDrawnStamp == stamp - 1 then
                local mdx = head.worldX - head.prevDrawnX
                local mdy = head.worldY - head.prevDrawnY
                local mdz = head.worldZ - head.prevDrawnZ
                if (mdx * mdx) + (mdy * mdy) + (mdz * mdz) > 0.000225 then
                    drawnMoving = true
                end
            end
            head.prevDrawnX, head.prevDrawnY, head.prevDrawnZ = head.worldX, head.worldY, head.worldZ
            head.prevDrawnStamp = stamp
        end
    end
    for markerIndex = 1, markerHeadCount do
        local desc = nativeMarkers[markerIndex].descriptor
        if desc and desc.entity then
            if desc.prevDrawnStamp == stamp - 1 then
                local mdx = desc.worldX - desc.prevDrawnX
                local mdy = desc.worldY - desc.prevDrawnY
                local mdz = desc.worldZ - desc.prevDrawnZ
                if (mdx * mdx) + (mdy * mdy) + (mdz * mdz) > 0.000225 then
                    drawnMoving = true
                end
            end
            desc.prevDrawnX, desc.prevDrawnY, desc.prevDrawnZ = desc.worldX, desc.worldY, desc.worldZ
            desc.prevDrawnStamp = stamp
        end
    end

    if profiling then profile.leave() end

    local waitMs
    if needsEveryFrame or frameCount > 0 or markerHeadCount > 0 then
        -- Native markers are drawn this frame and must be drawn every frame.
        waitMs = 0
    elseif anyInRange then
        waitMs = MARKER_WAIT_MS
    elseif nearestGap > IDLE_FAR_GAP then
        waitMs = IDLE_FAR_WAIT_MS
    else
        waitMs = IDLE_NEAR_WAIT_MS
    end

    fast.wheelDelta = nil
    fast.passAt = now
    fast.waitMs = waitMs
    fast.frameCount = frameCount
    fast.clusterCount = duiDrawnCount
    fast.markerCount = markerHeadCount
    fast.focused = worldListHint
    fast.anyHold = anyHoldActive
    fast.markerFading = anyMarkerFading
    fast.nearBottom = nearBottom
    fast.drawnMoving = drawnMoving
    fast.width, fast.height = screenWidth, screenHeight

    return frameCount, frameChanged, waitMs
end

local function commitWorldFrame(frameCount, rebuildKeys)
    for index = 1, frameCount do
        local descriptor = frameDescriptors[index]
        descriptor.lastSentPixelX = descriptor.framePixelX
        descriptor.lastSentPixelY = descriptor.framePixelY
        descriptor.lastSentCentimetres = descriptor.frameCentimetres
        descriptor.lastSentFlags = descriptor.frameFlags
        descriptor.lastSentGroup = descriptor.frameGroup
        lastFrameDescriptors[index] = descriptor
    end

    clearArray(lastFrameDescriptors, frameCount + 1)
    lastWorldCount = frameCount
    worldFrameDirty = false
    if rebuildKeys and rebuildVisibleKeys then rebuildVisibleKeys() end
end

local function tryFastDrawFrame()
    if worldFrameDirty or refreshPending or suppressed or fast.waitMs ~= 0 then return false end
    if fast.nearBottom or fast.anyHold then return false end
    if fast.clusterCount == 0 and fast.markerCount == 0 then return false end

    local screenWidth = lastWidth > 0 and lastWidth or 1920
    local screenHeight = lastHeight > 0 and lastHeight or 1080
    if screenWidth ~= fast.width or screenHeight ~= fast.height then return false end

    local now = GetGameTimer()
    if now < fast.passAt or (now - fast.passAt) >= FAST_REBUILD_MS then return false end
    if expandedUntil > 0 and now >= expandedUntil then return false end

    local unit = math_max(0.72, math_min(screenWidth, screenHeight) / 1080) * uiScale
    local promptUnit = unit * promptScale
    if fast.clusterCount > 0 then
        if not duiMode or not worldDui or not worldDui.canFastDraw(now, promptUnit, promptScale, true) then return false end
    elseif fast.frameCount > 0 then
        return false
    elseif worldDui and duiFeed and not (duiMode and worldDui.canFastDraw(now, promptUnit, promptScale, false)) then
        return false
    end

    if fast.focused then
        if not canTakeWheel() then return false end
        local delta = readWheel()
        if delta ~= 0 then
            fast.wheelDelta = delta
            return false
        end
    end

    if fast.drawnMoving then
        readStamp = readStamp + 1
        if fast.clusterCount > 0 then
            for index = 1, worldDui.getPreparedCount() do
                local head = worldDui.getPreparedHead(index)
                if head and head.entity then
                    local x, y, z = resolveAnchor(head)
                    if not x then return false end
                    worldDui.setPreparedOrigin(index, x, y, z)
                end
            end
        end
        for index = 1, fast.markerCount do
            local marker = nativeMarkers[index]
            local desc = marker.descriptor
            if desc and desc.entity then
                local x, y, z = resolveAnchor(desc)
                if not x then return false end
                marker.x, marker.y, marker.z = x, y, z
            end
        end
    end

    frameNow = now
    if fast.markerCount > 0 then drawPreparedMarkers(fast.markerCount, now) end
    if fast.clusterCount > 0 then worldDui.drawPrepared() end
    return true
end

local function updateWorldFrame()
    if tryFastDrawFrame() then return 0 end

    processing = true
    local frameCount, frameChanged, waitMs = buildWorldFrame()

    local profiling = profile and profile.enabled
    if profiling then profile.enter('cortex-lib:world-send') end
    if frameCount > 0 then
        if duiMode then
            -- Drawn natively this pass, and the DUI has any content change.
            if nuiWorldShown then
                send(emptyWorldFrameMessage)
                nuiWorldShown = false
            end
            setListHint(worldListHint)
            if frameChanged then commitWorldFrame(frameCount, frameChanged == 'full') end
        elseif frameChanged == 'full' or not nuiWorldShown then
            setListHint(false)
            send(worldFrameMessage)
            nuiWorldShown = true
            commitWorldFrame(frameCount, true)
            lastMoveSentAt = frameNow
        elseif frameChanged == 'move' and (not lastMoveSentAt or frameNow < lastMoveSentAt
            or frameNow - lastMoveSentAt >= MOVE_SEND_INTERVAL_MS)
        then
            lastMoveSentAt = frameNow
            for index = 1, frameCount do
                local item = worldFrameItems[index]
                local base = (index - 1) * 3
                worldPositions[base + 1] = item.x
                worldPositions[base + 2] = item.y
                worldPositions[base + 3] = item.distance
            end
            clearArray(worldPositions, frameCount * 3 + 1)
            send(worldMoveMessage)
            commitWorldFrame(frameCount, false)
        end

        worldFrameVisible = true
    elseif worldFrameVisible then
        hideWorldFrame(true)
        worldFrameDirty = false
    else
        worldFrameDirty = false
    end
    if profiling then profile.leave() end
    processing = false

    -- Registry changes raised by this frame (the list preference) rebuild the
    -- descriptors only now, outside the frame that was using them.
    if refreshPending then refresh(false) end

    return waitMs
end

RegisterNUICallback('interactionReady', function(_, cb)
    nuiReady = true
    readPreferences()
    refresh(true)
    sendLayout(true)
    cb({ ok = true })
end)

AddEventHandler('cortex-lib:interaction:changed', function()
    refresh(false)
end)

local function updateSuppressed()
    local nextSuppressed = characterSelect or inventoryOpen
    if nextSuppressed == suppressed then return end
    suppressed = nextSuppressed
    refresh(true)
end

if type(AddStateBagChangeHandler) == 'function' then
    -- Fires before the bag applies the value, so read it from the argument.
    AddStateBagChangeHandler('cortexCharacterSelect', nil, function(bagName, _, value)
        if bagName ~= ('player:%s'):format(GetPlayerServerId(PlayerId())) then return end
        characterSelect = value == true
        updateSuppressed()
    end)

    AddStateBagChangeHandler('invOpen', nil, function(bagName, _, value)
        if bagName ~= ('player:%s'):format(GetPlayerServerId(PlayerId())) then return end
        inventoryOpen = value == true
        updateSuppressed()
    end)

    AddStateBagChangeHandler('cortexMinigame', nil, function(bagName, _, value)
        if bagName ~= ('player:%s'):format(GetPlayerServerId(PlayerId())) then return end
        local nextSuppressed = value == true
        if nextSuppressed == worldSuppressed then return end
        worldSuppressed = nextSuppressed
        refresh(true)
    end)
end

AddEventHandler('cortex-lib:settingChanged', function(key, value)
    if key == 'promptMarkers' then
        local nextMarkers = value ~= false
        if nextMarkers ~= markersEnabled then worldFrameDirty = true end
        markersEnabled = nextMarkers
    elseif key == 'invertScroll' then
        invertScroll = value == true
    elseif key == 'uiScale' then
        uiScale = percentScale(value)
    elseif key == 'promptScale' then
        promptScale = PROMPT_SCALES[value] or 1.0
    end
end)

AddEventHandler('onResourceStop', function(resourceName)
    if resourceName ~= GetCurrentResourceName() then return end
    started = false
    nuiReady = false
    lastScreenItems = nil
    hideWorldFrame()
    worldInteractions = {}
    worldEntityReads = {}
end)

CreateThread(function()
    while started do
        sendLayout(false)
        -- Settings preview/rollback may not raise settingChanged; a 1 s
        -- re-read keeps the renderer honest without a per-frame lookup.
        readPreferences()
        Wait(1000)
    end
end)

do
local IsRawKeyDown = type(IsRawKeyDown) == 'function' and IsRawKeyDown or nil
local hasRawKeySupport = IsRawKeyDown ~= nil and _IsNuiFocused ~= nil and _IsPauseMenuActive ~= nil
local PRESSED_POLL_MS = 33
local KEY_CODES = {
    SPACE = 0x20, SPACEBAR = 0x20, ENTER = 0x0D, RETURN = 0x0D, TAB = 0x09, ESC = 0x1B, ESCAPE = 0x1B,
    BACKSPACE = 0x08, BACK = 0x08, BKSP = 0x08, SHIFT = 0x10, LSHIFT = 0xA0, RSHIFT = 0xA1,
    CTRL = 0x11, CONTROL = 0x11, LCTRL = 0xA2, LCONTROL = 0xA2, RCTRL = 0xA3, RCONTROL = 0xA3,
    ALT = 0x12, MENU = 0x12, LALT = 0xA4, LMENU = 0xA4, RALT = 0xA5, RMENU = 0xA5,
    CAPS = 0x14, CAPSLOCK = 0x14, CAPITAL = 0x14, LEFT = 0x25, ARROWLEFT = 0x25, UP = 0x26, ARROWUP = 0x26,
    RIGHT = 0x27, ARROWRIGHT = 0x27, DOWN = 0x28, ARROWDOWN = 0x28, DELETE = 0x2E, DEL = 0x2E,
    INSERT = 0x2D, INS = 0x2D, HOME = 0x24, END = 0x23, PAGEUP = 0x21, PGUP = 0x21, PRIOR = 0x21,
    PAGEDOWN = 0x22, PGDN = 0x22, NEXT = 0x22, LMB = 0x01, MOUSE1 = 0x01, MOUSE_LEFT = 0x01,
    RMB = 0x02, MOUSE2 = 0x02, MOUSE_RIGHT = 0x02, MMB = 0x04, MOUSE3 = 0x04, MOUSE_MIDDLE = 0x04,
}
local SIDED_KEY_CODES = { LSHIFT = 0xA0, RSHIFT = 0xA1, LCTRL = 0xA2, RCTRL = 0xA3, LALT = 0xA4, RALT = 0xA5 }
local keyCodeCache = {}
local visibleKeyLabels, visibleKeyCodes, visibleKeySeen = {}, {}, {}
local visibleKeyCount = 0
local pressedKeys, lastPressedKeys = {}, {}
local lastPressedCount = 0
local pressedMessage = { action = 'interaction:pressed', data = { keys = pressedKeys } }
local pressedWorkerRunning = false

local function virtualKeyForToken(token)
    if #token == 1 then
        local byte = token:byte()
        if (byte >= 0x41 and byte <= 0x5A) or (byte >= 0x30 and byte <= 0x39) then return byte end
        return nil
    end
    local functionKey = tonumber(token:match('^F(%d%d?)$'))
    if functionKey and functionKey >= 1 and functionKey <= 24 then return 0x6F + functionKey end
    return KEY_CODES[token]
end

local function virtualKeysForLabel(label)
    local cached = keyCodeCache[label]
    if cached ~= nil then return cached end

    local codes = {}
    local side, modifier = label:match('^([LR])%s+(%a+)$')
    local numpadDigit = label:match('^NUM%a*%s*(%d)$')
    if side and SIDED_KEY_CODES[side .. modifier] then
        codes[1] = SIDED_KEY_CODES[side .. modifier]
    elseif numpadDigit then
        codes[1] = 0x60 + tonumber(numpadDigit)
    else
        for token in label:gmatch('[^%s%+]+') do
            local code = virtualKeyForToken(token)
            if not code then
                codes = false
                break
            end
            codes[#codes + 1] = code
        end
        if codes and #codes == 0 then codes = false end
    end

    keyCodeCache[label] = codes
    return codes
end

local function trackVisibleKey(count, key)
    if type(key) ~= 'string' then return count end
    local label = key:upper():match('^%s*(.-)%s*$')
    if label == '' or visibleKeySeen[label] then return count end
    visibleKeySeen[label] = true
    local codes = virtualKeysForLabel(label)
    if codes == false then return count end
    count = count + 1
    visibleKeyLabels[count] = label
    visibleKeyCodes[count] = codes
    return count
end

local function allKeysDown(codes)
    for index = 1, #codes do
        if not IsRawKeyDown(codes[index]) then return false end
    end
    return true
end

local function publishPressedKeys(downCount)
    local changed = downCount ~= lastPressedCount
    if not changed then
        for index = 1, downCount do
            if pressedKeys[index] ~= lastPressedKeys[index] then
                changed = true
                break
            end
        end
    end
    if not changed then return end

    clearArray(pressedKeys, downCount + 1)
    for index = 1, downCount do lastPressedKeys[index] = pressedKeys[index] end
    clearArray(lastPressedKeys, downCount + 1)
    lastPressedCount = downCount

    send(pressedMessage)
    local mirrorToWorldDui = rawget(lib, '_interactionDuiMirror')
    if type(mirrorToWorldDui) == 'function' then mirrorToWorldDui(pressedMessage) end
end

local function pollPressedKeys()
    local downCount = 0
    if visibleKeyCount > 0 and not _IsNuiFocused() and not _IsPauseMenuActive() then
        for index = 1, visibleKeyCount do
            if allKeysDown(visibleKeyCodes[index]) then
                downCount = downCount + 1
                pressedKeys[downCount] = visibleKeyLabels[index]
            end
        end
    end
    publishPressedKeys(downCount)
    return visibleKeyCount > 0
end

local function startPressedKeyWorker()
    if pressedWorkerRunning or not hasRawKeySupport or not started or not nuiReady or visibleKeyCount == 0 then return end
    pressedWorkerRunning = true
    CreateThread(function()
        while started and nuiReady and pollPressedKeys() do
            Wait(PRESSED_POLL_MS)
        end
        if lastPressedCount > 0 then publishPressedKeys(0) end
        pressedWorkerRunning = false
    end)
end

rebuildVisibleKeys = function()
    if not hasRawKeySupport then return end
    local count = 0
    for label in pairs(visibleKeySeen) do visibleKeySeen[label] = nil end

    if not suppressed then
        local screenItems = lastScreenItems
        if screenItems then
            for index = 1, #screenItems do
                count = trackVisibleKey(count, screenItems[index].key)
            end
        end
        if worldFrameVisible then
            for index = 1, #worldFrameItems do
                local item = worldFrameItems[index]
                if item.active then count = trackVisibleKey(count, item.key) end
            end
        end
    end

    clearArray(visibleKeyLabels, count + 1)
    clearArray(visibleKeyCodes, count + 1)
    visibleKeyCount = count
    if count > 0 then
        startPressedKeyWorker()
    elseif lastPressedCount > 0 then
        publishPressedKeys(0)
    end
end
end

startWorldWorker = function()
    if worldWorkerRunning or not started or not nuiReady or #worldInteractions == 0 then return end
    worldWorkerRunning = true
    CreateThread(function()
        while started and nuiReady and #worldInteractions > 0 do
            Wait(updateWorldFrame())
        end
        worldWorkerRunning = false
    end)
end
