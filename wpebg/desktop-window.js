// Web and scene wallpapers draw in a helper process, one per monitor. The
// Shell starts each as its own Wayland client, so it can tell the helper's
// window apart. That window is only the source: it stays invisible below
// everything, and every background actor of its monitor shows a clone of
// it. So the wallpaper is the background itself, wherever the Shell draws
// one: the desktop, the overview's workspaces, blurred panels.

import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Meta from 'gi://Meta';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';

const SIGCONT = 18;
const SIGSTOP = 19;

export class DesktopWindows {
    // argv(monitor) gives the helper command for one monitor; failed(message)
    // runs once when a helper exits on its own.
    constructor(argv, failed) {
        this._argv = argv;
        this._failed = failed;
        this._helpers = [];
        this._backgrounds = new Map();
        this._windowId = global.display.connect('window-created', (_display, window) => this._claim(window));
        this._monitorsId = Main.layoutManager.connect('monitors-changed', () => this._start());
        this._start();
    }

    destroy() {
        global.display.disconnect(this._windowId);
        Main.layoutManager.disconnect(this._monitorsId);
        this._stop();
        for (const background of [...this._backgrounds.keys()])
            this.detach(background);
    }

    attach(background) {
        if (this._backgrounds.has(background))
            return;
        const entry = { clone: null, destroyId: background.connect('destroy', () => this._backgrounds.delete(background)) };
        this._backgrounds.set(background, entry);
        this._clone(background, entry);
    }

    detach(background) {
        const entry = this._backgrounds.get(background);
        if (!entry)
            return;
        this._backgrounds.delete(background);
        background.disconnect(entry.destroyId);
        entry.clone?.destroy();
    }

    // A stopped helper keeps its window and its last frame; Mutter sends
    // it nothing it must answer while the desktop is covered.
    setPaused(index, paused) {
        for (const helper of this._helpers) {
            if (helper.monitor === index && helper.paused !== paused) {
                helper.paused = paused;
                helper.client.get_subprocess().send_signal(paused ? SIGSTOP : SIGCONT);
            }
        }
    }

    _clone(background, entry) {
        entry.clone?.destroy();
        entry.clone = null;
        const source = this._helpers.find(({ monitor }) => monitor === background.monitor)?.actor;
        if (!source)
            return;
        entry.clone = new Clutter.Clone({ source });
        entry.clone.add_constraint(new Clutter.BindConstraint({
            source: background, coordinate: Clutter.BindCoordinate.SIZE,
        }));
        background.add_child(entry.clone);
    }

    _start() {
        this._stop();
        for (const monitor of Main.layoutManager.monitors) {
            const launcher = new Gio.SubprocessLauncher({ flags: Gio.SubprocessFlags.STDOUT_SILENCE });
            launcher.set_cwd(GLib.get_tmp_dir());
            let client;
            try {
                client = Meta.WaylandClient.new_subprocess(global.context, launcher, this._argv(monitor));
            } catch (error) {
                this._fail(error.message);
                return;
            }
            const helper = {
                client, monitor: monitor.index, paused: false, actor: null,
                geometry: [monitor.x, monitor.y, monitor.width, monitor.height],
            };
            this._helpers.push(helper);
            const process = client.get_subprocess();
            process.wait_async(null, () => {
                if (this._helpers.includes(helper))
                    this._fail(`the renderer exited with status ${process.get_exit_status()}`);
            });
        }
    }

    _stop() {
        const helpers = this._helpers;
        this._helpers = [];
        for (const { client } of helpers)
            client.get_subprocess().force_exit();
        for (const entry of this._backgrounds.values()) {
            entry.clone?.destroy();
            entry.clone = null;
        }
    }

    _fail(message) {
        this._stop();
        this._failed?.(message);
        this._failed = null;
    }

    // Before the first configure, so the helper draws at the monitor's size
    // and not at the work area's.
    _claim(window) {
        const helper = this._helpers.find(({ client }) => client.owns_window(window));
        if (!helper)
            return;
        window.set_type(Meta.WindowType.DESKTOP);
        window.hide_from_window_list();
        window.stick();
        window.move_resize_frame(false, ...helper.geometry);

        const shown = window.connect('shown', () => {
            window.disconnect(shown);
            const actor = window.get_compositor_private();
            if (!actor || !this._helpers.includes(helper))
                return;
            // Transparent, not hidden: a clone draws it at its own opacity,
            // and Mutter keeps sending the helper frame callbacks.
            actor.opacity = 0;
            helper.actor = actor;
            actor.connect('destroy', () => {
                if (helper.actor === actor)
                    helper.actor = null;
            });
            for (const [background, entry] of this._backgrounds) {
                if (background.monitor === helper.monitor)
                    this._clone(background, entry);
            }
        });
    }
}
