import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';
import test from 'node:test';

const rootDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const engineSource = readFileSync(new URL('../ui/skill-engine.js', import.meta.url), 'utf8');
const checksSource = readFileSync(new URL('../ui/skill-checks.js', import.meta.url), 'utf8');
const checksCss = readFileSync(new URL('../ui/skill-checks.css', import.meta.url), 'utf8');

function createHarness() {
    const windowListeners = new Map();
    const docListeners = new Map();
    const posts = [];
    const timeouts = [];
    let rafId = 0;
    const rafCallbacks = new Map();
    let now = 0;

    const addListener = (map, name, fn) => {
        if (!map.has(name)) map.set(name, new Set());
        map.get(name).add(fn);
    };
    const removeListener = (map, name, fn) => {
        map.get(name)?.delete(fn);
    };
    const stub = name => props => ({ type: name, props: props || {}, children: props?.children ? [props.children] : [] });
    const windowObj = {
        addEventListener: (name, fn) => addListener(windowListeners, name, fn),
        removeEventListener: (name, fn) => removeListener(windowListeners, name, fn),
        CortexKit: { Keycap: stub('Keycap'), KeyHint: stub('KeyHint'), Ring: stub('Ring'), MouseGlyph: stub('MouseGlyph') }
    };
    const documentObj = {
        hidden: false,
        addEventListener: (name, fn) => addListener(docListeners, name, fn),
        removeEventListener: (name, fn) => removeListener(docListeners, name, fn)
    };

    vm.runInNewContext(engineSource, { window: windowObj });

    // Minimal stateful single-tree React harness so hooks/effects execute deterministically.
    const hookStore = new Map();
    let activeComponentKey = null;
    let hookIndex = 0;
    const pendingEffects = [];

    function getSlots(key) {
        if (!hookStore.has(key)) hookStore.set(key, []);
        return hookStore.get(key);
    }

    const React = {
        createElement: (type, props, ...children) => ({
            type,
            children,
            props: typeof type === 'function' && children.length
                ? { ...props, children: children.length === 1 ? children[0] : children }
                : props || {}
        }),
        useState(initial) {
            const slots = getSlots(activeComponentKey);
            const idx = hookIndex++;
            if (!(idx in slots)) slots[idx] = initial;
            const setState = next => {
                slots[idx] = typeof next === 'function' ? next(slots[idx]) : next;
            };
            return [slots[idx], setState];
        },
        useRef(initial) {
            const slots = getSlots(activeComponentKey);
            const idx = hookIndex++;
            if (!(idx in slots)) slots[idx] = { current: initial };
            return slots[idx];
        },
        useEffect(fn, deps) {
            const slots = getSlots(activeComponentKey);
            const idx = hookIndex++;
            const prev = slots[idx];
            const changed = !prev || !deps || !prev.deps
                || deps.length !== prev.deps.length
                || deps.some((d, i) => !Object.is(d, prev.deps[i]));
            if (changed) {
                pendingEffects.push({ slots, idx, fn, deps, prevCleanup: prev?.cleanup });
            }
        }
    };

    vm.runInNewContext(checksSource, {
        window: windowObj,
        React,
        document: documentObj,
        performance: { now: () => now },
        setTimeout: fn => { timeouts.push(fn); return timeouts.length; },
        clearTimeout() {},
        requestAnimationFrame: fn => { const id = ++rafId; rafCallbacks.set(id, fn); return id; },
        cancelAnimationFrame: id => { rafCallbacks.delete(id); },
        nuiPost: async (name, data) => { posts.push({ name, data }); return { ok: true }; }
    });

    function expand(node, pathKey = 'root') {
        if (!node || typeof node !== 'object') return node;
        if (typeof node.type === 'function') {
            const compKey = `${pathKey}:${node.type.name || 'anon'}:${node.props?.key ?? ''}`;
            const prevKey = activeComponentKey;
            const prevIdx = hookIndex;
            activeComponentKey = compKey;
            hookIndex = 0;
            const rendered = node.type(node.props);
            activeComponentKey = prevKey;
            hookIndex = prevIdx;
            return expand(rendered, compKey);
        }
        return { ...node, children: (node.children || []).flat(Infinity).map((child, i) => expand(child, `${pathKey}.${i}`)) };
    }

    function render() {
        const tree = expand(windowObj.CortexSkillChecks.Surface());
        while (pendingEffects.length) {
            const eff = pendingEffects.shift();
            if (typeof eff.prevCleanup === 'function') eff.prevCleanup();
            const cleanup = eff.fn();
            eff.slots[eff.idx] = { deps: eff.deps, cleanup };
        }
        return tree;
    }

    function dispatchMessage(action, data) {
        for (const fn of [...(windowListeners.get('message') || [])]) {
            fn({ data: { action, data } });
        }
    }

    function dispatchKey(type, key, opts = {}) {
        const event = {
            key,
            code: opts.code || '',
            repeat: opts.repeat === true,
            preventDefault() {},
            stopImmediatePropagation() {}
        };
        for (const fn of [...(windowListeners.get(type) || [])]) {
            fn(event);
        }
    }

    return {
        api: windowObj.CortexSkillChecks,
        posts,
        render,
        dispatchMessage,
        dispatchKey,
        setNow: t => { now = t; },
        stepRaf: t => {
            now = t;
            const current = [...rafCallbacks.entries()];
            rafCallbacks.clear();
            for (const [, fn] of current) fn(t);
        },
        windowListeners,
        rafCount: () => rafCallbacks.size,
        flushTimeouts: () => timeouts.splice(0).forEach(fn => fn())
    };
}

