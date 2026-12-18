import Adw from 'gi://Adw';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Gtk from 'gi://Gtk';

import { ExtensionPreferences } from 'resource:///org/gnome/Shell/Extensions/js/extensions/prefs.js';

import { isPlayable, itemDirectories, readProject, wallpaperEngineAssets } from './workshop.js';

export default class WpeBgPreferences extends ExtensionPreferences {
    fillPreferencesWindow(window) {
        const settings = this.getSettings();

        const page = new Adw.PreferencesPage();
        window.add(page);

        const playback = new Adw.PreferencesGroup({ title: 'Playback' });
        const pause = new Adw.SwitchRow({
            title: 'Pause while a window is fullscreen',
            subtitle: 'Per screen; the wallpaper stops drawing once every screen is covered',
        });
        settings.bind('pause-fullscreen', pause, 'active', Gio.SettingsBindFlags.DEFAULT);
        playback.add(pause);
        page.add(playback);

        const workshop = new Adw.PreferencesGroup({ title: 'Steam Workshop' });
        const browse = new Adw.ActionRow({
            title: 'Browse Wallpaper Workshop',
            subtitle: 'Find, download and manage wallpapers',
            activatable: true,
        });
        browse.add_suffix(new Gtk.Image({ icon_name: 'go-next-symbolic' }));
        browse.connect('activated', () => {
            const extensionDir = Gio.File.new_for_uri(import.meta.url).get_parent().get_path();
            const launcher = GLib.canonicalize_filename('../../../../bin/wpebg-workshop', extensionDir);
            try {
                Gio.Subprocess.new([launcher], Gio.SubprocessFlags.NONE);
            } catch (error) {
                console.warn(error.message);
                window.add_toast(new Adw.Toast({ title: 'Could not open Wallpaper Workshop' }));
            }
        });
        workshop.add(browse);
        page.add(workshop);

        let items = this._itemsGroup(settings);
        page.add(items);
        const refresh = () => {
            page.remove(items);
            items = this._itemsGroup(settings);
            page.add(items);
        };
        window.connect('notify::is-active', () => {
            if (window.is_active)
                refresh();
        });
    }

    _itemsGroup(settings) {
        const assets = wallpaperEngineAssets() !== null;
        const available = p => isPlayable(p) && (!p.scene || assets);
        const projects = itemDirectories()
            .map(readProject)
            .filter(p => p !== null)
            .sort((a, b) => Number(available(b)) - Number(available(a)) ||
                a.title.localeCompare(b.title));

        const group = new Adw.PreferencesGroup({
            title: 'Wallpaper',
            description: projects.length === 0
                ? 'No Wallpaper Engine items found. Browse the Workshop and let Steam download your subscriptions.'
                : 'Downloaded Wallpaper Engine items. Video, scene and web wallpapers can be shown; ' +
                  'applications are listed but greyed out.',
        });

        const chosen = settings.get_string('item');

        const off = new Adw.ActionRow({
            title: 'None',
            subtitle: 'The ordinary background',
        });
        const offCheck = new Gtk.CheckButton({ active: chosen === '', valign: Gtk.Align.CENTER });
        off.add_prefix(offCheck);
        off.activatable_widget = offCheck;
        offCheck.connect('toggled', () => {
            if (offCheck.active)
                settings.set_string('item', '');
        });
        group.add(off);

        for (const project of projects) {
            const kind = project.type.replace(/^\w/, c => c.toUpperCase());
            const row = new Adw.ActionRow({
                title: GLib.markup_escape_text(project.title, -1),
                subtitle: GLib.markup_escape_text(!isPlayable(project) ? `${kind} (unsupported)`
                    : available(project) ? `${kind} (${project.id})` : `${kind} (needs Wallpaper Engine assets)`, -1),
                sensitive: available(project),
            });

            const check = new Gtk.CheckButton({
                group: offCheck,
                active: chosen === project.dir,
                valign: Gtk.Align.CENTER,
            });
            row.add_prefix(check);
            row.activatable_widget = check;
            check.connect('toggled', () => {
                if (check.active)
                    settings.set_string('item', project.dir);
            });

            // A GIF preview shows its first frame, which is all a list needs.
            if (project.preview) {
                const picture = Gtk.Picture.new_for_filename(project.preview);
                picture.set_content_fit(Gtk.ContentFit.COVER);
                picture.set_size_request(96, 54);
                picture.set_valign(Gtk.Align.CENTER);
                picture.add_css_class('card');
                row.add_suffix(picture);
            }

            group.add(row);
        }

        return group;
    }
}
