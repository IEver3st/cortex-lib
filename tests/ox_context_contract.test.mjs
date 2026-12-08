import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import test from 'node:test';

const testDir = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.join(testDir, '..');
const read = (...parts) => readFileSync(path.join(rootDir, ...parts), 'utf8').replace(/\r\n/g, '\n');

const jsSource = read('ui', 'surfaces', 'ox-context.js');
const cssSource = read('ui', 'surfaces', 'ox-context.css');
const contextLuaPath = path.join(rootDir, 'imports', 'actionContext', 'client.lua');
const bridgeLuaPath = path.join(rootDir, 'oxbridge', 'context.lua');

function loadOxContextModule() {
    const win = {
        CortexKit: {
            usePrefs: () => ({ showPercent: true, controlHints: true })
        }
    };
    const ReactMock = {
        createElement: (type, props, ...children) => ({ type, props, children }),
        useState: (init) => [typeof init === 'function' ? init() : init, () => {}],
        useEffect: () => {},
        useLayoutEffect: () => {},
        useCallback: (fn) => fn,
        useRef: (val) => ({ current: val })
    };
    Function('window', 'React', jsSource)(win, ReactMock);
    return win.CortexOxContext;
}

test('ox-context.js exports window.CortexOxContext surface and pure helpers', () => {
    const mod = loadOxContextModule();
    assert.ok(mod && typeof mod.Surface === 'function', 'Surface component must be exported');
    assert.equal(typeof mod.normalize, 'function');
    assert.equal(typeof mod.normalizeOption, 'function');
    assert.equal(typeof mod.normalizeMetadata, 'function');
    assert.equal(typeof mod.parseInlineMarkdown, 'function');
    assert.equal(typeof mod.sanitizeUrl, 'function');
    assert.equal(typeof mod.resolveColorScheme, 'function');
    assert.equal(typeof mod.findNextRow, 'function');
});

test('normalize handles array and dictionary options, icons, arrows, and bounds', () => {
    const mod = loadOxContextModule();

    const dictCtx = mod.normalize({
        id: 'garage',
        title: 'Garage Menu',
        menu: 'main_menu',
        canClose: false,
        options: {
            'Zebra Action': { description: 'Last alphabetically', event: 'test:z' },
            'Alpha Action': { icon: ['fas', 'car'], iconColor: 'teal', menu: 'sub_alpha' },
            'Middle Info': { title: 'Custom Title', readOnly: true, arrow: true, menu: 'ignored_arrow', progress: 140 },
            'No Arrow Sub': { menu: 'hidden_arrow', arrow: false },
            '__proto__': { title: 'Poison' }
        }
    });

    assert.equal(dictCtx.id, 'garage');
    assert.equal(dictCtx.menu, 'main_menu');
    assert.equal(dictCtx.canClose, false);
    assert.equal(dictCtx.options.length, 4);
    assert.deepEqual(
        dictCtx.options.map(o => o.title),
        ['Alpha Action', 'Custom Title', 'No Arrow Sub', 'Zebra Action'],
        'dictionary options must sort alphabetically and fall back to key for missing title'
    );
    assert.equal(dictCtx.options[0].icon, 'fas fa-car');
    assert.equal(dictCtx.options[0].iconColor, 'var(--success)');
    assert.equal(dictCtx.options[0].arrow, true, 'submenu implies arrow unless arrow === false');
    assert.equal(dictCtx.options[0].actionable, true);
    assert.equal(dictCtx.options[1].progress, 100, 'progress must clamp at 100');
    assert.equal(dictCtx.options[1].actionable, false, 'readOnly items must never be actionable');
    assert.equal(dictCtx.options[2].arrow, false, 'explicit arrow=false suppresses submenu chevron');

    const arrayCtx = mod.normalize({
        id: 'arr',
        title: 'Order Check',
        options: [
            { title: 'Second', icon: 'nui://ox_inventory/web/images/water.png', iconAnimation: 'beat-fade' },
            { title: 'First', disabled: true, progress: -10, iconColor: 'expression(alert(1))' }
        ]
    });
    assert.deepEqual(arrayCtx.options.map(o => o.title), ['Second', 'First']);
    assert.equal(arrayCtx.options[0].icon, null);
    assert.equal(arrayCtx.options[0].iconImage, 'https://cfx-nui-ox_inventory/web/images/water.png');
    assert.equal(arrayCtx.options[0].iconAnimation, 'beatFade');
    assert.equal(arrayCtx.options[1].progress, 0);
    assert.equal(arrayCtx.options[1].iconColor, null, 'unsafe CSS color must be stripped');
});

