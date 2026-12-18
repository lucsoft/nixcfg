import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Meta from 'gi://Meta';

// The player, the scene stream and the effect, in C. home.nix puts the
// typelib on GI_TYPELIB_PATH, which the Shell only reads at login.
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
        this._source = null;
        this._desktop = null;
        this._preview = null;
        this._previewTimeout = 0;
        this._previewWatch = 0;

        const context = global.stage.context.get_backend().get_cogl_context();
        this._player = WpeBg.Player.new(context);
        this._stream = WpeBg.Stream.new(context);
        this._errorIds = [this._player, this._stream].map(source =>
            source.connect('error', (_s, message) => {
                console.error(`wpebg: ${this._project?.title ?? '?'} — ${message}`);
                if (this._clearPreview())
                    this._load();
                else if (source === this._stream)
                    this._detachAll();
            }));
        this._monitorsId = Main.layoutManager.connect('monitors-changed', () => {
            if (this._source === this._stream)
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

        Main.layoutManager.disconnect(this._monitorsId);
        this._detachAll();

        // Stopping is what lets go of the decoder, the renderer and the
        // file; dropping the last reference does the rest.
        this._player.set_uri(null);
        this._stream.stop();
        this._player.disconnect(this._errorIds[0]);
        this._stream.disconnect(this._errorIds[1]);
        this._player = this._stream = null;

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
        this._detachAll();
        this._project = isPlayable(project) ? project : null;
        this._source = null;

        const video = this._project?.video;
        this._player.set_uri(video ? Gio.File.new_for_path(video).get_uri() : null);
        if (video)
            this._source = this._player;

        this._stream.stop();
        if (this._project?.scene && this._startScene(this._project))
            this._source = this._stream;

        if (this._project?.page)
            this._startDesktop(this._project);

        this._forEachBackground(a => this._attach(a));
        this._updatePaused();
    }

    // ---- scene wallpapers ----------------------------------------------------

    // skwd-paper renders the scene with Vulkan and hands over GPU frames,
    // which WpeBg.Stream draws like the video's. One stream at the largest
    // monitor's size serves every monitor, cropped to each like a video.
    _startScene(project) {
        const assets = wallpaperEngineAssets();
        if (!assets) {
            console.error(`wpebg: ${project.title} needs the assets of Wallpaper Engine, ` +
                'which Wallpaper Workshop downloads with the first scene wallpaper');
            return false;
        }
        const largest = Main.layoutManager.monitors.reduce((a, b) =>
            b.width * b.height * b.geometry_scale ** 2 > a.width * a.height * a.geometry_scale ** 2 ? b : a);
        const physical = `${Math.round(largest.width * largest.geometry_scale)}x` +
            `${Math.round(largest.height * largest.geometry_scale)}`;
        const assignment = JSON.stringify({
            outputs: ['wpebg'],
            source: { kind: 'we', path: project.dir },
            mute: true,
        });
        try {
            return this._stream.start([this._bin('wpebg-scene'), 'present-plasma',
                '--assignment', assignment, '--stream-size', physical, '--stream-fps', '30',
                '--stream-fd', '3', '--stream-logical', `${largest.width}x${largest.height}`,
                '--stream-output', 'wpebg'], [`SKWD_WE_ASSETS=${assets}`]);
        } catch (error) {
            console.error(`wpebg: ${project.title} — ${error.message}`);
            return false;
        }
    }

    _bin(name) {
        return GLib.canonicalize_filename(`../../../../bin/${name}`, this.path);
    }

    // ---- web wallpapers -------------------------------------------------------

    _startDesktop(project) {
        const argv = ({ width, height }) =>
            [this._bin('wpebg-web'), project.dir, `${width}`, `${height}`];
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
        if (!this._source || this._actors.has(actor))
            return;

        const effect = WpeBg.Effect.new(this._source);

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

    // One video or scene for every monitor, so a game on one screen freezes
    // only that screen's copy; the decoder or renderer stops once no screen
    // is left to show it on, or the session is locked.
    _updatePaused() {
        if (this._desktop) {
            for (const monitor of Main.layoutManager.monitors)
                this._desktop.setPaused(monitor.index, this._fullscreen(monitor.index) || Main.sessionMode.isLocked);
        }
        if (!this._source)
            return;

        for (const actor of this._actors.keys()) {
            const effect = actor.get_effect(EFFECT_NAME);
            if (effect)
                this._freeze(actor, effect);
        }

        const monitors = Main.layoutManager.monitors;
        const covered = monitors.length > 0 &&
            monitors.every(m => this._fullscreen(m.index));

        this._source.set_playing(!covered && !Main.sessionMode.isLocked);
    }
}