const nodes = tree => !tree || typeof tree !== 'object' ? [] : [tree, ...tree.children.flatMap(nodes)];
const byClass = (tree, name) => nodes(tree).filter(n => typeof n.props?.className === 'string' && n.props.className.split(' ').includes(name));
const plain = value => JSON.parse(JSON.stringify(value));

test('multi-stage radial engine advances seamlessly across stages and scores average accuracy', () => {
    const h = createHarness();
    const { createCheckState, tickCheckState, inputCheckState } = h.api;

    const config = {
        type: 'radial',
        label: 'Pick lock',
        duration: 21000,
        key: 'e',
        speed: 0.5,
        targetStart: 0.5,
        targetSize: 0.14,
        stages: [
            { speed: 0.5, targetStart: 0.40, targetSize: 0.20, key: 'w' },
            { speed: 0.5, targetStart: 0.50, targetSize: 0.16, key: 'a' },
            { speed: 0.5, targetStart: 0.30, targetSize: 0.12, key: 'd' }
        ]
    };

    const state = createCheckState(config, 1000);
    assert.equal(state.stages.length, 3);
    assert.deepEqual(plain(state.stages.map(s => s.key)), ['W', 'A', 'D'], 'lowercase keys normalize to uppercase');
    assert.equal(state.stageIndex, 0);

    // Stage 1 center is 0.50 -> at speed 0.5 that is +1000ms (now = 2000)
    tickCheckState(state, 1500);
    assert.ok(Math.abs(state.progress - 0.25) < 1e-9);

    // Unrelated key outside pool is ignored
    inputCheckState(state, 'z', true, 1600);
    assert.equal(state.result, null);
    assert.equal(state.stageIndex, 0);

    // Hit stage 1 at exact center (progress = 0.50 -> accuracy 1.0)
    inputCheckState(state, 'w', true, 2000);
    assert.equal(state.result, null, 'non-final stage hit must not finish check');
    assert.equal(state.stageIndex, 1);
    assert.equal(state.stageStarted, 2000);
    assert.equal(state.progress, 0, 'needle resets cleanly for next stage');
    assert.equal(state.hitPulse, 1);

    // Auto-repeat from held previous key is ignored
    inputCheckState(state, 'w', true, 2050, true);
    assert.equal(state.result, null);
    assert.equal(state.stageIndex, 1);

    // Stage 2 target [0.50, 0.66], center 0.58 -> at speed 0.5 that is +1160ms (now = 3160)
    inputCheckState(state, 'a', true, 3160);
    assert.equal(state.result, null);
    assert.equal(state.stageIndex, 2);
    assert.equal(state.hitPulse, 2);

    // Stage 3 target [0.30, 0.42], center 0.36 -> at speed 0.5 that is +720ms (now = 3880)
    inputCheckState(state, 'd', true, 3880);
    assert.deepEqual(plain(state.result), { success: true, reason: 'success' });
    assert.equal(state.score, 100);
});