test('sanitizeUrl allows http/https/nui and blocks unsafe protocols and path traversal', () => {
    const mod = loadOxContextModule();
    assert.equal(mod.sanitizeUrl('https://example.com/a.png'), 'https://example.com/a.png');
    assert.equal(mod.sanitizeUrl('http://localhost:3000/img.webp'), 'http://localhost:3000/img.webp');
    assert.equal(mod.sanitizeUrl('nui://ox_inventory/web/images/burger.png'), 'https://cfx-nui-ox_inventory/web/images/burger.png');

    for (const bad of [
        'javascript:alert(1)',
        'data:image/svg+xml,<svg/>',
        'file:///etc/passwd',
        'nui://pkg/../secret.png',
        'https://example.com/a"b.png',
        'https://example.com/space here.png',
        '/relative/path.png'
    ]) {
        assert.equal(mod.sanitizeUrl(bad), null, `must reject unsafe url: ${bad}`);
    }
});

test('normalizeMetadata supports string, string[], object[], and dictionary forms', () => {
    const mod = loadOxContextModule();

    assert.deepEqual(mod.normalizeMetadata('Simple detail'), [
        { text: 'Simple detail', label: null, value: null, progress: null, colorScheme: null }
    ]);

    assert.deepEqual(mod.normalizeMetadata(['Line A', 'Line B']).map(m => m.text), ['Line A', 'Line B']);

    const objArr = mod.normalizeMetadata([
        { label: 'Fuel', value: '82%', progress: 82, colorScheme: 'green.6' },
        { label: 'Ammo', value: 0, progress: 0 }
    ]);
    assert.equal(objArr.length, 2);
    assert.equal(objArr[0].label, 'Fuel');
    assert.equal(objArr[0].progress, 82);
    assert.equal(objArr[0].colorScheme, 'green.6');
    assert.equal(objArr[1].value, '0');
    assert.equal(objArr[1].progress, 0);

    const dictMeta = mod.normalizeMetadata({ Plate: 'CORTEX1', Engine: '94%', __proto__: 'bad' });
    assert.deepEqual(dictMeta.map(m => [m.label, m.value]), [
        ['Engine', '94%'],
        ['Plate', 'CORTEX1']
    ]);
});

test('parseInlineMarkdown safely tokenizes newlines, bold, italic, and code without HTML', () => {
    const mod = loadOxContextModule();
    const tokens = mod.parseInlineMarkdown('Pay **$500** for *repair* using `wrench_kit`\n<script>alert(1)</script>');
    assert.deepEqual(tokens, [
        { type: 'text', value: 'Pay ' },
        { type: 'bold', value: '$500' },
        { type: 'text', value: ' for ' },
        { type: 'italic', value: 'repair' },
        { type: 'text', value: ' using ' },
        { type: 'code', value: 'wrench_kit' },
        { type: 'br' },
        { type: 'text', value: '<script>alert(1)</script>' }
    ]);

    const snake = mod.parseInlineMarkdown('item_name_here stays plain');
    assert.deepEqual(snake, [{ type: 'text', value: 'item_name_here stays plain' }]);
});

test('resolveColorScheme maps Mantine/semantic schemes and safe colors to Cortex tones', () => {
    const mod = loadOxContextModule();
    assert.deepEqual(mod.resolveColorScheme('green.6'), { tone: 'success', customColor: null });
    assert.deepEqual(mod.resolveColorScheme('red'), { tone: 'error', customColor: null });
    assert.deepEqual(mod.resolveColorScheme('orange.5'), { tone: 'warning', customColor: null });
    assert.deepEqual(mod.resolveColorScheme('cyan'), { tone: 'info', customColor: null });
    assert.deepEqual(mod.resolveColorScheme('#a1b2c3'), { tone: 'accent', customColor: '#a1b2c3' });
    assert.deepEqual(mod.resolveColorScheme('invalid;color'), { tone: 'accent', customColor: null });
});

