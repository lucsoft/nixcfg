// Reads the menus of programs over D-Bus for shell/AppMenu.qml: commands come
// in as lines of JSON, what is found goes out the same way. Programs look for
// the registrar's name before they offer a menu at all.

import Gio from 'gi://Gio';
import GioUnix from 'gi://GioUnix';
import GLib from 'gi://GLib';
import System from 'system';

const NAME = 'com.canonical.AppMenu.Registrar', MENU = 'com.canonical.dbusmenu';
const bus = Gio.DBus.session;
const windows = new Map(); // "service id" → what is told about it
const known = new Set();   // "service path" of every menu asked for

const tell = message => print(JSON.stringify(message));
const call = (service, path, name, method, args, type) =>
    bus.call(service, path, name, method, args, type ? new GLib.VariantType(type) : null, Gio.DBusCallFlags.NO_AUTO_START, 3000, null);
Gio._promisify(Gio.DBusConnection.prototype, 'call');
Gio._promisify(Gio.DataInputStream.prototype, 'read_line_async', 'read_line_finish_utf8');

const registrar = Gio.DBusExportedObject.wrapJSObject(`<node><interface name="${NAME}">
  <method name="RegisterWindow"><arg type="u" direction="in"/><arg type="o" direction="in"/></method>
  <method name="UnregisterWindow"><arg type="u" direction="in"/></method>
  <method name="GetMenuForWindow"><arg type="u" direction="in"/><arg type="s" direction="out"/><arg type="o" direction="out"/></method>
</interface></node>`, {
    async RegisterWindowAsync([id, path], invocation) {
        const service = invocation.get_sender();
        invocation.return_value(null);
        try {
            const pid = (await call('org.freedesktop.DBus', '/', 'org.freedesktop.DBus', 'GetConnectionUnixProcessID', new GLib.Variant('(s)', [service]), '(u)')).deepUnpack()[0];
            windows.set(`${service} ${id}`, { pid, id, service, path });
            tell({ windows: [...windows.values()] });
        } catch { /* gone again */ }
    },
    UnregisterWindowAsync([id], invocation) {
        windows.delete(`${invocation.get_sender()} ${id}`);
        invocation.return_value(null);
        tell({ windows: [...windows.values()] });
    },
    GetMenuForWindowAsync([id], invocation) {
        const found = [...windows.values()].find(window => window.id === id);
        invocation.return_value(new GLib.Variant('(so)', [found?.service ?? '', found?.path ?? '/']));
    },
});
registrar.export(bus, '/com/canonical/AppMenu/Registrar');
Gio.bus_own_name_on_connection(bus, NAME, Gio.BusNameOwnerFlags.REPLACE, null, null);

bus.signal_subscribe('org.freedesktop.DBus', 'org.freedesktop.DBus', 'NameOwnerChanged', null, null, Gio.DBusSignalFlags.NONE, (_bus, _sender, _path, _name, _signal, args) => {
    const [name, , owner] = args.deepUnpack();
    if (owner) return;
    for (const key of known) if (key.startsWith(`${name} `)) known.delete(key);
    const before = windows.size;
    for (const [key, window] of windows) if (window.service === name) windows.delete(key);
    if (windows.size !== before) tell({ windows: [...windows.values()] });
});
for (const signal of ['LayoutUpdated', 'ItemsPropertiesUpdated']) {
    bus.signal_subscribe(null, MENU, signal, null, null, Gio.DBusSignalFlags.NONE, (_bus, service, path) => {
        if (known.has(`${service} ${path}`)) tell({ changed: { service, path } });
    });
}

const KEYS = { Control: ['Ctrl', 'Strg'], Shift: ['Shift', 'Umschalt'], Super: ['Super', 'Super'], Alt: ['Alt', 'Alt'] };
const german = (GLib.getenv('LC_ALL') || GLib.getenv('LC_MESSAGES') || GLib.getenv('LANG') || '').startsWith('de');
function item([id, props]) {
    const raw = props.label ?? '';
    return {
        id,
        text: raw.replace(/_(.)/g, '$1'),
        letter: (raw.replaceAll('__', '').match(/_(.)/)?.[1] ?? raw[0] ?? '').toLowerCase(),
        line: props.type === 'separator',
        enabled: props.enabled ?? true,
        more: props['children-display'] === 'submenu',
        checked: !!props['toggle-type'] && props['toggle-state'] === 1,
        keys: (props.shortcut?.[0] ?? []).map(key => KEYS[key]?.[german ? 1 : 0] ?? (key.length === 1 ? key.toUpperCase() : key)).join(' '),
    };
}
// No lines at either end, and never two in a row.
const tidy = items => items.filter((entry, i) => !entry.line || (i > 0 && !items[i - 1].line && items.slice(i).some(other => !other.line)));

const commands = {
    // `show` lets the program fill the menu first. Not when reading again after
    // a change: that may be a change, too.
    async read({ service, path, id, show }) {
        const key = `${service} ${path}`;
        known.add(key);
        let items = [];
        // A program may name its menu a moment before it is there.
        for (let wait = 50; wait < 4000; wait *= 2) {
            try {
                if (show) await call(service, path, MENU, 'AboutToShow', new GLib.Variant('(i)', [id]), null).catch(() => {});
                const layout = await call(service, path, MENU, 'GetLayout', new GLib.Variant('(iias)', [id, 1, []]), '(u(ia{sv}av))');
                items = tidy(layout.recursiveUnpack()[1][2].filter(([, props]) => props.visible ?? true).map(item));
            } catch { /* not yet, or never */ }
            if (items.length || id !== 0 || !show || !known.has(key)) break;
            await new Promise(done => GLib.timeout_add(GLib.PRIORITY_DEFAULT, wait, () => { done(); return GLib.SOURCE_REMOVE; }));
        }
        tell({ menu: { service, path, id, items } });
    },
    async click({ service, path, id }) {
        await call(service, path, MENU, 'Event', new GLib.Variant('(isvu)', [id, 'clicked', new GLib.Variant('i', 0), 0]), null);
    },
};

const input = new Gio.DataInputStream({ base_stream: new GioUnix.InputStream({ fd: 0, close_fd: false }) });
const loop = new GLib.MainLoop(null, false);
(async () => {
    for (let line; ([line] = await input.read_line_async(GLib.PRIORITY_DEFAULT, null)) && line !== null;) {
        const { command, ...args } = JSON.parse(line);
        commands[command](args).catch(error => printerr(error.message));
    }
    loop.quit();
})().catch(error => { printerr(error.message); loop.quit(); });
await loop.runAsync();
System.exit(0);