test('multi-stage radial fails immediately on miss, wrong pool key, Escape, or timeout', () => {
    const h = createHarness();
    const { createCheckState, inputCheckState, tickCheckState } = h.api;

    const stages = [
        { speed: 0.5, targetStart: 0.40, targetSize: 0.20, key: 'w' },
        { speed: 0.5, targetStart: 0.50, targetSize: 0.16, key: 'a' }
    ];
    const base = { type: 'radial', label: 'Lock', duration: 14000, key: 'E', speed: 0.5, targetStart: 0.4, targetSize: 0.2, stages };

    // Miss on stage 2 after hitting stage 1
    const missStage2 = createCheckState(base, 0);
    inputCheckState(missStage2, 'w', true, 1000);
    assert.equal(missStage2.stageIndex, 1);
    inputCheckState(missStage2, 'a', true, 1200); // progress 0.10 -> outside [0.50, 0.66]
    assert.deepEqual(plain(missStage2.result), { success: false, reason: 'missed' });
    assert.equal(missStage2.score, null);

    // Wrong key from stage key pool fails immediately
    const wrongPoolKey = createCheckState(base, 0);
    inputCheckState(wrongPoolKey, 'a', true, 1000); // stage 1 expects W, A is in pool
    assert.deepEqual(plain(wrongPoolKey.result), { success: false, reason: 'missed' });

    // Escape on stage 2 cancels immediately
    const esc = createCheckState(base, 0);
    inputCheckState(esc, 'w', true, 1000);
    inputCheckState(esc, 'ESCAPE', true, 1500);
    assert.deepEqual(plain(esc.result), { success: false, reason: 'cancelled' });

    // Timeout across total duration fails on stage 2
    const timedOut = createCheckState(base, 0);
    inputCheckState(timedOut, 'w', true, 1000);
    tickCheckState(timedOut, 14000);
    assert.deepEqual(plain(timedOut.result), { success: false, reason: 'timeout' });
});