test('findNextRow skips disabled and static readOnly rows but allows inspecting readOnly metadata rows', () => {
    const mod = loadOxContextModule();
    const opts = [
        { disabled: false, actionable: true, metadata: [] },
        { disabled: true, actionable: false, metadata: [{ text: 'Hidden' }] },
        { disabled: false, actionable: false, readOnly: true, metadata: [] },
        { disabled: false, actionable: false, readOnly: true, metadata: [{ label: 'Fuel', value: '80%' }] },
        { disabled: false, actionable: true, metadata: [] }
    ];
    assert.equal(mod.findNextRow(opts, 0, 1, true), 3, 'skips disabled and static readOnly, lands on inspectable readOnly');
    assert.equal(mod.findNextRow(opts, 3, 1, true), 4);
    assert.equal(mod.findNextRow(opts, 4, 1, true), 0, 'wraps around to start');
    assert.equal(mod.findNextRow(opts, 4, 1, false), -1, 'non-wrapping stops at end');
    assert.equal(mod.findNextRow([{ disabled: true, actionable: false }], 0, 1, true), -1);
    assert.equal(mod.findNextRow([], 0, 1, true), -1);
});

test('NUI security, messaging, and Cortex Design DNA contracts hold for ox-context JS and CSS', () => {
    // JS boundary checks
    assert.doesNotMatch(jsSource, /\bfetch\(/, 'must use shared nuiPost transport, never raw fetch');
    assert.doesNotMatch(jsSource, /dangerouslySetInnerHTML|innerHTML/, 'must never inject raw HTML');
    for (const route of ['cortex_ox_context_select', 'cortex_ox_context_back', 'cortex_ox_context_close']) {
        assert.match(jsSource, new RegExp(`nuiPost\\('${route}',[\\s\\S]{0,160}?session[\\s\\S]{0,80}?revision`),
            `${route} must echo session and revision`);
    }
    assert.match(jsSource, /oxContextOpen/);
    assert.match(jsSource, /oxContextClose/);
    assert.match(jsSource, /usePrefs/);
    assert.match(jsSource, /useModalFocus/);

    // CSS Cortex Design DNA checks
    const strippedCss = cssSource.replace(/@media[^{]*\{/g, '').replace(/\b0px\b/g, '');
    assert.doesNotMatch(
        strippedCss,
        /gradient|backdrop-filter|outline:|#[0-9a-f]{3,8}\b|\d+px/i,
        'ox-context.css must use canonical tokens and --u only (no gradients, blur, outlines, raw hex, or raw px)'
    );
    assert.match(cssSource, /\.cx-oxctx-row\.is-active\.is-actionable\s*\{\s*background:\s*var\(--paper\);\s*color:\s*var\(--ink\);/);
    assert.match(cssSource, /@media \(prefers-reduced-motion: reduce\)/);
    assert.match(cssSource, /html\[data-cx-motion='reduced'\]/);
    assert.match(cssSource, /html\[data-cx-hints='off'\]/);
});

test('Lua runtime lifecycle and oxbridge/context.lua contract pass under Lua 5.4', (t) => {
    const luaBin = ['lua5.4', 'lua'].find(bin => {
        const probe = spawnSync(bin, ['-v'], { encoding: 'utf8' });
        return !probe.error && probe.status === 0;
    });
    if (!luaBin) {
        t.skip('lua 5.4 runtime not available in PATH');
        return;
    }

    const luaScript = `
local contextPath = ${JSON.stringify(contextLuaPath)}
local bridgePath = ${JSON.stringify(bridgeLuaPath)}

local invoking = 'qbx_garages'
local callbacks = {}
local events = {}
local messages = {}
local triggeredEvents = {}
local triggeredServerEvents = {}
local focusHistory = {}
local generation = 0
local modalSurface = nil
local modalSession = nil
local modalClosers = {}
local exported = {}

function GetCurrentResourceName() return 'cortex-lib' end
function GetInvokingResource() return invoking end
function RegisterNUICallback(name, fn) callbacks[name] = fn end
function AddEventHandler(name, fn)
    events[name] = events[name] or {}
    events[name][#events[name] + 1] = fn
end
function SendNUIMessage(msg) messages[#messages + 1] = msg end
function SetNuiFocus(hasFocus, hasCursor) focusHistory[#focusHistory + 1] = { hasFocus, hasCursor } end
function SetNuiFocusKeepInput() end
function TriggerEvent(name, ...) triggeredEvents[#triggeredEvents + 1] = { name = name, args = { ... } } end
function TriggerServerEvent(name, ...) triggeredServerEvents[#triggeredServerEvents + 1] = { name = name, args = { ... } } end
function exports(name, fn) exported[name] = fn end

local function fireEvent(name, ...)
    for _, fn in ipairs(events[name] or {}) do fn(...) end
end

local function funcref(fn)
    return setmetatable({}, {
        __index = function() error('Cannot index a funcref') end,
        __call = function(_, ...) return fn(...) end,
    })
end

lib = {
    _acquireModal = function(surface)
        if modalSurface and modalClosers[modalSurface] then
            local prevSurface, prevGen = modalSurface, modalSession
            modalSurface, modalSession = nil, nil
            modalClosers[prevSurface](prevGen, 'replaced')
        end
        generation = generation + 1
        modalSurface = surface
        modalSession = generation
        return generation
    end,
    _focusModal = function(surface, session)
        if modalSurface ~= surface or modalSession ~= session then return false end
        focusHistory[#focusHistory + 1] = { 'focus', session }
        return true
    end,
    _matchesModal = function(surface, session, supplied)
        return modalSurface == surface and modalSession == session and supplied == session
    end,
    _releaseModal = function(surface, session)
        if modalSurface ~= surface or modalSession ~= session then return false end
        modalSurface, modalSession = nil, nil
        focusHistory[#focusHistory + 1] = { 'release', session }
        return true
    end,
    _registerModalSurface = function(surface, closer)
        modalClosers[surface] = closer
    end,
}

local api = assert(dofile(contextPath))

-- 1. Single + dictionary options + funcref callbacks + focus release before onSelect
local selectOrder = {}
local backCalled = 0
local exitCalled = 0
local ok, err = api.registerActionContext({
    id = 'garage_main',
    title = 'Legion Garage',
    onExit = funcref(function() exitCalled = exitCalled + 1 end),
    options = {
        ['Zed Store'] = {
            description = 'Park current vehicle',
            onSelect = funcref(function(args)
                -- Must ALREADY have released modal focus before onSelect runs!
                assert(modalSurface == nil, 'modal must be released before onSelect executes')
                assert(api.getOpenActionContext() == nil, 'open context must be nil during onSelect')
                selectOrder[#selectOrder + 1] = args.action
            end),
            event = 'garage:clientPark',
            serverEvent = 'garage:serverPark',
            args = { action = 'park' },
        },
        ['Alpha Submenu'] = {
            icon = { 'fas', 'car' },
            iconColor = 'teal',
            menu = 'garage_sub',
            metadata = { Plate = 'ABC123', Fuel = 88 },
        },
        ['Disabled Row'] = {
            disabled = true,
            onSelect = function() error('disabled row must never fire') end,
        },
        ['ReadOnly Row'] = {
            readOnly = true,
            onSelect = function() error('readOnly row must never fire') end,
            metadata = { { label = 'Health', value = '100%', progress = 100, colorScheme = 'green' } },
        },
        ['No Action Row'] = {
            description = 'Pure info row',
        },
    },
})
assert(ok == true, 'registerActionContext failed: ' .. tostring(err))

assert(api.registerActionContext({
    id = 'garage_sub',
    title = 'Vehicle List',
    menu = 'garage_main',
    canClose = false,
    onBack = funcref(function() backCalled = backCalled + 1 end),
    options = {
        { title = 'Sultan RS', progress = 75, colorScheme = 'yellow', onSelect = function() end },
    },
}))

assert(api.showActionContext('garage_main') == true)
assert(api.getOpenActionContext() == 'garage_main')
local openMsg = messages[#messages]
assert(openMsg.action == 'oxContextOpen')
-- Dictionary sorted alphabetically: Alpha Submenu, Disabled Row, No Action Row, ReadOnly Row, Zed Store
assert(openMsg.data.options[1].title == 'Alpha Submenu')
assert(openMsg.data.options[1].icon == 'fas fa-car')
assert(openMsg.data.options[1].arrow == true)
assert(openMsg.data.options[2].title == 'Disabled Row' and openMsg.data.options[2].disabled == true)
assert(openMsg.data.options[3].title == 'No Action Row' and openMsg.data.options[3].actionable == false)
assert(openMsg.data.options[4].title == 'ReadOnly Row' and openMsg.data.options[4].readOnly == true)
assert(openMsg.data.options[5].title == 'Zed Store' and openMsg.data.options[5].actionable == true)

local s1, r1 = openMsg.data.session, openMsg.data.revision
local reply
-- Forged disabled / readOnly / no-action clicks must be refused by Lua
callbacks.cortex_ox_context_select({ id = 'garage_main', session = s1, revision = r1, index = 2 }, function(r) reply = r end)
assert(reply.ok == false and reply.error == 'option_disabled')
callbacks.cortex_ox_context_select({ id = 'garage_main', session = s1, revision = r1, index = 4 }, function(r) reply = r end)
assert(reply.ok == false and reply.error == 'option_readonly')
callbacks.cortex_ox_context_select({ id = 'garage_main', session = s1, revision = r1, index = 3 }, function(r) reply = r end)
assert(reply.ok == false and reply.error == 'no_action')

-- Navigate into submenu: must reuse session, not call onExit
callbacks.cortex_ox_context_select({ id = 'garage_main', session = s1, revision = r1, index = 1 }, function(r) reply = r end)
assert(reply.ok == true and reply.navigate == 'garage_sub')
assert(api.getOpenActionContext() == 'garage_sub')
assert(exitCalled == 0, 'submenu navigation must not trigger onExit')
local subMsg = messages[#messages]
assert(subMsg.data.session == s1, 'submenu navigation must reuse active modal session')
assert(subMsg.data.revision > r1, 'revision must increment on navigation')

-- canClose = false refuses NUI close
callbacks.cortex_ox_context_close({ id = 'garage_sub', session = subMsg.data.session, revision = subMsg.data.revision }, function(r) reply = r end)
assert(reply.ok == false and reply.error == 'close_not_allowed')
assert(api.getOpenActionContext() == 'garage_sub')

-- Back button calls onBack and returns to parent menu
callbacks.cortex_ox_context_back({ id = 'garage_sub', session = subMsg.data.session, revision = subMsg.data.revision }, function(r) reply = r end)
assert(reply.ok == true and reply.back == 'garage_main')
assert(backCalled == 1)
assert(api.getOpenActionContext() == 'garage_main')

-- Select actionable item: closes, releases modal FIRST, then fires onSelect + event + serverEvent
local backMsg = messages[#messages]
callbacks.cortex_ox_context_select({ id = 'garage_main', session = backMsg.data.session, revision = backMsg.data.revision, index = 5 }, function(r) reply = r end)
assert(reply.ok == true and reply.close == true)
assert(selectOrder[1] == 'park')
assert(#triggeredEvents == 1 and triggeredEvents[1].name == 'garage:clientPark')
assert(#triggeredServerEvents == 1 and triggeredServerEvents[1].name == 'garage:serverPark')

-- hideActionContext(true) runs onExit; hideActionContext(false) does not
assert(api.showActionContext('garage_main') == true)
assert(api.hideActionContext(false) == 'garage_main')
assert(exitCalled == 0)
assert(api.showActionContext('garage_main') == true)
assert(api.hideActionContext(true) == 'garage_main')
assert(exitCalled == 1)

-- Modal replacement closes open context and invokes onExit
assert(api.showActionContext('garage_main') == true)
assert(api.getOpenActionContext() == 'garage_main')
local prevExits = exitCalled
lib._acquireModal('alert')
assert(api.getOpenActionContext() == nil, 'modal replacement must close open context')
assert(exitCalled == prevExits + 1, 'modal replacement must invoke onExit')
lib._releaseModal('alert', modalSession)

-- Dynamic parent registration inside onBack + stale session/revision rejection
assert(api.registerActionContext({
    id = 'dyn_child',
    title = 'Dynamic Child',
    menu = 'dyn_parent',
    onBack = function()
        api.registerActionContext({
            id = 'dyn_parent',
            title = 'Dynamic Parent',
            options = { { description = 'Description only row' } },
        })
    end,
    options = { { title = 'Item', onSelect = function() end } },
}))
assert(api.showActionContext('dyn_child') == true)
local dynMsg = messages[#messages]
callbacks.cortex_ox_context_select({ id = 'dyn_child', session = dynMsg.data.session, revision = dynMsg.data.revision - 1, index = 1 }, function(r) reply = r end)
assert(reply.ok == false and reply.error == 'stale_session', 'stale revision must be rejected')
callbacks.cortex_ox_context_back({ id = 'dyn_child', session = dynMsg.data.session, revision = dynMsg.data.revision }, function(r) reply = r end)
assert(reply.ok == true and api.getOpenActionContext() == 'dyn_parent', 'onBack dynamic parent registration must open seamlessly')
assert(api.hideActionContext(false) == 'dyn_parent')

-- Resource stop cleanup closes open context and deletes owner contexts
assert(api.showActionContext('garage_main') == true)
fireEvent('onClientResourceStop', 'qbx_garages')
assert(api.getOpenActionContext() == nil, 'stopping owner resource must close open context')
local showAfterStop, stopErr = api.showActionContext('garage_main')
assert(showAfterStop == false and stopErr == 'not_found', 'stopping owner resource must delete registered contexts')

-- 2. Test oxbridge/context.lua with Frozen OxBridge Contract
local bridgeReady = true
local bridgeExports = {}
local fallbackCalls = {}
OxBridge = {
    ready = function(domain) return domain == 'context' and bridgeReady end,
    define = function(domain, name, fn)
        assert(domain == 'context')
        bridgeExports[name] = fn
    end,
    fallback = function(name, ...)
        fallbackCalls[#fallbackCalls + 1] = { name = name, args = { ... } }
        return 'fallback:' .. name
    end,
    normalizeIcon = function(icon)
        if type(icon) == 'string' and icon:sub(1, 8) == 'https://' then
            return nil, icon
        end
        if type(icon) == 'table' then
            return icon[1] .. ' fa-' .. icon[2], nil
        end
        return icon, nil
    end,
    safeColor = function(color)
        if color == 'red' then return 'var(--error)' end
        return nil
    end,
}

dofile(bridgePath)
assert(type(bridgeExports.registerContext) == 'function')
assert(type(bridgeExports.showContext) == 'function')
assert(type(bridgeExports.hideContext) == 'function')
assert(type(bridgeExports.getOpenContextMenu) == 'function')

-- Batch array registration through bridge
invoking = 'ox_shop'
assert(bridgeExports.registerContext({
    {
        id = 'shop_root',
        title = '24/7 Market',
        options = {
            { title = 'Water', icon = 'https://cdn.example/water.png', iconColor = 'red', menu = 'shop_drinks' },
        },
    },
    {
        id = 'shop_drinks',
        title = 'Drinks',
        menu = 'shop_root',
        options = { { title = 'Cola', onSelect = function() end } },
    },
}) == true)

assert(bridgeExports.showContext('shop_root') == true)
assert(bridgeExports.getOpenContextMenu() == 'shop_root')
local shopMsg = messages[#messages]
assert(shopMsg.data.options[1].iconImage == 'https://cdn.example/water.png')
assert(shopMsg.data.options[1].iconColor == 'var(--error)')
assert(bridgeExports.hideContext(false) == 'shop_root')
assert(bridgeExports.getOpenContextMenu() == nil)

-- Unregistered ID falls back cleanly to OxBridge.fallback
assert(bridgeExports.showContext('unregistered_legacy_menu') == 'fallback:showContext')
assert(fallbackCalls[#fallbackCalls].name == 'showContext')

-- Disabled bridge falls back cleanly for all 4 exports
bridgeReady = false
assert(bridgeExports.registerContext({ id = 'x', title = 'X', options = {} }) == 'fallback:registerContext')
assert(bridgeExports.showContext('shop_root') == 'fallback:showContext')
assert(bridgeExports.hideContext(true) == 'fallback:hideContext')
assert(bridgeExports.getOpenContextMenu() == 'fallback:getOpenContextMenu')

-- Resource stop cleans up bridge-tracked contexts too
bridgeReady = true
fireEvent('onResourceStop', 'ox_shop')
assert(bridgeExports.showContext('shop_root') == 'fallback:showContext', 'stopped resource context must no longer exist in Cortex')

print('LUA_OX_CONTEXT_CONTRACT_PASS')
`;

    const result = spawnSync(luaBin, ['-e', luaScript], { encoding: 'utf8' });
    assert.equal(result.status, 0, `Lua test failed:\nSTDOUT:\n${result.stdout}\nSTDERR:\n${result.stderr}`);
    assert.match(result.stdout, /LUA_OX_CONTEXT_CONTRACT_PASS/);
});

test('first render of menus and submenus assigns data-autofocus to the first actionable row instead of Back', () => {
    const listeners = new Map();
    const states = [];
    let stateCursor = 0;
    const win = {
        CortexKit: { usePrefs: () => ({ showPercent: true, controlHints: true }) },
        addEventListener: (name, fn) => listeners.set(name, fn),
        removeEventListener: (name) => listeners.delete(name),
        setTimeout: () => 0,
        clearTimeout: () => {},
        requestAnimationFrame: () => 0,
        cancelAnimationFrame: () => {}
    };
    const ReactHarness = {
        createElement: (type, props, ...children) => ({ type, props: props || {}, children: children.flat(Infinity) }),
        useState: (init) => {
            const slot = stateCursor++;
            if (!(slot in states)) states[slot] = typeof init === 'function' ? init() : init;
            return [states[slot], (next) => {
                states[slot] = typeof next === 'function' ? next(states[slot]) : next;
            }];
        },
        useEffect: (fn) => { fn(); },
        useLayoutEffect: () => {},
        useCallback: (fn) => fn,
        useRef: (val) => ({ current: val })
    };
    Function('window', 'React', jsSource)(win, ReactHarness);
    const Surface = win.CortexOxContext.Surface;

    const flatten = (node) => {
        if (!node || typeof node !== 'object') return [];
        return [node, ...(node.children || []).flatMap(flatten)];
    };
    const render = () => {
        stateCursor = 0;
        return Surface();
    };

    // Initial mount registers message listener.
    assert.equal(render(), null);
    const onMessage = listeners.get('message');
    assert.equal(typeof onMessage, 'function');

    // Open parent menu with 6 options; render 1 must already mount with autofocus on option 0.
    onMessage({
        data: {
            action: 'oxContextOpen',
            data: {
                id: 'parent_menu',
                session: 's1',
                revision: 1,
                title: 'Parent',
                options: Array.from({ length: 6 }, (_, i) => ({ title: `Parent ${i}`, event: `e:${i}` }))
            }
        }
    });
    const parentTree = render();
    assert.ok(parentTree, 'panel must mount synchronously on first open render');
    const parentRows = flatten(parentTree).filter(n => n.props?.role === 'option');
    assert.equal(parentRows[0].props['data-autofocus'], 'true');

    // Simulate user having navigated down to index 5 on the parent menu.
    states[2] = { key: 'parent_menu:s1:1', options: states[0].options, index: 5 };

    // Switch to a shorter submenu with a Back button and a readOnly summary row at index 0.
    onMessage({
        data: {
            action: 'oxContextOpen',
            data: {
                id: 'sub_menu',
                menu: 'parent_menu',
                session: 's1',
                revision: 2,
                title: 'Submenu',
                options: [
                    { title: 'Summary', readOnly: true },
                    { title: 'Run All', event: 'run:all' },
                    { title: 'Single', event: 'run:one' }
                ]
            }
        }
    });
    // Inspect BEFORE any post-render useEffect re-render: first render must autofocus row 1 ("Run All"), not Back.
    const subTree = render();
    const subNodes = flatten(subTree);
    const backBtn = subNodes.find(n => n.props?.['aria-label'] === 'Back');
    assert.ok(backBtn, 'submenu renders Back button');
    assert.equal(backBtn.props['data-autofocus'], undefined);
    const subRows = subNodes.filter(n => n.props?.role === 'option');
    assert.equal(subRows[0].props['data-autofocus'], undefined, 'readOnly summary row must not take autofocus');
    assert.equal(subRows[1].props['data-autofocus'], 'true', 'first actionable row must take autofocus on render 1');
    assert.equal(subRows[1].props.tabIndex, 0);
});

test('common FontAwesome icon names resolve to Cortex SVG paths instead of single-letter monograms', () => {
    const mod = loadOxContextModule();
    for (const icon of [
        'chart-simple', 'broom', 'comment-dots', 'keyboard', 'hourglass-half',
        'bars-staggered', 'globe', 'square', 'spinner', 'forward',
        'arrows-up-down-left-right', 'turn-left', 'hand', 'circle-dot',
        'fa-solid fa-chart-simple', 'fas fa-hourglass-half'
    ]) {
        const resolved = mod.resolveIcon(icon);
        assert.equal(resolved?.type, 'path', `expected SVG path for icon "${icon}", got ${JSON.stringify(resolved)}`);
        assert.ok(typeof resolved.d === 'string' && resolved.d.length > 4);
    }
});
