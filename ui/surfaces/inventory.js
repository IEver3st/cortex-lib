(function (root) {
    'use strict';

    const h = React.createElement;
    const { useEffect, useRef, useLayoutEffect, useSyncExternalStore, memo } = React;
    const { Keycap, ControlsLegend, Meter } = root.CortexKit;

    const HOT_SLOTS = 5;
    const COLUMNS = 5;
    const HOTBAR_MS = 3000;
    const NOTICE_MS = 2600;
    const NOTICE_LIMIT = 4;
    const DRAG_THRESHOLD = 5;
    const SWAP_TIMEOUT_MS = 15000;
    const MAX_SLOTS = 1000;
    const MAX_AMOUNT = 999999999;

    const FILLED_SLOTS = 40;
    const WORN_BELOW = 50;
    const IMAGE_RETRIES = 3;
    const IMAGE_RETRY_MS = 1500;
    const TEXT = Object.freeze({
        ground: 'Ground',
        pockets: 'Pockets',
        other: 'Other',
        amount: 'Amount',
        all: 'All',
        take: 'Take',
        store: 'Store',
        buy: 'Buy',
        craft: 'Craft',
        back: 'Back',
        hintHalf: 'Half stack',
        hintQuick: 'Quick move',
        hintUse: 'Use',
        hintSlot: 'Quick slot',
        hintClose: 'Close',
        soldOut: 'Sold out',
        stock: 'Stock',
        needs: 'Requires',
        time: 'Time',
        weight: 'Weight',
        emptySlot: 'Empty slot',
        inlineCopy: 'Copy',
        inlineRemove: 'Unload',
        inlineAttachments: 'Manage',
        durabilityCost: 'Adds {percent} wear'
    });

    const LOCALE_FALLBACK = Object.freeze({
        ui_use: 'Use', ui_give: 'Give', ui_drop: 'Drop', ui_copy: 'Copy serial number', ui_remove_ammo: 'Remove ammo',
        ui_removeattachments: 'Remove attachments',
        ui_durability: 'Durability', ui_ammo: 'Ammo', ammo_type: 'Ammo type', ui_serial: 'Serial number',
        ui_components: 'Components', ui_tint: 'Tint', ui_added: 'Added', ui_removed: 'Removed', $: '$'
    });

    const emptySide = () => ({ id: '', type: '', slots: 0, maxWeight: 0, items: [] });

    let state = {
        visible: false,
        left: emptySide(),
        right: emptySide(),
        items: {},
        locale: {},
        imagepath: 'images',
        metadata: [],
        amount: 0,
        busy: false,
        selected: null,
        hovered: null,
        drag: null,
        submenu: null,
        refused: null,
        hotbar: false,
        notices: [],
        brokenImages: new Set()
    };

    const listeners = new Set();
    const subscribe = listener => { listeners.add(listener); return () => listeners.delete(listener); };
    const getState = () => state;
    const set = partial => {
        const picked = own(partial, 'selected') && !sameSpot(partial.selected, state.selected) && !own(partial, 'amount');
        state = { ...state, ...partial, ...(picked ? { amount: 0 } : {}) };
        listeners.forEach(listener => listener());
    };
    const useStore = () => useSyncExternalStore(subscribe, getState, getState);

    const nowSeconds = () => Math.floor(Date.now() / 1000);
    const localized = key => boundedText(state.locale[key], '', 200) || LOCALE_FALLBACK[key] || key;
    const hasItem = slot => Boolean(slot && slot.name);
    const own = (object, key) => Object.prototype.hasOwnProperty.call(object, key);
    const itemData = name => own(state.items, name) ? state.items[name] : null;
    const isVendor = type => type === 'shop' || type === 'crafting';
    const isGround = type => type === 'newdrop' || type === 'drop';
    const sameSpot = (a, b) => Boolean(a && b && a.side === b.side && a.slot === b.slot);
    const slotAt = spot => spot ? state[spot.side].items[spot.slot - 1] : null;
    const isEmptyValue = value => value === undefined || value === null
        || (typeof value === 'object' && Object.keys(value).length === 0);

    function deepEqual(a, b) {
        if (a === b || (isEmptyValue(a) && isEmptyValue(b))) return true;
        if (typeof a !== 'object' || typeof b !== 'object' || !a || !b) return false;
        const keys = new Set([...Object.keys(a), ...Object.keys(b)]);
        for (const key of keys) if (!deepEqual(a[key], b[key])) return false;
        return true;
    }

    function durabilityOf(metadata) {
        const raw = metadata?.durability;
        if (typeof raw !== 'number' || !Number.isFinite(raw)) return undefined;
        const value = raw > 100 && metadata.degrade ? ((raw - nowSeconds()) / (60 * metadata.degrade)) * 100 : raw;
        return clamp(value, 0, 100);
    }

    const withDurability = item => hasItem(item) ? { ...item, durability: durabilityOf(item.metadata) } : { slot: item.slot };

    async function call(name, data, options) {
        const response = await nuiPost('oxInventoryCall', { name, data }, options);
        return response?.ok === true ? response.result : false;
    }

    const requested = new Set();
    async function requestItem(name) {
        if (requested.has(name) || itemData(name)) return;
        requested.add(name);
        const data = await call('getItemData', name);
        requested.delete(name);
        if (!isRecord(data) || !data.name || itemData(name)) return;
        set({ items: { ...state.items, [name]: { ...data, image: data.image || data.client?.image } } });
    }

    function buildSide(data, previous) {
        const slots = clamp(Math.floor(Number(data.slots) || 0), 0, MAX_SLOTS);
        const bySlot = new Map();
        for (const item of Object.values(data.items || {})) {
            if (isRecord(item) && Number.isInteger(item.slot)) bySlot.set(item.slot, item);
        }
        const items = Array.from({ length: slots }, (_, index) => {
            const item = bySlot.get(index + 1);
            if (!hasItem(item)) return { slot: index + 1 };
            requestItem(item.name);
            return withDurability(item);
        });
        return { ...previous, ...data, slots, items };
    }

    const labelOf = item => boundedText(item?.metadata?.label, '', 120) || boundedText(itemData(item?.name)?.label, '', 120)
        || boundedText(item?.name, '', 120);

    function imageOf(item) {
        const source = typeof item === 'string' ? { name: item } : item;
        const direct = boundedText(source?.metadata?.imageurl, '', 1024);
        if (/^(?:https?|nui):\/\//i.test(direct)) return direct;
        const named = boundedText(source?.metadata?.image, '', 128);
        if (named) return `${state.imagepath}/${named}.png`;
        return boundedText(itemData(source?.name)?.image, '', 1024) || `${state.imagepath}/${source?.name}.png`;
    }

    const isMoney = name => name === 'money' || name === 'black_money';
    const grouped = value => Number(value || 0).toLocaleString('en-US');
    const compact = value => value < 100000 ? grouped(value)
        : value < 1000000 ? `${Math.floor(value / 1000)}K` : `${Math.floor(value / 100000) / 10}M`;
    const kilograms = grams => {
        const value = (Number(grams) || 0) / 1000;
        return value >= 100 ? Math.round(value).toLocaleString('en-US') : String(Math.round(value * 10) / 10);
    };
    const weightLabel = grams => {
        const value = Number(grams) || 0;
        return value > 0 && value < 100 ? `${Math.round(value)} g` : `${kilograms(value)} kg`;
    };
    const totalWeight = side => side.items.reduce((total, item) => total + (hasItem(item) ? Number(item.weight) || 0 : 0), 0);
    const plainText = value => boundedText(value, '', 1200).replace(/\r/g, '').replace(/ {2,}\n/g, '\n')
        .replace(/\*\*|__|`/g, '').replace(/^#+\s*/gm, '').replace(/\[([^\]]+)\]\([^)]+\)/g, '$1').trim();

    function priceLabel(item) {
        const plain = !item.currency || isMoney(item.currency);
        return plain ? `${localized('$')}${grouped(item.price)}` : grouped(item.price);
    }

    function canBuy(item, side, left) {
        if (side.type !== 'shop') return true;
        if (item.count === 0) return false;
        if (item.grade === undefined || !side.groups) return true;
        if (!left.groups) return false;
        return Object.keys(side.groups).some(group => {
            const grade = left.groups[group];
            if (grade === undefined) return false;
            return Array.isArray(item.grade) ? item.grade.includes(grade) : grade >= item.grade;
        });
    }

    const heldCount = (name, left) => left.items.reduce((total, item) => total + (item.name === name ? Number(item.count) || 0 : 0), 0);

    function hasIngredient(name, amount, left) {
        if (amount > 0 && amount < 1) {
            return left.items.some(item => item.name === name && Number(item.metadata?.durability) >= amount * 100);
        }
        return heldCount(name, left) >= Math.max(1, amount);
    }

    const canCraft = (item, side, left) => side.type !== 'crafting' || !item.ingredients
        || Object.entries(item.ingredients).every(([name, amount]) => hasIngredient(name, amount, left));

    const isAvailable = (item, side, left) => canBuy(item, side, left) && canCraft(item, side, left);

    function freeSlot(item, side) {
        const data = itemData(item.name);
        const stacked = data?.stack
            ? side.items.find(target => target.name === item.name && deepEqual(target.metadata, item.metadata))
            : null;
        return stacked || side.items.find(target => !hasItem(target)) || null;
    }

    function replaceSlots(side, changes) {
        const items = side.items.slice();
        for (const change of changes) items[change.slot - 1] = change;
        return { ...side, items };
    }

    function applyMove(fromSide, source, toSide, target, count) {
        const piece = (Number(source.weight) || 0) / Math.max(1, source.count);
        const rest = source.count - count;
        const remainder = rest > 0 ? { ...source, count: rest, weight: piece * rest } : { slot: source.slot };
        let placed;
        let left = remainder;
        if (!hasItem(target)) {
            placed = { ...source, slot: target.slot, count, weight: piece * count };
        } else if (itemData(source.name)?.stack && source.name === target.name && deepEqual(source.metadata, target.metadata)) {
            placed = { ...target, count: target.count + count, weight: piece * (target.count + count) };
        } else {
            placed = { ...source, slot: target.slot };
            left = { ...target, slot: source.slot };
        }
        if (fromSide === toSide) return { [fromSide]: replaceSlots(state[fromSide], [left, placed]) };
        return {
            [fromSide]: replaceSlots(state[fromSide], [left]),
            [toSide]: replaceSlots(state[toSide], [placed])
        };
    }

    let refusals = 0;
    const refuse = spot => set({ refused: { ...spot, id: ++refusals } });

    function breaksContainerRules(source, target, toSide) {
        const container = source.metadata?.container;
        if (container !== undefined && (state[toSide].type === 'container' || state.right.id === container)) return true;
        return target.metadata?.container !== undefined && state.right.id === target.metadata.container;
    }

    async function trade(from, targetSlot) {
        const source = slotAt(from);
        const side = state[from.side];
        if (!hasItem(source) || !isAvailable(source, side, state.left)) return refuse(from);
        const target = targetSlot ? state.left.items[targetSlot - 1] : freeSlot(source, state.left);
        if (!target) return refuse(from);
        const wanted = sameSpot(state.selected, from) && state.amount || 1;
        const count = side.type === 'shop' && source.count ? Math.min(wanted, source.count) : wanted;
        set({ busy: true });
        const result = await call(side.type === 'shop' ? 'buyItem' : 'craftItem', {
            fromSlot: source.slot, fromType: side.type, toSlot: target.slot, toType: 'player', count
        }, { timeoutMs: SWAP_TIMEOUT_MS });
        set({ busy: false });
        if (result === false) refuse(from);
    }

    async function move(from, toSide, targetSlot, half) {
        if (state.busy) return;
        const source = slotAt(from);
        if (!hasItem(source)) return;
        if (isVendor(state[from.side].type)) {
            if (toSide === 'left') await trade(from, targetSlot);
            return;
        }
        if (isVendor(state[toSide].type) || !state[toSide].type) return refuse(from);
        const target = targetSlot ? state[toSide].items[targetSlot - 1] : freeSlot(source, state[toSide]);
        if (!target || breaksContainerRules(source, target, toSide)) return refuse(from);
        if (from.side === toSide && source.slot === target.slot) return;

        const count = half && source.count > 1 ? Math.floor(source.count / 2)
            : sameSpot(state.selected, from) && state.amount > 0 && state.amount < source.count ? state.amount : source.count;
        const before = { left: state.left, right: state.right };
        const fromType = state[from.side].type;
        const toType = state[toSide].type;
        const destination = { side: toSide, slot: target.slot };
        const keepsSelection = sameSpot(state.selected, from) && count === source.count;
        set({
            ...applyMove(from.side, source, toSide, target, count),
            busy: true,
            selected: keepsSelection && !isGround(toType) ? destination : keepsSelection ? null : state.selected,
            submenu: null
        });
        const result = await call('swapItems', { fromSlot: source.slot, fromType, toSlot: target.slot, toType, count },
            { timeoutMs: SWAP_TIMEOUT_MS });
        if (result === false) {
            const sameLeft = state.left.id === before.left.id;
            const sameRight = state.right.id === before.right.id;
            set({ busy: false, ...(sameLeft ? { left: before.left } : {}), ...(sameRight ? { right: before.right } : {}),
                selected: keepsSelection ? from : state.selected });
            refuse(from);
            return;
        }
        if (typeof result === 'number') {
            const holder = state.left.items.find(item => item.metadata?.container !== undefined
                && item.metadata.container === state.right.id);
            set({ busy: false, ...(holder ? { left: replaceSlots(state.left, [{ ...holder, weight: result }]) } : {}) });
            return;
        }
        set({ busy: false });
    }

    const quickMove = (from, half) => move(from, from.side === 'left' ? 'right' : 'left', null, half);

    function close() {
        hide();
        call('exit');
    }

    function hide() {
        set({ visible: false, hovered: null, drag: null, submenu: null, selected: null, busy: false });
    }

    function setup(data) {
        const next = {};
        if (isRecord(data.leftInventory)) next.left = buildSide(data.leftInventory, {});
        if (isRecord(data.rightInventory)) next.right = buildSide(data.rightInventory, {});
        const opening = !state.visible;
        const rightChanged = next.right && next.right.id !== state.right.id;
        set({
            ...next, visible: true, busy: false, drag: null, hotbar: false,
            ...(opening ? { amount: 0, selected: null, hovered: null, submenu: null } : {}),
            ...(rightChanged && state.selected?.side === 'right' ? { selected: null, submenu: null } : {})
        });
    }

    function refresh(data) {
        const changes = { left: [], right: [] };
        const list = Array.isArray(data.items) ? data.items : isRecord(data.items)
            ? (data.items.item ? [data.items] : Object.values(data.items)) : [];
        for (const entry of list) {
            const item = entry?.item;
            if (!isRecord(item) || !Number.isInteger(item.slot) || item.slot < 1 || item.slot > MAX_SLOTS) continue;
            if (hasItem(item)) requestItem(item.name);
            changes[entry.inventory && entry.inventory !== 'player' ? 'right' : 'left'].push(withDurability(item));
        }
        const next = {};
        for (const side of ['left', 'right']) {
            let value = changes[side].length ? replaceSlots(state[side], changes[side]) : state[side];
            if (isRecord(data.weightData) && data.weightData.inventoryId === value.id) {
                value = { ...value, maxWeight: data.weightData.maxWeight };
            }
            if (isRecord(data.slotsData) && data.slotsData.inventoryId === value.id) {
                value = buildSide({ ...value, slots: data.slotsData.slots }, value);
            }
            if (value !== state[side]) next[side] = value;
        }
        if (next.left || next.right) set(next);
        if (state.selected && !hasItem(slotAt(state.selected))) set({ selected: null, submenu: null });
    }

    let noticeId = 0;
    function notice(data) {
        const [item, kind, count] = Array.isArray(data) ? data : [];
        if (!isRecord(item) || !item.name || state.visible) return;
        requestItem(item.name);
        const amount = Number(count) || 0;
        const existing = state.notices.find(entry => entry.item.name === item.name && entry.kind === kind
            && deepEqual(entry.item.metadata, item.metadata));
        const id = ++noticeId;
        const entry = { id, key: existing?.key || id, item, kind: boundedText(kind, '', 64), count: amount + (existing?.count || 0) };
        const rest = state.notices.filter(other => other !== existing);
        set({ notices: [...rest, entry].slice(-NOTICE_LIMIT) });
        setTimeout(() => set({ notices: state.notices.filter(other => other.id !== id) }), NOTICE_MS);
    }

    let hotbarTimer = 0;
    function toggleHotbar() {
        clearTimeout(hotbarTimer);
        if (state.visible) return;
        const hotbar = !state.hotbar;
        set({ hotbar });
        if (hotbar) hotbarTimer = setTimeout(() => set({ hotbar: false }), HOTBAR_MS);
    }

    function receive(message) {
        const { action, data } = message;
        const payload = isRecord(data) ? data : {};
        switch (action) {
            case 'init': {
                set({
                    locale: isRecord(payload.locale) ? payload.locale : {},
                    items: isRecord(payload.items) ? { ...payload.items } : {},
                    imagepath: boundedText(payload.imagepath, 'images', 512),
                    brokenImages: new Set()
                });
                if (isRecord(payload.leftInventory)) set({ left: buildSide(payload.leftInventory, state.left) });
                break;
            }
            case 'setupInventory': setup(payload); break;
            case 'refreshSlots': refresh(payload); break;
            case 'closeInventory': hide(); break;
            case 'setInventoryVisible': data ? set({ visible: true }) : hide(); break;
            case 'toggleHotbar': toggleHotbar(); break;
            case 'itemNotify': notice(data); break;
            case 'displayMetadata': {
                const known = new Set(state.metadata.map(entry => entry.metadata));
                const added = Object.values(data || {}).filter(entry => isRecord(entry) && isSafeObjectKey(entry.metadata)
                    && !known.has(entry.metadata)).map(entry => ({ metadata: entry.metadata, value: boundedText(entry.value, '', 80) }));
                if (added.length) set({ metadata: [...state.metadata, ...added].slice(0, 64) });
                break;
            }
            case 'reset':
                hide();
                set({ hotbar: false, notices: [], metadata: [], left: emptySide(), right: emptySide() });
                break;
        }
    }

    function retryImage(url, attempt) {
        if (attempt > IMAGE_RETRIES) return;
        setTimeout(() => {
            if (!state.brokenImages.has(url)) return;
            const probe = new Image();
            probe.onerror = () => retryImage(url, attempt + 1);
            probe.onload = () => {
                const brokenImages = new Set(state.brokenImages);
                brokenImages.delete(url);
                set({ brokenImages });
            };
            probe.src = url;
        }, IMAGE_RETRY_MS * attempt);
    }

    function markBroken(url) {
        if (state.brokenImages.has(url)) return;
        set({ brokenImages: new Set(state.brokenImages).add(url) });
        retryImage(url, 1);
    }

    function ItemImage({ item, broken }) {
        const url = imageOf(item);
        if (broken.has(url)) return h('span', { className: 'cx-inv-noimage' }, labelOf(typeof item === 'string' ? { name: item } : item));
        return h('img', { className: 'cx-inv-image', src: url, alt: '', draggable: false, onError: () => markBroken(url) });
    }

    const Tile = memo(function Tile({ item, side, type, hot, selected, lifted, spare, unavailable, refused, broken, label }) {
        const filled = hasItem(item);
        const classes = ['cx-inv-tile', hot ? 'is-hot' : '', filled ? 'is-filled' : '', selected ? 'is-selected' : '',
            lifted ? 'is-lifted' : '', spare ? 'is-spare' : '', unavailable ? 'is-unavailable' : '', refused ? 'is-refused' : ''].filter(Boolean);
        const durability = filled && item.durability < WORN_BELOW ? item.durability : undefined;
        const corner = !filled ? '' : type === 'shop' ? (item.price > 0 ? priceLabel(item) : '')
            : isMoney(item.name) ? `${localized('$')}${compact(item.count)}` : item.count > 1 ? compact(item.count) : '';
        if (corner || durability !== undefined) classes.push('has-footer');
        const currency = filled && type === 'shop' && item.price > 0 && item.currency && !isMoney(item.currency) ? item.currency : null;
        return h('button', {
            key: refused || 'tile',
            type: 'button',
            className: classes.join(' '),
            'data-side': side,
            'data-slot': item.slot,
            tabIndex: -1,
            'aria-label': filled ? `${label}${corner ? ` ${corner}` : ''}` : TEXT.emptySlot,
            'aria-pressed': filled ? selected : undefined
        },
            filled ? h(ItemImage, { item, broken }) : null,
            hot ? h(Keycap, { value: String(item.slot), size: 'sm', tone: selected ? 'ink' : 'paper', className: 'cx-inv-key' }) : null,
            durability !== undefined ? h(Meter, {
                value: durability / 100, size: 'sm', className: 'cx-inv-durability',
                tone: durability < 20 ? 'error' : 'warning'
            }) : null,
            corner ? h('span', { className: 'cx-inv-count' },
                currency ? h(ItemImage, { item: currency, broken }) : null, corner) : null
        );
    });

    function Tiles({ side, from, to, hot, view }) {
        const data = view[side];
        const lastUsed = data.items.reduce((last, item) => hasItem(item) ? item.slot : last, 0);
        const shownSlots = view.drag ? MAX_SLOTS : Math.max(FILLED_SLOTS, (Math.ceil(lastUsed / COLUMNS) + 1) * COLUMNS);
        return h('div', { className: `cx-inv-grid${hot ? ' is-hot' : ''}` }, data.items.slice(from, to).map(item => {
            const spot = { side, slot: item.slot };
            return h(Tile, {
                key: item.slot, item, side, type: data.type, hot,
                selected: sameSpot(view.selected, spot),
                lifted: sameSpot(view.drag, spot),
                spare: !hot && item.slot > shownSlots,
                unavailable: hasItem(item) && !isAvailable(item, data, view.left),
                refused: sameSpot(view.refused, spot) ? view.refused.id : 0,
                broken: view.brokenImages,
                label: hasItem(item) ? labelOf(item) : ''
            });
        }));
    }

    function RowScroller({ children }) {
        const ref = useRef(null);
        useLayoutEffect(() => {
            const fit = () => {
                const scroller = ref.current;
                const tile = scroller?.querySelector('.cx-inv-tile');
                if (!tile) return;
                scroller.style.maxHeight = '';
                const gap = parseFloat(getComputedStyle(tile.parentElement).rowGap) || 0;
                const row = tile.getBoundingClientRect().height + gap;
                const rows = Math.max(1, Math.floor((scroller.clientHeight + gap) / row));
                scroller.style.maxHeight = `${rows * row - gap}px`;
            };
            fit();
            window.addEventListener('resize', fit);
            return () => window.removeEventListener('resize', fit);
        }, []);
        return h('div', { ref, className: 'cx-inv-scroll' }, children);
    }

    function Panel({ side, view, hidden }) {
        const data = view[side];
        const carried = totalWeight(data);
        const limit = Number(data.maxWeight) || 0;
        const load = limit > 0 ? carried / limit : 0;
        const title = isGround(data.type) ? TEXT.ground
            : boundedText(data.label, '', 80) || (side === 'left' ? TEXT.pockets : TEXT.other);
        const isPlayer = side === 'left';
        const showsWeight = !isVendor(data.type) && limit > 0;
        return h('section', {
            className: `cx-inv-panel is-${side}${hidden ? ' is-hidden' : ''}${view.busy ? ' is-busy' : ''}`,
            'data-panel': side, 'aria-label': title, 'aria-hidden': hidden || undefined
        },
            h('header', { className: 'cx-inv-head' },
                h('h2', { className: 'cx-inv-title' }, title),
                showsWeight ? h('span', { className: `cx-inv-weight${load > 1 ? ' is-over' : ''}` },
                    `${kilograms(carried)} / ${kilograms(limit)} kg`) : null
            ),
            showsWeight ? h(Meter, { value: load, tone: load > 1 ? 'error' : load > 0.9 ? 'warning' : 'paper', className: 'cx-inv-load' })
                : h('span', { className: 'cx-inv-load' }),
            isPlayer ? h(Tiles, { side, from: 0, to: HOT_SLOTS, hot: true, view }) : null,
            h(RowScroller, null, h(Tiles, { side, from: isPlayer ? HOT_SLOTS : 0, to: MAX_SLOTS, hot: false, view }))
        );
    }

    function componentsOf(item) {
        const list = item.metadata?.components;
        return Array.isArray(list) ? list.filter(value => typeof value === 'string') : [];
    }

    function customButtons(item) {
        const list = Object.values(itemData(item.name)?.buttons || {});
        return list.map((button, index) => ({
            label: boundedText(isRecord(button) ? button.label : button, '', 60),
            group: isRecord(button) ? boundedText(button.group, '', 60) : '',
            index
        })).filter(button => button.label);
    }

    function actionsFor(spot, item, view) {
        const side = view[spot.side];
        const open = id => () => set({ submenu: id });
        if (view.submenu) {
            const back = { id: 'back', label: TEXT.back, run: open(null) };
            if (view.submenu === 'attachments') {
                return [...componentsOf(item).map(component => ({
                    id: `component-${component}`, label: labelOf({ name: component }),
                    run: () => { call('removeComponent', { component, slot: item.slot }); set({ submenu: null }); }
                })), back];
            }
            return [...customButtons(item).filter(button => button.group === view.submenu.slice(6)).map(button => ({
                id: `button-${button.index}`, label: button.label,
                run: () => call('useButton', { id: button.index + 1, slot: item.slot })
            })), back];
        }
        if (spot.side === 'right') {
            const label = side.type === 'shop' ? TEXT.buy : side.type === 'crafting' ? TEXT.craft : TEXT.take;
            const wanted = Math.min(view.amount || 1, item.count || Infinity);
            const total = side.type === 'shop' && item.price > 0 ? priceLabel({ ...item, price: item.price * wanted }) : '';
            const currency = total && item.currency && !isMoney(item.currency) ? ` ${labelOf({ name: item.currency })}` : '';
            return [{ id: 'take', label, note: `${total}${currency}`, primary: true, disabled: !isAvailable(item, side, view.left), run: () => quickMove(spot) }];
        }
        const actions = [
            { id: 'use', label: localized('ui_use'), primary: true, run: () => call('useItem', item.slot) },
            { id: 'give', label: localized('ui_give'), run: () => call('giveItem', { slot: item.slot, count: view.amount }) }
        ];
        if (view.right.type && !isVendor(view.right.type)) {
            actions.push({ id: 'move', label: isGround(view.right.type) ? localized('ui_drop') : TEXT.store, run: () => quickMove(spot) });
        }
        const groups = new Set();
        for (const button of customButtons(item)) {
            if (!button.group) {
                actions.push({ id: `button-${button.index}`, label: button.label,
                    run: () => call('useButton', { id: button.index + 1, slot: item.slot }) });
            } else if (!groups.has(button.group)) {
                groups.add(button.group);
                actions.push({ id: `group-${button.group}`, label: button.group, run: open(`group:${button.group}`) });
            }
        }
        return actions;
    }

    function inlineActionsFor(spot, item) {
        if (spot.side === 'right') return {};
        return {
            ...(Number(item.metadata?.ammo) > 0 ? { ammo: { label: TEXT.inlineRemove, title: localized('ui_remove_ammo'), run: () => call('removeAmmo', item.slot) } } : {}),
            ...(item.metadata?.serial ? { copy: { label: TEXT.inlineCopy, title: localized('ui_copy'), run: () => copyTextToClipboard(item.metadata.serial) } } : {}),
            ...(componentsOf(item).length ? { attachments: { label: TEXT.inlineAttachments, title: localized('ui_removeattachments'), run: () => set({ submenu: 'attachments' }) } } : {})
        };
    }

    function factsFor(item, side, view) {
        const metadata = item.metadata || {};
        const facts = [];
        const add = (label, value, action) => { if (value !== undefined && value !== null && value !== '') facts.push([label, value, action]); };
        if (side.type === 'crafting') {
            add(TEXT.time, `${(item.duration ?? 3000) / 1000}s`);
        } else if (side.type === 'shop') {
            if (item.count !== undefined) add(TEXT.stock, item.count === 0 ? TEXT.soldOut : grouped(item.count));
            if (item.weight) add(TEXT.weight, weightLabel(item.weight));
        } else if (item.weight) {
            add(TEXT.weight, weightLabel(item.weight));
        }
        if (side.type === 'crafting') return facts;
        if (item.count >= 100000) add(TEXT.amount, grouped(item.count));
        if (item.durability !== undefined) add(localized('ui_durability'), `${Math.trunc(item.durability)}%`);
        if (metadata.ammo !== undefined) add(localized('ui_ammo'), boundedText(metadata.ammo, '', 40), 'ammo');
        const ammoName = itemData(item.name)?.ammoName;
        if (ammoName) add(localized('ammo_type'), labelOf({ name: ammoName }));
        if (metadata.serial) add(localized('ui_serial'), boundedText(metadata.serial, '', 80), 'copy');
        const components = componentsOf(item);
        if (components.length) add(localized('ui_components'), components.map(name => labelOf({ name })).join(', '), 'attachments');
        if (metadata.weapontint) add(localized('ui_tint'), boundedText(metadata.weapontint, '', 40));
        for (const entry of view.metadata) {
            if (own(metadata, entry.metadata)) add(entry.value, boundedText(metadata[entry.metadata], '', 200));
        }
        return facts;
    }

    function Ingredients({ item, view }) {
        const list = Object.entries(item.ingredients || {}).sort((a, b) => a[1] - b[1]);
        if (!list.length) return null;
        return h('div', { className: 'cx-inv-needs' },
            h('span', { className: 'cx-inv-needs-title' }, TEXT.needs),
            list.map(([name, amount]) => h('span', {
                key: name, className: `cx-inv-need${hasIngredient(name, amount, view.left) ? '' : ' is-missing'}`
            },
                h('span', { className: 'cx-inv-need-image' }, view.brokenImages.has(imageOf(name))
                    ? h('span', { className: 'cx-inv-need-letter' }, labelOf({ name }).charAt(0)) : h(ItemImage, { item: name, broken: view.brokenImages })),
                h('span', { className: 'cx-inv-need-name' }, labelOf({ name })),
                h('span', { className: 'cx-inv-need-count' }, amount >= 1 ? `${compact(heldCount(name, view.left))} / ${grouped(amount)}`
                    : amount > 0 ? TEXT.durabilityCost.replace('{percent}', `${Math.round(amount * 100)}%`) : '')
            ))
        );
    }

    function Details({ view }) {
        const ref = useRef(null);
        const anchor = view.drag || view.selected || view.hovered;
        const anchorKey = anchor ? `${anchor.side}:${anchor.slot}` : '';
        useLayoutEffect(() => {
            const card = ref.current;
            const tile = anchor ? tileElement(anchor) : null;
            if (!card || !tile) return;
            const top = tile.closest('.cx-inv-panel').querySelector('.cx-inv-grid').getBoundingClientRect().top;
            const foot = document.querySelector('.cx-inv-foot')?.getBoundingClientRect().top ?? window.innerHeight;
            const limit = Math.max(top, foot - card.offsetHeight - 16);
            card.style.top = `${Math.round(clamp(tile.getBoundingClientRect().top, top, limit))}px`;
        }, [anchorKey, view.submenu, Boolean(view.selected)]);
        const spot = view.drag || view.selected || view.hovered;
        const item = spot ? view[spot.side].items[spot.slot - 1] : null;
        if (!hasItem(item)) return null;
        const side = view[spot.side];
        const active = Boolean(view.drag || view.selected);
        const actions = active ? actionsFor(spot, item, view) : [];
        const inline = view.selected && !view.drag && !view.submenu ? inlineActionsFor(spot, item) : {};
        const description = plainText(item.metadata?.description || itemData(item.name)?.description);
        const kind = boundedText(item.metadata?.type, '', 80);
        return h('aside', { ref, className: `cx-inv-details is-${spot.side}`, 'aria-live': 'polite' },
            h('h3', { className: 'cx-inv-name' }, labelOf(item)),
            kind ? h('p', { className: 'cx-inv-kind' }, kind) : null,
            description ? h('p', { className: 'cx-inv-description' }, description) : null,
            h('dl', { className: 'cx-inv-facts' }, factsFor(item, side, view).map(([label, value, action], index) =>
                h('div', { key: `${label}-${index}` }, h('dt', null, label), h('dd', null, value),
                    inline[action] ? h('button', {
                        type: 'button', className: 'cx-inv-inline', 'data-action': action, 'aria-label': inline[action].title, onClick: inline[action].run
                    }, inline[action].label) : null))),
            side.type === 'crafting' ? h(Ingredients, { item, view }) : null,
            view.selected && !view.drag && !view.submenu && (item.count > 1 || isVendor(side.type)) ? h(Amount, { view }) : null,
            view.submenu === 'attachments' ? h('p', { className: 'cx-inv-needs-title is-heading' }, localized('ui_removeattachments')) : null,
            actions.length ? h('div', { className: 'cx-inv-actions' }, actions.map(action => h('button', {
                key: action.id, type: 'button', disabled: action.disabled === true, 'data-action': action.id,
                className: `cx-inv-action${action.primary ? ' is-primary' : ''}${action.id === 'back' ? ' is-back' : ''}`, onClick: action.run
            }, h('span', null, action.label), action.note ? h('span', { className: 'cx-inv-action-note' }, action.note) : null))) : null
        );
    }

    function Amount({ view }) {
        const change = value => set({ amount: clamp(Math.floor(Number(value) || 0), 0, MAX_AMOUNT) });
        return h('label', { className: 'cx-inv-amount', onWheel: event => change(state.amount + (event.deltaY < 0 ? 1 : -1)) },
            h('span', { className: 'cx-inv-amount-label' }, TEXT.amount),
            h('input', {
                className: 'cx-inv-amount-input', type: 'text', inputMode: 'numeric', maxLength: 9, spellCheck: false,
                placeholder: isVendor(view.right.type) ? '1' : TEXT.all,
                value: view.amount > 0 ? String(view.amount) : '',
                onChange: event => change(event.target.value.replace(/\D/g, '')),
                onKeyDown: event => { if (event.key === 'Enter') event.currentTarget.blur(); }
            })
        );
    }

    function NameTag({ view }) {
        const ref = useRef(null);
        const spot = !view.drag && view.selected && !sameSpot(view.selected, view.hovered) ? view.hovered : null;
        const item = spot ? view[spot.side].items[spot.slot - 1] : null;
        const shown = hasItem(item) && !view.brokenImages.has(imageOf(item));
        useLayoutEffect(() => {
            const tag = ref.current;
            const tile = shown ? tileElement(spot) : null;
            if (!tag || !tile) return;
            const box = tile.getBoundingClientRect();
            const width = tag.offsetWidth;
            const x = clamp(box.left + box.width / 2 - width / 2, 8, Math.max(8, window.innerWidth - width - 8));
            tag.style.transform = `translate(${Math.round(x)}px, ${Math.round(box.bottom - tag.offsetHeight)}px)`;
        });
        return shown ? h('div', { ref, className: 'cx-inv-tag' }, labelOf(item)) : null;
    }

    const tileElement = spot => document.querySelector(`.cx-inv-tile[data-side="${spot.side}"][data-slot="${spot.slot}"]`);
    const spotOf = element => {
        const tile = element?.closest?.('.cx-inv-tile[data-side]');
        return tile ? { side: tile.dataset.side, slot: Number(tile.dataset.slot) } : null;
    };

    function dropAt(from, x, y, half) {
        const element = document.elementFromPoint(x, y);
        const target = spotOf(element);
        if (target) return move(from, target.side, target.slot, half);
        const action = element?.closest?.('[data-action]');
        if (action) return action.click();
        const panel = element?.closest?.('[data-panel]');
        if (panel && panel.dataset.panel !== from.side) return move(from, panel.dataset.panel, null, half);
        return undefined;
    }

    function usePointer(rootRef, ghostRef, visible) {
        useEffect(() => {
            if (!visible) return undefined;
            let press = null;
            const place = event => {
                if (ghostRef.current) ghostRef.current.style.transform = `translate(${event.clientX}px, ${event.clientY}px) translate(-50%, -50%)`;
            };
            const down = event => {
                if (!rootRef.current?.contains(event.target)) return;
                const editing = document.activeElement?.matches?.('.cx-inv-amount-input');
                if (editing && !event.target.closest('.cx-inv-amount')) document.activeElement.blur();
                const spot = spotOf(event.target);
                if (!spot) {
                    if (!event.target.closest('.cx-inv-details, .cx-inv-amount')) set({ selected: null, submenu: null });
                    return;
                }
                event.preventDefault();
                if (!hasItem(slotAt(spot))) { set({ selected: null, submenu: null }); return; }
                if (event.button === 2) { set({ selected: spot, submenu: null }); return; }
                if (event.button !== 0) return;
                if (event.ctrlKey) { quickMove(spot, event.shiftKey); return; }
                if (event.altKey) { if (spot.side === 'left') call('useItem', spot.slot); return; }
                press = { spot, x: event.clientX, y: event.clientY, dragging: false };
            };
            const moveTo = event => {
                if (!press) return;
                if (!press.dragging) {
                    if (Math.hypot(event.clientX - press.x, event.clientY - press.y) < DRAG_THRESHOLD || state.busy) return;
                    const item = slotAt(press.spot);
                    if (!hasItem(item) || !isAvailable(item, state[press.spot.side], state.left)) { press = null; return; }
                    press.dragging = true;
                    set({ drag: press.spot, hovered: null, submenu: null });
                }
                place(event);
            };
            const up = event => {
                const current = press;
                press = null;
                if (!current) return;
                if (!current.dragging) {
                    if (event.button === 0) set({ selected: sameSpot(state.selected, current.spot) ? null : current.spot, submenu: null });
                    return;
                }
                dropAt(current.spot, event.clientX, event.clientY, event.shiftKey);
                set({ drag: null });
            };
            const cancel = () => { press = null; if (state.drag) set({ drag: null }); };
            const over = event => {
                if (press?.dragging) return;
                const spot = spotOf(event.target);
                const next = spot && hasItem(slotAt(spot)) ? spot : null;
                if (next ? !sameSpot(next, state.hovered) : state.hovered) set({ hovered: next });
            };
            const menu = event => event.preventDefault();
            window.addEventListener('pointerdown', down);
            window.addEventListener('pointermove', moveTo);
            window.addEventListener('pointerup', up);
            window.addEventListener('pointercancel', cancel);
            window.addEventListener('blur', cancel);
            window.addEventListener('pointerover', over);
            window.addEventListener('contextmenu', menu);
            return () => {
                window.removeEventListener('pointerdown', down);
                window.removeEventListener('pointermove', moveTo);
                window.removeEventListener('pointerup', up);
                window.removeEventListener('pointercancel', cancel);
                window.removeEventListener('blur', cancel);
                window.removeEventListener('pointerover', over);
                window.removeEventListener('contextmenu', menu);
            };
        }, [visible, rootRef, ghostRef]);
    }

    function stepFocus(key) {
        const action = document.activeElement?.closest?.('.cx-inv-action');
        if (action && (key === 'ArrowUp' || key === 'ArrowDown')) {
            const list = [...document.querySelectorAll('.cx-inv-action:not([disabled])')];
            const index = list.indexOf(action) + (key === 'ArrowDown' ? 1 : -1);
            focusElement(list[(index + list.length) % list.length]);
            return;
        }
        const from = action ? state.selected : spotOf(document.activeElement) || state.selected || { side: 'left', slot: 0 };
        if (!from) return;
        const column = (from.slot - 1) % COLUMNS;
        let next = { ...from };
        if (action || from.slot === 0) next.slot = Math.max(1, from.slot);
        else if (key === 'ArrowUp') next.slot -= COLUMNS;
        else if (key === 'ArrowDown') next.slot += COLUMNS;
        else if (key === 'ArrowLeft') next = column === 0 && from.side === 'right' ? { side: 'left', slot: from.slot + COLUMNS - 1 } : { ...from, slot: from.slot - 1 };
        else if (key === 'ArrowRight') next = column === COLUMNS - 1 && from.side === 'left' ? { side: 'right', slot: from.slot - COLUMNS + 1 } : { ...from, slot: from.slot + 1 };
        const tile = tileElement(next);
        if (!tile || tile.closest('.is-hidden')) return;
        focusElement(tile);
        tile.scrollIntoView({ block: 'nearest' });
        set({ hovered: hasItem(slotAt(next)) ? next : null, ...(action ? {} : { selected: null, submenu: null }) });
    }

    function useKeys(visible) {
        useEffect(() => {
            if (!visible) return undefined;
            const down = event => {
                if (event.key === 'Tab') { event.preventDefault(); return; }
                if (event.key === 'Escape') { event.preventDefault(); event.stopPropagation(); close(); return; }
                if (event.target?.matches?.('input')) return;
                if (event.key.startsWith('Arrow')) { event.preventDefault(); stepFocus(event.key); return; }
                if (event.repeat) return;
                const spot = state.hovered || state.selected;
                if (event.key === 'Enter' && spotOf(document.activeElement)) {
                    event.preventDefault();
                    const target = spotOf(document.activeElement);
                    if (!hasItem(slotAt(target))) return;
                    set({ selected: target, submenu: null });
                    requestAnimationFrame(() => focusElement(document.querySelector('.cx-inv-action:not([disabled])')));
                    return;
                }
                if (!spot) return;
                const digit = /^Digit([1-5])$/.exec(event.code);
                if (digit && !state.drag) { event.preventDefault(); move(spot, 'left', Number(digit[1]), event.shiftKey); return; }
                if (event.ctrlKey && event.code === 'KeyC') {
                    const serial = slotAt(spot)?.metadata?.serial;
                    if (serial) copyTextToClipboard(serial);
                }
            };
            window.addEventListener('keydown', down, true);
            return () => window.removeEventListener('keydown', down, true);
        }, [visible]);
    }

    function Ghost({ view, ghostRef }) {
        const item = view.drag ? view[view.drag.side].items[view.drag.slot - 1] : null;
        return h('div', { ref: ghostRef, className: `cx-inv-ghost${hasItem(item) ? ' is-on' : ''}`, 'aria-hidden': 'true' },
            hasItem(item) ? h(ItemImage, { item, broken: view.brokenImages }) : null);
    }

    function Screen({ view }) {
        const rootRef = useRef(null);
        const ghostRef = useRef(null);
        usePointer(rootRef, ghostRef, view.visible);
        useKeys(view.visible);
        useEffect(() => {
            if (!view.visible) return undefined;
            focusElement(rootRef.current);
            return () => { if (rootRef.current?.contains(document.activeElement)) document.activeElement.blur(); };
        }, [view.visible]);
        const emptyGround = view.right.type === 'newdrop' && !view.drag;
        return h('div', { ref: rootRef, className: 'cx-inv', tabIndex: -1, role: 'dialog', 'aria-modal': 'true', 'aria-label': TEXT.pockets },
            h(Panel, { side: 'left', view, hidden: false }),
            view.right.type ? h(Panel, { side: 'right', view, hidden: emptyGround }) : null,
            h(Details, { view }),
            h('div', { className: 'cx-inv-foot' },
                h(ControlsLegend, {
                    align: 'center',
                    items: [
                        { keys: 'SHIFT', label: TEXT.hintHalf }, { keys: 'CTRL', label: TEXT.hintQuick },
                        { keys: 'ALT', label: TEXT.hintUse }, { keys: '1-5', label: TEXT.hintSlot }, { keys: 'TAB', label: TEXT.hintClose }
                    ]
                })
            ),
            h(NameTag, { view }),
            h(Ghost, { view, ghostRef })
        );
    }

    function Hotbar({ view }) {
        if (!view.hotbar || view.visible) return null;
        return h('div', { className: 'cx-inv-hotbar', 'aria-hidden': 'true' }, h(Tiles, { side: 'left', from: 0, to: HOT_SLOTS, hot: true, view: { ...view, selected: null } }));
    }

    function Notices({ view }) {
        if (!view.notices.length || view.visible) return null;
        return h('div', { className: 'cx-inv-notices', role: 'status' }, view.notices.map(entry => h('div', { key: entry.key, className: 'cx-inv-notice' },
            h('span', { className: 'cx-inv-notice-image' }, h(ItemImage, { item: entry.item, broken: view.brokenImages })),
            h('span', { className: 'cx-inv-notice-copy' },
                h('span', { className: 'cx-inv-notice-kind' }, `${localized(entry.kind)}${entry.count > 0 ? ` ${isMoney(entry.item.name) ? localized('$') : ''}${compact(entry.count)}` : ''}`),
                h('span', { className: 'cx-inv-notice-name' }, labelOf(entry.item)))
        )));
    }

    function Surface() {
        const view = useStore();
        useEffect(() => {
            const listen = event => {
                const message = normalizeNuiMessage(event);
                if (message?.action === 'oxInventory' && typeof message.data.action === 'string') receive(message.data);
            };
            window.addEventListener('message', listen);
            nuiPost('oxInventoryReady', {});
            return () => window.removeEventListener('message', listen);
        }, []);
        return h(React.Fragment, null,
            view.visible ? h(Screen, { view }) : null,
            h(Hotbar, { view }),
            h(Notices, { view })
        );
    }

    root.CortexInventory = Object.freeze({ Surface });
})(window);