test('multi-stage UI renders 1 / 3 header meta, stage pips, hit flash, and posts once on completion', () => {
    const h = createHarness();
    const config = {
        type: 'radial',
        label: 'Lockpick',
        duration: 21000,
        key: 'W',
        speed: 0.5,
        targetStart: 0.40,
        targetSize: 0.20,
        stages: [
            { speed: 0.5, targetStart: 0.40, targetSize: 0.20, key: 'w' },
            { speed: 0.5, targetStart: 0.50, targetSize: 0.16, key: 'a' },
            { speed: 0.5, targetStart: 0.30, targetSize: 0.12, key: 'd' }
        ]
    };

    h.setNow(0);
    h.dispatchMessage('skill:open', { session: 11, owner: 'qbx_lockpick', config });
    h.dispatchMessage('skill:start', { session: 11 });
    let tree = h.render();

    assert.equal(byClass(tree, 'skill-meta')[0].children[0], '1 / 3');
    const pips1 = byClass(tree, 'skill-stage-pip');
    assert.equal(pips1.length, 3);
    assert.match(pips1[0].props.className, /is-current/);
    assert.match(pips1[1].props.className, /is-later/);
    assert.match(pips1[2].props.className, /is-later/);
    assert.equal(nodes(tree).some(n => n.type === 'Keycap' && n.props.value === 'W'), true);
    assert.equal(byClass(tree, 'skill-hit-ring').length, 0);
    assert.equal(h.posts.length, 1);
    assert.equal(h.posts[0].name, 'skillReady');

    // Hit stage 1 at t=1000 (progress = 0.50)
    h.setNow(1000);
    h.dispatchKey('keydown', 'w');
    h.dispatchKey('keyup', 'w');
    tree = h.render();

    assert.equal(h.posts.length, 1, 'advancing from stage 1 to 2 must not post skillResult');
    assert.equal(byClass(tree, 'skill-meta')[0].children[0], '2 / 3');
    assert.equal(byClass(tree, 'skill-hit-ring').length, 1, 'brief crisp paper hit ring appears on advance');
    const pips2 = byClass(tree, 'skill-stage-pip');
    assert.match(pips2[0].props.className, /is-done/);
    assert.match(pips2[1].props.className, /is-current/);
    assert.equal(nodes(tree).some(n => n.type === 'Keycap' && n.props.value === 'A'), true);

    // Hit stage 2 at t=2160 (elapsed 1160 -> progress 0.58)
    h.setNow(2160);
    h.dispatchKey('keydown', 'a');
    h.dispatchKey('keyup', 'a');
    tree = h.render();
    assert.equal(h.posts.length, 1);
    assert.equal(byClass(tree, 'skill-meta')[0].children[0], '3 / 3');
    assert.equal(nodes(tree).some(n => n.type === 'Keycap' && n.props.value === 'D'), true);

    // Hit final stage 3 at t=2880 (elapsed 720 -> progress 0.36) via physical code fallback
    h.setNow(2880);
    h.dispatchKey('keydown', 'в', { code: 'KeyD' });
    tree = h.render();
    assert.equal(h.posts.length, 2);
    assert.deepEqual(plain(h.posts[1]), { name: 'skillResult', data: { session: 11, success: true, reason: 'success' } });
    const pipsDone = byClass(tree, 'skill-stage-pip');
    assert.ok(pipsDone.every(p => p.props.className.includes('is-done')));

    // External close detaches keyboard listeners and renders outcome tag cleanly
    h.dispatchMessage('skill:close', { session: 11, success: true, reason: 'success' });
    tree = h.render();
    assert.equal(byClass(tree, 'skill-tag-state')[0].children[0], 'Clear');
    assert.equal(h.rafCount(), 0, 'animation loop stops once outcome arrives');
    assert.equal((h.windowListeners.get('keydown') || new Set()).size, 0, 'keydown listener detached on close');
    h.flushTimeouts();
    assert.equal(h.render(), null);
});

test('external cancel mid-stage detaches listeners and stops animating immediately', () => {
    const h = createHarness();
    const config = {
        type: 'radial',
        label: 'Safe',
        duration: 14000,
        key: 'E',
        speed: 0.5,
        targetStart: 0.4,
        targetSize: 0.2,
        stages: [
            { speed: 0.5, targetStart: 0.4, targetSize: 0.2, key: 'e' },
            { speed: 0.5, targetStart: 0.4, targetSize: 0.2, key: 'q' }
        ]
    };
    h.setNow(0);
    h.dispatchMessage('skill:open', { session: 13, owner: 'consumer', config });
    h.dispatchMessage('skill:start', { session: 13 });
    h.render();
    assert.equal(h.rafCount(), 1);
    assert.equal((h.windowListeners.get('keydown') || new Set()).size, 1);

    h.dispatchMessage('skill:close', { session: 13, success: false, reason: 'cancelled' });
    const tree = h.render();
    assert.equal(byClass(tree, 'skill-tag-state')[0].children[0], 'Cancelled');
    assert.equal(h.rafCount(), 0);
    assert.equal((h.windowListeners.get('keydown') || new Set()).size, 0);
    // Pressing a key during the 900ms outcome fade must not post skillResult
    h.dispatchKey('keydown', 'e');
    assert.equal(h.posts.length, 1);
});

test('single-stage radial stays clean with no stage pips or meta clutter', () => {
    const h = createHarness();
    h.dispatchMessage('skill:open', {
        session: 12,
        owner: 'consumer',
        config: { type: 'radial', label: 'Set', key: 'e', duration: 10000, speed: 0.5, targetStart: 0.5, targetSize: 0.15 }
    });
    h.dispatchMessage('skill:start', { session: 12 });
    const tree = h.render();
    assert.equal(byClass(tree, 'skill-meta').length, 0);
    assert.equal(byClass(tree, 'skill-stages').length, 0);
    assert.equal(nodes(tree).some(n => n.type === 'Keycap' && n.props.value === 'E'), true);
});

