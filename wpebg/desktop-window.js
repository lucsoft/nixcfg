// Web and scene wallpapers draw in a helper process, one per monitor. The
// Shell starts each as its own Wayland client, so it can tell the helper's
// window apart and turn it into the desktop: below every window, on every
// workspace, outside the window lists and the overview.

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
        this._windowId = global.display.connect('window-created', (_display, window) => this._claim(window));
        this._monitorsId = Main.layoutManager.connect('monitors-changed', () => this._start());
        this._start();
    }

    destroy() {
        global.display.disconnect(this._windowId);
        Main.layoutManager.disconnect(this._monitorsId);
        this._stop();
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
                client, monitor: monitor.index, paused: false,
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
    }
}
