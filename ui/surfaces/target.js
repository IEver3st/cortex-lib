(function (root) {
    'use strict';

    const h = React.createElement;
    const { useEffect, useLayoutEffect, useRef, useState } = React;

    const MAX_LABEL = 160;
    const LONG_LABEL = 30;
    const VISIBLE_ROWS = 5;
    const SLIDE_MS = 150;
    const USED_MS = 150;
    const CLOSED = Object.freeze({ visible: false, used: false, selected: 0, options: [] });
    const parser = new DOMParser();
    const ICON_CLASS = /^fa[a-z0-9-]*$/;

    function plainText(value) {
        const text = String(value ?? '');
        const plain = /[<&]/.test(text) ? parser.parseFromString(text, 'text/html').body.textContent : text;
        return plain.trim().slice(0, MAX_LABEL);
    }

    function safeColor(value) {
        return typeof value === 'string' && value.length <= 64 && CSS.supports('color', value) ? value : undefined;
    }

    function iconClass(value) {
        if (typeof value !== 'string') return '';
        return value.slice(0, 128).split(/\s+/).filter(name => ICON_CLASS.test(name)).join(' ');
    }

    function collect(list, type, zone, into) {
        if (!Array.isArray(list)) return;
        list.forEach((option, index) => {
            if (!option || option.hide) return;
            into.push({
                key: `${type}:${zone || 0}:${index}:${option.name || option.label || ''}`,
                type,
                id: index + 1,
                zone,
                back: option.name === 'builtin:goback',
                label: plainText(option.label),
                icon: iconClass(option.icon),
                color: safeColor(option.iconColor)
            });
        });
    }

    function readOptions(data) {
        const options = [];
        if (data.options && typeof data.options === 'object') {
            Object.keys(data.options).forEach(type => collect(data.options[type], type, undefined, options));
        }
        if (Array.isArray(data.zones)) data.zones.forEach((list, index) => collect(list, 'zones', index + 1, options));
        return options;
    }

    function firstChoice(options) {
        return Math.max(0, options.findIndex(option => !option.back));
    }

    function reduce(state, data) {
        switch (data.event) {
            case 'visible':
                return data.state ? { ...CLOSED, visible: true } : CLOSED;
            case 'leftTarget':
                return state.options.length ? { ...state, used: false, selected: 0, options: [] } : state;
            case 'setTarget': {
                const options = readOptions(data);
                const held = state.options[state.selected]?.key;
                const kept = options.findIndex(option => option.key === held);
                return { ...state, used: false, options, selected: kept >= 0 ? kept : firstChoice(options) };
            }
            case 'step': {
                const selected = Math.max(0, Math.min(state.options.length - 1, state.selected + Math.sign(Number(data.delta) || 0)));
                return selected === state.selected ? state : { ...state, used: false, selected };
            }
            case 'use':
                return state.options.length ? { ...state, used: true } : state;
            default:
                return state;
        }
    }

    function hugText(label) {
        label.style.width = '';
        const text = document.createRange();
        text.selectNodeContents(label);
        const style = getComputedStyle(label);
        const padding = parseFloat(style.paddingLeft) + parseFloat(style.paddingRight);
        label.style.width = `${Math.ceil(text.getBoundingClientRect().width + padding) + 1}px`;
    }

    function Icon({ option }) {
        const ref = useRef(null);
        const [known, setKnown] = useState(true);
        useLayoutEffect(() => {
            setKnown(!option.icon || getComputedStyle(ref.current).getPropertyValue('--fa').trim() !== '');
        }, [option.icon]);
        return h('span', { className: 'cx-target-icon', 'aria-hidden': 'true', style: option.color ? { '--cx-target-icon': option.color } : undefined },
            h('i', { key: option.icon, ref, className: option.icon && known ? option.icon : 'cx-target-dot' }));
    }

    function Row({ option, selected, peek, button }) {
        const label = h('span', { className: 'cx-target-label' }, option.label);
        return h('div', {
            className: `cx-target-option${selected ? ' is-selected' : ''}${peek ? ' is-peek' : ''}`,
            role: 'option',
            'aria-selected': selected
        },
            h('span', { className: 'cx-target-pip' }, h(Icon, { option })),
            selected ? h('span', { className: `cx-target-strip${option.label.length > LONG_LABEL ? ' is-long' : ''}` }, label,
                root.CortexInteractionKey.render(h, { item: { key: button }, className: 'cx-target-click', decorative: true })) : label);
    }

    function List({ options, selected, button }) {
        const ref = useRef(null);
        const last = useRef(selected);
        const count = options.length;
        const start = Math.max(0, Math.min(count - VISIBLE_ROWS, selected - Math.floor(VISIBLE_ROWS / 2)));
        const end = Math.min(count, start + VISIBLE_ROWS);
        const from = Math.max(0, start - 1);
        useLayoutEffect(() => {
            const list = ref.current;
            const row = list.querySelector('.is-selected');
            const long = list.querySelector('.is-long .cx-target-label');
            if (long) hugText(long);
            list.style.marginTop = `${-(row.offsetTop + row.offsetHeight / 2)}px`;
            const moved = Math.sign(selected - last.current);
            last.current = selected;
            const still = document.documentElement.classList.contains('cortex-reduced-motion') || root.matchMedia('(prefers-reduced-motion: reduce)').matches;
            if (!moved || still) return;
            const near = list.querySelector('.cx-target-option:not(.is-selected)');
            list.animate([{ transform: `translateY(${moved * near.offsetHeight}px)` }, { transform: 'none' }],
                { duration: SLIDE_MS, easing: 'cubic-bezier(0.2, 0.8, 0.2, 1)' });
        });
        return h('div', { ref, className: 'cx-target-list', role: 'listbox' }, options.slice(from, end + 1).map((option, offset) => {
            const index = from + offset;
            return h(Row, { key: option.key, option, button, selected: index === selected, peek: index < start || index >= end });
        }));
    }

    function Surface() {
        const [state, setState] = useState(CLOSED);
        const [button, setButton] = useState('LMB');
        const current = useRef(CLOSED);
        useEffect(() => {
            let closing = 0;
            const commit = next => {
                current.current = next;
                setState(next);
            };
            const listen = event => {
                const message = normalizeNuiMessage(event);
                if (message?.action !== 'oxTarget' || !message.data) return;
                const data = message.data;
                if (data.event === 'button') return setButton(data.key === 'RMB' ? 'RMB' : 'LMB');
                root.clearTimeout(closing);
                const before = current.current;
                const next = reduce(before, data);
                if (data.event === 'use' && next.used) {
                    const option = next.options[next.selected];
                    nuiPost('oxTargetSelect', { type: option.type, id: option.id, zone: option.zone });
                }
                if (before.used && next === CLOSED) closing = root.setTimeout(() => commit(CLOSED), USED_MS);
                else commit(next);
            };
            root.addEventListener('message', listen);
            return () => {
                root.clearTimeout(closing);
                root.removeEventListener('message', listen);
            };
        }, []);
        if (!state.visible) return null;
        return h('div', { className: `cx-target${state.used ? ' is-used' : ''}` },
            state.options.length
                ? h(List, { options: state.options, selected: state.selected, button })
                : h('div', { className: 'cx-target-ring' }));
    }

    root.CortexTarget = Object.freeze({ Surface });
})(window);