test('skill-checks.css obeys Cortex design laws (tokens, --u, no gradients/blur, reduced motion)', () => {
    const nonMedia = checksCss.replace(/@media[^{]*/g, '');
    assert.doesNotMatch(nonMedia, /(?:linear|radial|conic)-gradient\(/);
    assert.doesNotMatch(nonMedia, /backdrop-filter/);
    assert.doesNotMatch(nonMedia, /#[0-9a-fA-F]{3,8}\b/, 'use tokens, never raw hex');
    assert.doesNotMatch(nonMedia, /\b\d+px\b/, 'use --u units, never raw px');
    assert.match(checksCss, /\.skill-stage-pip\s*\{[^}]*height:\s*calc\(5 \* var\(--u\)\)/);
    assert.match(checksCss, /@media \(prefers-reduced-motion: reduce\)[\s\S]*?\.skill-hit-ring/);
    assert.match(checksCss, /data-cx-motion='reduced'[\s\S]*?\.skill-hit-ring/);
});

test('Lua multi-stage validation + oxbridge/skillcheck.lua bridge contract', t => {
    const luaBin = ['lua5.4', 'lua'].find(bin => {
        const probe = spawnSync(bin, ['-v'], { encoding: 'utf8' });
        return !probe.error && probe.status === 0;
    });
    if (!luaBin) {
        t.skip('lua binary not available in PATH');
        return;
    }

    const luaScript = `
        local callbacks, events, jobs, messages = {}, {}, {}, {}
        local exported = {}
        local now, caller, modal, focus, dead = 0, 'qbx_lockpick', nil, false, false
        function GetCurrentResourceName() return 'cortex-lib' end
        function GetInvokingResource() return caller end
        function GetGameTimer() return now end
        function PlayerPedId() return 1 end
        function IsEntityDead() return dead end
        function IsNuiFocused() return focus end
        function IsPauseMenuActive() return false end
        function RegisterNUICallback(name, fn) callbacks[name] = fn end
        function AddEventHandler(name, fn) events[name] = fn end
        function SendNUIMessage(data) messages[#messages+1] = data end
        function exports(name, fn) exported[name] = fn end
        function Wait() coroutine.yield() end
        function CreateThread(fn) jobs[#jobs+1] = coroutine.create(fn) end
        promise = { new=function() return { resolve=function(self, result) self.result=result end } end }
        Citizen = { Await=function(p) while not p.result do coroutine.yield() end return p.result end }
        lib = {
            _registerModalSurface=function() end,
            _acquireModal=function() if focus then return nil end modal=1 return modal end,
            _focusModal=function() focus=true return true end,
            _releaseModal=function() modal=nil focus=false end,
            _hasModalSurface=function() return modal~=nil end,
            _getInteractionForSkillCheck=function() return nil end,
        }
        local function read(p) local f=assert(io.open(p)); local s=f:read('*a'); f:close(); return s end
        assert(load(read('imports/skillCheck/shared.lua') .. '\\n' .. read('imports/skillCheck/client.lua')))()

        -- 1. Native exports: skillCheckActive + cancelSkillCheck
        assert(type(exported.cancelSkillCheck) == 'function', 'cancelSkillCheck must be exported')
        assert(type(exported.skillCheckActive) == 'function', 'skillCheckActive must be exported')
        assert(lib.skillCheckActive() == false)
        assert(lib.cancelSkillCheck() == false)

        -- 2. Strict multi-stage validation
        local tooMany = {}
        for i = 1, 17 do tooMany[i] = { speed = 0.5, targetStart = 0.4, targetSize = 0.15, key = 'e' } end
        local invalidCases = {
            { type = 'radial', stages = {} },
            { type = 'radial', stages = tooMany },
            { type = 'radial', stages = { [1] = { speed = 0.5 }, [3] = { speed = 0.5 } } },
            { type = 'radial', stages = { 'bad' } },
            { type = 'radial', stages = { { speed = 0.05 } } },
            { type = 'radial', stages = { { speed = 2.5 } } },
            { type = 'radial', stages = { { speed = 0/0 } } },
            { type = 'radial', stages = { { targetSize = 0.01 } } },
            { type = 'radial', stages = { { targetSize = 0.5 } } },
            { type = 'radial', stages = { { targetStart = 0.05 } } },
            { type = 'radial', stages = { { targetStart = 0.95 } } },
            { type = 'radial', stages = { { targetStart = 0.85, targetSize = 0.2 } } },
            { type = 'radial', stages = { { key = 'ESCAPE' } } },
            { type = 'radial', stages = { { key = '!' } } },
            { type = 'hold', stages = { { speed = 0.5 } } },
            { type = 'trace', stages = { { speed = 0.5 } } },
            { type = 'sequence', stages = { { speed = 0.5 } } },
        }
        for i, bad in ipairs(invalidCases) do
            local ok, reason = lib.skillCheck(bad)
            assert(ok == false and reason == 'invalid_options', 'case ' .. i .. ' must fail invalid_options')
        end

        -- 3. Native multi-stage happy path + duration scaling + lowercase key normalization + cancelSkillCheck
        local function resume(co) local ok, err = coroutine.resume(co); assert(ok, err) end
        local function invoke(name, data)
            local res
            callbacks[name](data, function(v) res = v end)
            return res
        end
        local res = {}
        local co = coroutine.create(function()
            res.ok, res.reason = lib.skillCheck({
                type = 'radial',
                stages = {
                    { speed = 0.42, targetStart = 0.30, targetSize = 0.14, key = 'w' },
                    { speed = 0.62, targetStart = 0.40, targetSize = 0.11, key = 'a' },
                    { speed = 0.78, targetStart = 0.50, targetSize = 0.07, key = 'space' },
                }
            })
        end)
        resume(co)
        assert(lib.skillCheckActive() == true)
        local opened = messages[#messages].data
        assert(opened.config.duration == 21000, '3-stage duration scales cleanly')
        assert(#opened.config.stages == 3)
        assert(opened.config.stages[1].key == 'W')
        assert(opened.config.stages[2].key == 'A')
        assert(opened.config.stages[3].key == 'SPACE')
        assert(lib.cancelSkillCheck() == true)
        resume(co)
        assert(res.ok == false and res.reason == 'cancelled')
        assert(lib.skillCheckActive() == false)

        -- 4. Load oxbridge/skillcheck.lua against Frozen OxBridge Contract
        local bridgeReady = true
        local oxFallbackActive = false
        local fallbackCalls = {}
        local defined = {}
        OxBridge = {
            ready = function(domain) assert(domain == 'skillcheck'); return bridgeReady end,
            define = function(domain, name, fn) assert(domain == 'skillcheck'); defined[name] = fn end,
            original = function(name)
                if name == 'skillCheckActive' then
                    return function() return oxFallbackActive end
                end
            end,
            fallback = function(name, ...)
                fallbackCalls[#fallbackCalls+1] = { name = name, args = { ... } }
                if name == 'skillCheckActive' then return oxFallbackActive end
                if name == 'cancelSkillCheck' then oxFallbackActive = false; return 'ox_cancelled' end
                if name == 'skillCheck' then return 'ox_fallback_result' end
            end
        }
        assert(load(read('oxbridge/skillcheck.lua')))()
        assert(defined.skillCheck and defined.cancelSkillCheck and defined.skillCheckActive)

        -- 4a. Presets + custom difficulty array + lowercase inputs pool + pass
        local oxResult
        local oxCo = coroutine.create(function()
            oxResult = defined.skillCheck({ 'easy', 'medium', { areaSize = 60, speedMultiplier = 2 }, 'hard' }, { 'w', 'a', 's', 'd' })
        end)
        resume(oxCo)
        assert(defined.skillCheckActive() == true, 'active during bridged check')
        assert(defined.skillCheck('easy') == nil, 'busy returns nil matching ox_lib')
        local bridgedOpen = messages[#messages].data
        assert(#bridgedOpen.config.stages == 4)
        assert(bridgedOpen.config.stages[1].targetSize == 0.14 and bridgedOpen.config.stages[1].speed == 0.42)
        assert(bridgedOpen.config.stages[2].targetSize == 0.11 and bridgedOpen.config.stages[2].speed == 0.62)
        assert(math.abs(bridgedOpen.config.stages[3].targetSize - 0.1667) < 0.0005 and math.abs(bridgedOpen.config.stages[3].speed - 0.84) < 0.0005)
        assert(bridgedOpen.config.stages[4].targetSize == 0.07 and bridgedOpen.config.stages[4].speed == 0.78)
        local validKeys = { W = true, A = true, S = true, D = true }
        for _, st in ipairs(bridgedOpen.config.stages) do
            assert(validKeys[st.key], 'stage key from normalized pool')
            assert(st.targetStart >= 0.25 and st.targetStart <= math.min(0.85, 0.96 - st.targetSize))
        end
        invoke('skillReady', { session = bridgedOpen.session })
        invoke('skillResult', { session = bridgedOpen.session, success = true, reason = 'success' })
        resume(oxCo)
        assert(oxResult == true, 'bridge returns single boolean true on pass')
        assert(defined.skillCheckActive() == false)

        -- 4b. Single custom difficulty clamping + 500-draw targetStart safety check
        for _ = 1, 500 do
            local r
            local c = coroutine.create(function()
                r = defined.skillCheck({ areaSize = 300, speedMultiplier = 10 })
            end)
            resume(c)
            local cfg = messages[#messages].data.config
            assert(cfg.stages == nil, 'single difficulty uses flat radial config')
            assert(cfg.targetSize == 0.35, 'areaSize clamps to 0.35')
            assert(cfg.speed == 2.0, 'speedMultiplier clamps to 2.0')
            assert(cfg.key == 'E', 'inputs defaults to E')
            assert(cfg.targetStart >= 0.25 and cfg.targetStart <= 0.61 and cfg.targetStart + cfg.targetSize <= 0.9601)
            defined.cancelSkillCheck()
            resume(c)
            assert(r == false)
        end

        -- 4c. Cross-resource cancelSkillCheck cancels bridged check without hitting ox_lib fallback
        local beforeFallback = #fallbackCalls
        local cRes
        local cCo = coroutine.create(function() cRes = defined.skillCheck('easy', { 'e' }) end)
        resume(cCo)
        caller = 'other_resource'
        assert(defined.skillCheckActive() == true)
        defined.cancelSkillCheck()
        caller = 'qbx_lockpick'
        resume(cCo)
        assert(cRes == false)
        -- Passive skillCheckActive queries must read original without recording fallbacks
        assert(#fallbackCalls == beforeFallback, 'bridged skillCheck & cancel must not increment fallback count')

        -- 4d. Unsupported keys / unknown difficulty / >16 stages / bridge disabled -> graceful fallback
        assert(defined.skillCheck('easy', { 'e', '!' }) == 'ox_fallback_result')
        assert(defined.skillCheck('easy', { 'ArrowUp' }) == 'ox_fallback_result')
        assert(defined.skillCheck('impossible', { 'e' }) == 'ox_fallback_result')
        assert(defined.skillCheck(tooMany, { 'e' }) == 'ox_fallback_result')
        bridgeReady = false
        assert(defined.skillCheck('easy', { 'e' }) == 'ox_fallback_result')
        bridgeReady = true

        -- 4e. Fallback active state + fallback cancel
        oxFallbackActive = true
        assert(defined.skillCheckActive() == true)
        assert(defined.skillCheck('easy') == nil, 'busy when ox_lib fallback check is active')
        assert(defined.cancelSkillCheck() == 'ox_cancelled')
        assert(defined.skillCheckActive() == false)
    `;

    const result = spawnSync(luaBin, ['-e', luaScript], { cwd: rootDir, encoding: 'utf8' });
    assert.equal(result.status, 0, `Lua spec failed:\nSTDOUT: ${result.stdout}\nSTDERR: ${result.stderr}`);
});
