import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Meta from 'gi://Meta';

// The player and the effect, in C. home.nix puts the typelib on
// GI_TYPELIB_PATH, which the Shell only reads at login.
import WpeBg from 'gi://WpeBg';

import * as Background from 'resource:///org/gnome/shell/ui/background.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import { Extension } from 'resource:///org/gnome/shell/extensions/extension.js';

import { DesktopWindows } from './desktop-window.js';
import { PREVIEW_BUS, PREVIEW_SECONDS, isPlayable, readProject, wallpaperEngineAssets } from './workshop.js';

const EFFECT_NAME = 'wpebg';
const PREVIEW_XML = `<node>
    <interface name="${PREVIEW_BUS.interface}">
        <method name="Start">
            <arg type="s" direction="in" name="directory"/>
        </method>
        <method name="Stop"/>
    </interface>
</node>`;

export default class WpeBgExtension extends Extension {
    enable() {
        this._settings = this.getSettings();
        this._actors = new Map();
        this._active = false;
        this._desktop = null;
        this._preview = null;
        this._previewTimeout = 0;
        this._previewWatch = 0;

        const context = global.stage.context.get_backend().get_cogl_context();
        this._player = WpeBg.Player.new(context);
        this._errorId = this._player.connect('error', (_p, message) => {
            console.error(`wpebg: ${this._project?.title ?? '?'} — ${message}`);
            if (this._clearPreview())
                this._load();
        });

        this._settingsIds = [
            this._settings.connect('changed::item', () => {
                this._clearPreview();
                this._load();
            }),
            this._settings.connect('changed::pause-fullscreen', () => this._updatePaused()),
        ];

        this._displayId = global.display.connect(
            'in-fullscreen-changed', () => this._updatePaused());
        this._sessionId = Main.sessionMode.connect(
            'updated', () => this._updatePaused());

        // Hook background creation so the video also reaches workspace
        // backgrounds created later by the overview.
        const self = this;
        this._origCreateActor = Background.BackgroundManager.prototype._createBackgroundActor;
        this._patchedCreateActor = function () {
            const actor = self._origCreateActor.call(this);
            self._attach(actor);
            return actor;
        };
        Background.BackgroundManager.prototype._createBackgroundActor =
            this._patchedCreateActor;

        this._previewBus = Gio.DBusExportedObject.wrapJSObject(PREVIEW_XML, {
            StartAsync: ([dir], invocation) => {
                const project = GLib.path_is_absolute(dir) ? readProject(dir) : null;
                if (!isPlayable(project)) {
                    invocation.return_dbus_error(`${PREVIEW_BUS.interface}.InvalidWallpaper`,
                        'The wallpaper cannot be shown');
                    return;
                }

                this._clearPreview();
                const owner = invocation.get_sender();
                this._preview = { owner, project };
                this._previewWatch = Gio.bus_watch_name_on_connection(invocation.get_connection(), owner,
                    Gio.BusNameWatcherFlags.NONE, null, () => {
                        if (this._preview?.owner === owner && this._clearPreview())
                            this._load();
                    });
                this._previewTimeout = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, PREVIEW_SECONDS, () => {
                    this._previewTimeout = 0;
                    if (this._clearPreview())
                        this._load();
                    return GLib.SOURCE_REMOVE;
                });
                this._load();
                invocation.return_value(null);
            },
            StopAsync: (_params, invocation) => {
                if (this._preview?.owner === invocation.get_sender() && this._clearPreview())
                    this._load();
                invocation.return_value(null);
            },
        });
        this._previewBus.export(Gio.DBus.session, PREVIEW_BUS.path);
        this._load();
    }

    disable() {
        this._previewBus.unexport();
        this._previewBus = null;
        this._clearPreview();
        this._stopDesktop();

        if (Background.BackgroundManager.prototype._createBackgroundActor ===
            this._patchedCreateActor) {
            Background.BackgroundManager.prototype._createBackgroundActor =
                this._origCreateActor;
        }
        this._origCreateActor = this._patchedCreateActor = null;

        for (const id of this._settingsIds)
            this._settings.disconnect(id);
        global.display.disconnect(this._displayId);
        Main.sessionMode.disconnect(this._sessionId);

        this._detachAll();

        // Stopping is what lets go of the decoder and the file; dropping the
        // last reference does the rest.
        this._player.set_uri(null);
        this._player.disconnect(this._errorId);
        this._player = null;

        this._settings = null;
        this._project = null;
    }

    // ---- the chosen item ---------------------------------------------------

    _clearPreview() {
        if (!this._preview)
            return false;
        this._preview = null;
        if (this._previewTimeout) {
            GLib.Source.remove(this._previewTimeout);
            this._previewTimeout = 0;
        }
        if (this._previewWatch) {
            Gio.bus_unwatch_name(this._previewWatch);
            this._previewWatch = 0;
        }
        return true;
    }

    _load() {
        const dir = this._preview?.project.dir ?? this._settings.get_string('item');
        const project = this._preview?.project ?? (dir ? readProject(dir) : null);

        if (dir && !project)
            console.error(`wpebg: ${dir} has no readable project.json`);
        else if (project && !isPlayable(project))
            console.error(`wpebg: ${project.title} is a ${project.type} wallpaper, which wpebg cannot show`);

        this._stopDesktop();
        this._project = isPlayable(project) ? project : null;
        this._active = Boolean(this._project?.video);

        if (!this._active) {
            this._detachAll();
            this._player.set_uri(null);
            if (this._project)
                this._startDesktop(this._project);
            return;
        }

        this._player.set_uri(Gio.File.new_for_path(this._project.video).get_uri());
        this._forEachBackground(a => this._attach(a));
        this._updatePaused();
    }

    // ---- web and scene wallpapers -------------------------------------------

    _startDesktop(project) {
        const bin = name => GLib.canonicalize_filename(`../../../../bin/${name}`, this.path);
        let argv;
        if (project.page) {
            argv = ({ width, height }) => [bin('wpebg-web'), project.dir, `${width}`, `${height}`];
        } else {
            const assets = wallpaperEngineAssets();
            if (!assets) {
                console.error(`wpebg: ${project.title} needs the assets of Wallpaper Engine, ` +
                    'which Wallpaper Workshop downloads with the first scene wallpaper');
                return;
            }
            argv = ({ width, height }) => [bin('wpebg-scene'), '--assets-dir', assets, '--silent',
                '--fps', '30', '--window', `0x0x${width}x${height}`, '--scaling', 'fill', project.dir];
        }
        this._desktop = new DesktopWindows(argv, message => {
            console.error(`wpebg: ${project.title} — ${message}`);
            this._stopDesktop();
            if (this._clearPreview())
                this._load();
        });
        this._forEachBackground(a => this._desktop.attach(a));
        this._updatePaused();
    }

    _stopDesktop() {
        this._desktop?.destroy();
        this._desktop = null;
    }

    // ---- attaching to the Shell's background actors ------------------------

    _attach(actor) {
        this._desktop?.attach(actor);
        if (!this._active || this._actors.has(actor))
            return;

        const effect = WpeBg.Effect.new(this._player);

        actor.add_effect_with_name(EFFECT_NAME, effect);
        this._freeze(actor, effect);

        this._actors.set(actor, actor.connect('destroy', () => {
            this._actors.delete(actor);
        }));
    }

    _detachAll() {
        for (const [actor, handlerId] of this._actors) {
            actor.disconnect(handlerId);
            if (actor.get_effect(EFFECT_NAME))
                actor.remove_effect_by_name(EFFECT_NAME);
        }
        this._actors.clear();
    }

    _forEachBackground(fn, actor = global.stage) {
        if (actor instanceof Meta.BackgroundActor)
            fn(actor);
        for (const child of actor.get_children())
            this._forEachBackground(fn, child);
    }

    // ---- pausing ------------------------------------------------------------

    _fullscreen(monitor) {
        return this._settings.get_boolean('pause-fullscreen') &&
            global.display.get_monitor_in_fullscreen(monitor);
    }

    _freeze(actor, effect) {
        effect.set_frozen(this._fullscreen(actor.monitor));
    }

    // One video for every monitor, so a game on one screen freezes only that
    // screen's copy; the decoder stops once no screen is left to show it on,
    // or the session is locked.
    _updatePaused() {
        if (this._desktop) {
            for (const monitor of Main.layoutManager.monitors)
                this._desktop.setPaused(monitor.index, this._fullscreen(monitor.index) || Main.sessionMode.isLocked);
        }
        if (!this._active)
            return;

        for (const actor of this._actors.keys()) {
            const effect = actor.get_effect(EFFECT_NAME);
            if (effect)
                this._freeze(actor, effect);
        }

        const monitors = Main.layoutManager.monitors;
        const covered = monitors.length > 0 &&
            monitors.every(m => this._fullscreen(m.index));

        this._player.set_playing(!covered && !Main.sessionMode.isLocked);
    }
}
