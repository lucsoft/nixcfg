import Adw from 'gi://Adw?version=1';
import Gdk from 'gi://Gdk?version=4.0';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import GObject from 'gi://GObject';
import Gtk from 'gi://Gtk?version=4.0';
import Pango from 'gi://Pango';
import Soup from 'gi://Soup?version=3.0';
import Vte from 'gi://Vte?version=3.91';

import { APP_ID, itemDirectories, readProject, steamCmdDirectory } from './workshop.js';

const COMMUNITY = 'https://steamcommunity.com';
const SORTS = ['trend', 'mostrecent', 'toprated'];
const STEAMCMD = GLib.getenv('WPEBG_STEAMCMD');
const app = new Adw.Application({ application_id: 'de.lucsoft.wpebg.Workshop' });

Gio._promisify(Soup.Session.prototype, 'send_and_read_async');

const WorkshopPreview = GObject.registerClass(class WorkshopPreview extends Gtk.Picture {
    vfunc_get_request_mode() {
        return Gtk.SizeRequestMode.HEIGHT_FOR_WIDTH;
    }

    vfunc_measure(orientation, forSize) {
        if (orientation === Gtk.Orientation.HORIZONTAL)
            return [0, 280, -1, -1];
        const ratio = this.paintable?.get_intrinsic_aspect_ratio() || 16 / 9;
        const height = Math.round((forSize >= 0 ? forSize : 280) / ratio);
        return [0, height, -1, -1];
    }
});

function browseUrl(term, sort, page, tags) {
    const required = ['Video', ...tags.include].map(tag =>
        '&requiredtags%5B%5D=' + GLib.Uri.escape_string(tag, null, false)).join('');
    const excluded = tags.exclude.map(tag =>
        '&excludedtags%5B%5D=' + GLib.Uri.escape_string(tag, null, false)).join('');
    return COMMUNITY + '/workshop/browse/?appid=' + APP_ID +
        '&section=readytouseitems&l=english' + required + excluded +
        '&browsesort=' + sort + '&actualsort=' + sort + '&p=' + page +
        '&searchtext=' + GLib.Uri.escape_string(term, null, false);
}

function browseResults(html) {
    // The public browse page embeds its initial results in Steam's SSR data.
    const script = html.match(/<script\b[^>]*\bid="valve-ssr-data"[^>]*>([\s\S]*?)<\/script>/i);
    if (!script)
        throw new Error('Steam Workshop data is missing');

    const data = JSON.parse(script[1]);
    const { queries } = JSON.parse(data.renderContext.queryData);
    const result = queries.find(query => query.queryKey[0] === 'workshop_browse')?.state.data;
    if (result?.eresult !== 1 || !Array.isArray(result.results))
        throw new Error('Steam Workshop results are unavailable');

    const creators = new Map((result.creator_player_link_details ?? [])
        .map(player => [player.public_data?.steamid, player.public_data?.persona_name]));
    return {
        items: result.results.filter(item => String(item.consumer_appid) === APP_ID &&
            typeof item.publishedfileid === 'string' && /^\d+$/.test(item.publishedfileid) &&
            typeof item.title === 'string')
            .map(item => ({ ...item, author: creators.get(item.creator) })),
        more: result.current_page < result.total_pages,
        groups: data.loaderData.map(entry => JSON.parse(entry))
            .find(entry => entry?.declaredTags)?.declaredTags.readytouse_tags ?? [],
    };
}

function previewUrl(url, width = 480) {
    // Use Steam's thumbnail resize option and only fetch from its image CDN.
    const match = typeof url === 'string' &&
        url.match(/^https:\/\/(?:images|steamuserimages)\.steamusercontent\.com\/ugc\/[\w/]+/);
    return match ? (width ? match[0] + `?imw=${width}&ima=fit` : match[0]) : null;
}

class WorkshopWindow {
    constructor(application) {
        this.window = new Adw.ApplicationWindow({
            application,
            title: 'Wallpaper Workshop',
            default_width: 920,
            default_height: 750,
        });
        this.overlay = new Adw.ToastOverlay();
        this.window.set_content(this.overlay);
        const toolbar = new Adw.ToolbarView();
        this.overlay.set_child(toolbar);

        const header = new Adw.HeaderBar({
            title_widget: new Adw.WindowTitle({
                title: 'Wallpaper Workshop',
                subtitle: 'Steam Workshop for Wallpaper Engine',
            }),
        });
        toolbar.add_top_bar(header);
        const refresh = new Gtk.Button({
            icon_name: 'view-refresh-symbolic',
            tooltip_text: 'Refresh downloaded wallpapers',
        });
        refresh.connect('clicked', () => {
            this.refreshInstalled();
            this.overlay.add_toast(new Adw.Toast({ title: 'Checked Steam downloads' }));
        });
        header.pack_end(refresh);

        const filters = new Gtk.Box({
            spacing: 12, margin_top: 12, margin_bottom: 12, margin_start: 16, margin_end: 16,
        });
        this.search = new Gtk.SearchEntry({ placeholder_text: 'Search video wallpapers', hexpand: true });
        this.sort = Gtk.DropDown.new_from_strings(['Trending', 'Most Recent', 'Top Rated']);
        filters.append(this.search);
        filters.append(this.sort);
        this.filterMenu = new Gtk.Button({ label: 'Filters', sensitive: false });
        this.filterMenu.connect('clicked', () => this.filterDialog.present(this.window));
        filters.append(this.filterMenu);
        toolbar.add_top_bar(filters);

        this.status = new Adw.StatusPage();
        this.retry = new Gtk.Button({ label: 'Retry', halign: Gtk.Align.CENTER });
        this.status.set_child(this.retry);
        this.spinner = new Adw.Spinner({ width_request: 32, height_request: 32,
            halign: Gtk.Align.CENTER, valign: Gtk.Align.CENTER });
        this.stack = new Gtk.Stack({ vexpand: true });
        this.stack.add_named(this.status, 'status');
        this.stack.add_named(this.spinner, 'loading');
        toolbar.set_content(this.stack);

        this.mosaic = new Gtk.Box({
            homogeneous: true, spacing: 14, margin_top: 6,
            margin_bottom: 16, margin_start: 16, margin_end: 16,
        });
        this.footer = new Gtk.Button({ halign: Gtk.Align.CENTER, margin_bottom: 16 });
        const results = new Gtk.Box({ orientation: Gtk.Orientation.VERTICAL });
        results.append(this.mosaic);
        results.append(this.footer);
        this.scroller = new Gtk.ScrolledWindow({
            hscrollbar_policy: Gtk.PolicyType.NEVER,
            child: new Gtk.Viewport({ child: results, vscroll_policy: Gtk.ScrollablePolicy.NATURAL }),
        });
        this.stack.add_named(this.scroller, 'results');

        const schemaDir = Gio.File.new_for_uri(import.meta.url).get_parent().get_child('schemas');
        const source = Gio.SettingsSchemaSource.new_from_directory(
            schemaDir.get_path(), Gio.SettingsSchemaSource.get_default(), false);
        this.settings = new Gio.Settings({ settings_schema: source.lookup('de.lucsoft.wpebg', false) });
        const [include, exclude] = this.settings.get_value('workshop-tags').deep_unpack();
        this.setTags(include, exclude);
        this.session = new Soup.Session({ timeout: 15, user_agent: 'wpebg/0.1' });
        this.cards = new Map();
        this.setColumns(3);
        for (const [condition, columns] of [['max-width: 700px', 2], ['max-width: 470px', 1]]) {
            const breakpoint = new Adw.Breakpoint({ condition: Adw.BreakpointCondition.parse(condition) });
            breakpoint.connect('apply', () => this.setColumns(columns));
            breakpoint.connect('unapply', () => this.setColumns(3));
            this.window.add_breakpoint(breakpoint);
        }

        const changed = this.settings.connect('changed::item', () => this.updateCards());
        this.window.connect('notify::is-active', () => {
            if (this.window.is_active)
                this.refreshInstalled();
        });
        this.window.connect('close-request', () => {
            this.request?.cancel();
            this.settings.disconnect(changed);
            return false;
        });
        this.search.connect('search-changed', () => this.load(1));
        this.sort.connect('notify::selected', () => this.load(1));
        this.retry.connect('clicked', () => this.load(1));
        this.footer.connect('clicked', () => this.load(this.page + 1));
        this.scroller.vadjustment.connect('value-changed', () => {
            const scroll = this.scroller.vadjustment;
            if (this.more && !this.loading && !this.pageFailed &&
                scroll.upper - scroll.value - scroll.page_size < 500)
                this.load(this.page + 1);
        });
        this.refreshInstalled();
        this.load(1);
    }

    async get(url, cancellable) {
        const message = Soup.Message.new('GET', url);
        const bytes = await this.session.send_and_read_async(message, GLib.PRIORITY_DEFAULT, cancellable);
        if (message.status_code !== Soup.Status.OK)
            throw new Error(`Steam returned HTTP ${message.status_code}`);
        return bytes;
    }

    async load(page) {
        const first = page === 1;
        if (first) {
            this.request?.cancel();
            this.request = new Gio.Cancellable();
            this.stack.visible_child_name = 'loading';
            this.more = false;
        } else {
            this.footer.label = 'Loading more wallpapers';
            this.footer.sensitive = false;
        }

        const request = this.request;
        this.loading = true;
        this.pageFailed = false;
        const url = browseUrl(this.search.text.trim(), SORTS[this.sort.selected], page, this.tags);
        try {
            const bytes = await this.get(url, request);
            if (request.is_cancelled())
                return;
            const { items, more, groups } = browseResults(new TextDecoder().decode(bytes.get_data()));
            if (!this.filterDialog && groups.length)
                this.buildFilters(groups);
            if (first) {
                for (const { button } of this.cards.values())
                    button.get_parent().remove(button);
                this.cards.clear();
                this.scroller.vadjustment.value = 0;
            }
            this.refreshInstalled();
            for (const item of items) {
                if (!this.cards.has(item.publishedfileid))
                    this.addCard(item, request);
            }
            this.page = page;
            this.more = more;
            this.footer.visible = more;
            this.footer.sensitive = true;
            this.footer.label = 'Load More';
            if (this.cards.size)
                this.stack.visible_child_name = 'results';
            else
                this.showStatus('No Wallpapers Found', 'Try a different search or change the filters.', false);
        } catch (error) {
            if (request.is_cancelled())
                return;
            console.warn(error.message);
            if (first) {
                this.showStatus('Could Not Load the Workshop', 'Check your connection and try again.', true);
            } else {
                this.pageFailed = true;
                this.footer.label = 'Retry Loading More';
                this.footer.sensitive = true;
            }
        } finally {
            if (!request.is_cancelled())
                this.loading = false;
        }
    }

    buildFilters(groups) {
        const available = groups.filter(group => group.name !== 'Type' && group.tags.some(tag => !tag.admin_only));
        if (!available.length)
            return;

        const dialog = new Adw.Dialog({ title: 'Workshop Filters', content_width: 590, content_height: 550 });
        const toolbar = new Adw.ToolbarView();
        toolbar.add_top_bar(new Adw.HeaderBar());
        dialog.set_child(toolbar);

        const categories = Gtk.DropDown.new_from_strings(available.map(group => group.name));
        categories.halign = Gtk.Align.START;
        categories.margin_start = categories.margin_end = 20;
        categories.margin_top = categories.margin_bottom = 10;
        toolbar.add_top_bar(categories);

        const filters = new Gtk.Stack();
        toolbar.set_content(filters);
        const rules = [];
        const options = Gtk.StringList.new(['Any', 'Include', 'Exclude']);
        for (const [index, group] of available.entries()) {
            const section = new Adw.PreferencesGroup({
                margin_start: 20, margin_end: 20, margin_top: 4, margin_bottom: 16,
            });
            filters.add_named(new Gtk.ScrolledWindow({
                hscrollbar_policy: Gtk.PolicyType.NEVER, child: section,
            }), String(index));
            const choices = group.tags.filter(tag => !tag.admin_only).map(tag => {
                const choice = new Adw.ComboRow({ title: tag.display_name, model: options });
                choice.selected = this.tags.include.includes(tag.name) ? 1 :
                    this.tags.exclude.includes(tag.name) ? 2 : 0;
                section.add(choice);
                rules.push({ tag: tag.name, choice });
                return choice;
            });
            // Steam allows one included value in these groups, such as Resolution.
            if (group.htmlelement === 'select') {
                for (const choice of choices) {
                    choice.connect('notify::selected', () => {
                        if (choice.selected !== 1)
                            return;
                        for (const other of choices) {
                            if (other !== choice && other.selected === 1)
                                other.selected = 0;
                        }
                    });
                }
            }
        }
        categories.connect('notify::selected', () => {
            filters.visible_child_name = String(categories.selected);
        });
        const genre = available.findIndex(group => group.name === 'Genre');
        categories.selected = Math.max(0, genre);

        const controls = new Gtk.Box({
            spacing: 8, halign: Gtk.Align.END,
            margin_start: 20, margin_end: 20, margin_top: 10, margin_bottom: 12,
        });
        const reset = new Gtk.Button({ label: 'Reset' });
        const apply = new Gtk.Button({ label: 'Apply Filters' });
        apply.add_css_class('suggested-action');
        controls.append(reset);
        controls.append(apply);
        toolbar.add_bottom_bar(controls);
        this.filterDialog = dialog;
        this.filterMenu.sensitive = true;
        const applyFilters = () => {
            const include = rules.filter(({ choice }) => choice.selected === 1).map(({ tag }) => tag);
            const exclude = rules.filter(({ choice }) => choice.selected === 2).map(({ tag }) => tag);
            this.settings.set_value('workshop-tags', new GLib.Variant('(asas)', [include, exclude]));
            this.setTags(include, exclude);
            dialog.close();
            this.load(1);
        };
        apply.connect('clicked', applyFilters);
        reset.connect('clicked', () => {
            for (const { choice } of rules)
                choice.selected = 0;
            applyFilters();
        });
    }

    setTags(include, exclude) {
        this.tags = { include, exclude };
        const count = include.length + exclude.length;
        this.filterMenu.label = count ? `Filters (${count})` : 'Filters';
    }

    setColumns(count) {
        for (const { button } of this.cards.values())
            button.get_parent().remove(button);
        while (this.mosaic.get_first_child())
            this.mosaic.remove(this.mosaic.get_first_child());
        this.columns = Array.from({ length: count }, () => {
            const column = new Gtk.Box({ orientation: Gtk.Orientation.VERTICAL, spacing: 14 });
            this.mosaic.append(column);
            return column;
        });
        let index = 0;
        for (const { button } of this.cards.values())
            this.columns[index++ % count].append(button);
    }

    showStatus(title, description, retry) {
        this.status.title = title;
        this.status.description = description;
        this.status.icon_name = retry ? 'network-offline-symbolic' : 'system-search-symbolic';
        this.retry.visible = retry;
        this.stack.visible_child_name = 'status';
    }

    addCard(item, request) {
        const index = this.cards.size;
        const picture = new WorkshopPreview({
            content_fit: Gtk.ContentFit.CONTAIN, alternative_text: item.title,
        });
        const previewFrame = new Gtk.Overlay({
            overflow: Gtk.Overflow.HIDDEN, child: picture,
        });
        const placeholder = new Gtk.Image({
            icon_name: 'image-x-generic-symbolic', pixel_size: 28,
            halign: Gtk.Align.CENTER, valign: Gtk.Align.CENTER,
        });
        previewFrame.add_css_class('workshop-cover');
        previewFrame.add_overlay(placeholder);
        picture.connect('notify::paintable', () => {
            placeholder.visible = !picture.paintable;
            picture.queue_resize();
        });
        const button = new Gtk.Button({ child: previewFrame, tooltip_text: item.title });
        button.add_css_class('workshop-card');
        const preview = previewUrl(item.preview_url);
        if (preview)
            this.loadPreview(picture, preview, request);

        const title = new Gtk.Label({
            label: item.title, xalign: 0, ellipsize: Pango.EllipsizeMode.END,
            valign: Gtk.Align.END,
        });
        title.add_css_class('heading');
        title.add_css_class('workshop-caption');
        previewFrame.add_overlay(title);
        const installed = new Gtk.Image({
            icon_name: 'object-select-symbolic', tooltip_text: 'Downloaded',
            halign: Gtk.Align.END, valign: Gtk.Align.START, margin_top: 8, margin_end: 8,
        });
        installed.add_css_class('workshop-installed');
        previewFrame.add_overlay(installed);
        this.cards.set(item.publishedfileid, { button, installed });
        installed.visible = this.installed.has(item.publishedfileid);
        button.connect('clicked', () => this.showDetails(item, picture.paintable));
        this.columns[index % this.columns.length].append(button);
    }

    showDetails(item, paintable) {
        const id = item.publishedfileid;
        const dialog = new Adw.Dialog({ title: 'Wallpaper Details', content_width: 590 });
        const toolbar = new Adw.ToolbarView();
        toolbar.add_top_bar(new Adw.HeaderBar());
        dialog.set_child(toolbar);

        const body = new Gtk.Box({ orientation: Gtk.Orientation.VERTICAL, spacing: 14,
            margin_top: 12, margin_bottom: 20, margin_start: 20, margin_end: 20 });
        toolbar.set_content(new Gtk.ScrolledWindow({
            child: body, hscrollbar_policy: Gtk.PolicyType.NEVER,
            propagate_natural_height: true, max_content_height: 570,
        }));
        const image = new Gtk.Picture({ paintable, content_fit: Gtk.ContentFit.CONTAIN,
            alternative_text: item.title });
        const imageFrame = new Gtk.Overlay({ height_request: 220 });
        imageFrame.add_overlay(image);
        body.append(imageFrame);
        const title = new Gtk.Label({ label: item.title, wrap: true, xalign: 0 });
        title.add_css_class('title-2');
        body.append(title);
        if (item.author)
            body.append(new Gtk.Label({ label: `By ${item.author}`, xalign: 0, ellipsize: Pango.EllipsizeMode.END }));

        const tags = (item.tags ?? []).map(tag => tag.display_name).filter(Boolean);
        if (tags.length) {
            const label = new Gtk.Label({ label: tags.join(', '), wrap: true, xalign: 0 });
            label.add_css_class('dim-label');
            body.append(label);
        }
        if (item.short_description)
            body.append(new Gtk.Label({ label: item.short_description, wrap: true, xalign: 0 }));

        const metadata = new Adw.PreferencesGroup();
        if (Number(item.file_size) > 0) {
            metadata.add(new Adw.ActionRow({
                title: 'Download Size', subtitle: GLib.format_size(Number(item.file_size)),
            }));
        }
        if (Number.isInteger(item.subscriptions)) {
            metadata.add(new Adw.ActionRow({
                title: 'Subscriptions', subtitle: item.subscriptions.toLocaleString(),
            }));
        }
        body.append(metadata);

        const actions = new Gtk.Box({
            spacing: 8, margin_top: 8, margin_bottom: 12, margin_start: 20, margin_end: 20,
        });
        const previewButton = new Gtk.Button({ label: 'Preview' });
        previewButton.connect('clicked', () => this.preview(item, image.paintable));
        actions.append(previewButton);
        const steam = new Gtk.Button({ label: 'Steam Workshop' });
        steam.connect('clicked', () => this.openInSteam(id));
        actions.append(steam);
        const download = new Gtk.Button({ label: 'Download' });
        download.add_css_class('suggested-action');
        download.connect('clicked', () => this.download(item));
        actions.append(download);
        const apply = new Gtk.Button({ label: 'Set as Wallpaper' });
        apply.add_css_class('suggested-action');
        actions.append(apply);
        toolbar.add_bottom_bar(actions);

        const update = () => {
            const project = this.installed.get(id);
            const active = project?.dir === this.settings.get_string('item');
            download.visible = Boolean(STEAMCMD) && !project;
            apply.visible = Boolean(project);
            apply.sensitive = !active;
            apply.label = active ? 'Current Wallpaper' : 'Set as Wallpaper';
        };
        apply.connect('clicked', () => {
            this.refreshInstalled();
            const project = this.installed.get(id);
            if (project?.video && this.settings.set_string('item', project.dir))
                update();
        });
        this.detailUpdate = update;
        dialog.connect('closed', () => { this.detailUpdate = null; });
        update();
        const preview = previewUrl(item.preview_url, 960);
        if (preview)
            this.loadPreview(image, preview, this.request);
        dialog.present(this.window);
    }

    async preview(item, paintable) {
        const dialog = new Adw.Dialog({ title: item.title, content_width: 760, content_height: 510 });
        const toolbar = new Adw.ToolbarView();
        toolbar.add_top_bar(new Adw.HeaderBar());
        dialog.set_child(toolbar);

        const stack = new Gtk.Stack();
        const artwork = new Gtk.Picture({ paintable, content_fit: Gtk.ContentFit.CONTAIN });
        const video = new Gtk.Video({ autoplay: true, loop: true });
        stack.add_named(artwork, 'artwork');
        stack.add_named(video, 'video');
        toolbar.set_content(stack);
        const status = new Gtk.Label({
            wrap: true, margin_start: 12, margin_end: 12, margin_top: 8, margin_bottom: 8,
        });
        status.add_css_class('dim-label');
        toolbar.add_bottom_bar(status);
        const request = new Gio.Cancellable();
        dialog.connect('closed', () => {
            request.cancel();
            video.media_stream?.pause();
            video.media_stream = null;
        });
        dialog.present(this.window);

        const play = file => {
            const stream = Gtk.MediaFile.new_for_file(file);
            stream.muted = true;
            stream.connect('notify::error', () => {
                if (stream.error && !request.is_cancelled()) {
                    stack.visible_child_name = 'artwork';
                    status.label = 'This preview could not be played.';
                    status.visible = true;
                }
            });
            video.media_stream = stream;
            stack.visible_child_name = 'video';
            status.visible = false;
        };

        const project = this.installed.get(item.publishedfileid);
        if (project?.video) {
            play(Gio.File.new_for_path(project.video));
            return;
        }

        const url = previewUrl(item.preview_url, 0);
        status.label = 'Checking the Steam preview';
        if (url) {
            try {
                const message = Soup.Message.new('HEAD', url);
                await this.session.send_and_read_async(message, GLib.PRIORITY_DEFAULT, request);
                if (request.is_cancelled())
                    return;
                const type = message.response_headers.get_content_type()[0];
                if (message.status_code === Soup.Status.OK && (type === 'image/gif' || type?.startsWith('video/'))) {
                    play(Gio.File.new_for_uri(url));
                    return;
                }
            } catch {
                if (request.is_cancelled())
                    return;
            }
        }
        status.label = 'Steam provides a still image. Download the wallpaper to preview the video.';
    }

    download(item) {
        const dialog = new Adw.Dialog({ title: 'Download Wallpaper', content_width: 540 });
        const toolbar = new Adw.ToolbarView();
        toolbar.add_top_bar(new Adw.HeaderBar());
        dialog.set_child(toolbar);

        const form = new Gtk.Box({
            orientation: Gtk.Orientation.VERTICAL, spacing: 12,
            margin_top: 12, margin_bottom: 16, margin_start: 16, margin_end: 16,
        });
        toolbar.set_content(form);
        const account = new Adw.EntryRow({ title: 'Steam account name', text: this.downloadAccount ?? '' });
        const group = new Adw.PreferencesGroup({
            description: 'Use the Steam account that owns Wallpaper Engine. SteamCMD will ask for your password and Steam Guard if needed.',
        });
        group.add(account);
        form.append(group);
        const start = new Gtk.Button({ label: 'Start Download', halign: Gtk.Align.END });
        start.add_css_class('suggested-action');
        form.append(start);
        const validAccount = () => /^[A-Za-z0-9_]{3,64}$/.test(account.text);
        const sync = () => { start.sensitive = validAccount(); };
        account.connect('changed', sync);
        sync();
        start.connect('clicked', () => {
            this.downloadAccount = account.text;
            this.runDownload(item, dialog, toolbar, form);
        });
        dialog.present(this.window);
    }

    runDownload(item, dialog, toolbar, form) {
        const root = steamCmdDirectory;
        const isolatedHome = GLib.build_filenamev([root, 'home']);
        if (GLib.mkdir_with_parents(isolatedHome, 0o700) < 0) {
            this.overlay.add_toast(new Adw.Toast({ title: 'Could not create the download folder' }));
            return;
        }
        const environment = [
            `WPEBG_STEAMCMD_ROOT=${root}`,
            `HOME=${isolatedHome}`,
            `XDG_DATA_HOME=${isolatedHome}/.local/share`,
            `XDG_CONFIG_HOME=${isolatedHome}/.config`,
            `XDG_CACHE_HOME=${isolatedHome}/.cache`,
        ];
        const terminal = new Vte.Terminal({
            vexpand: true, height_request: 250, scrollback_lines: 200, allow_hyperlink: false,
        });
        const status = new Gtk.Label({
            label: 'SteamCMD is downloading this wallpaper. Respond to any sign-in prompts below.',
            wrap: true, xalign: 0, margin_bottom: 8,
        });
        const cancel = new Gtk.Button({ label: 'Cancel Download', halign: Gtk.Align.END, margin_top: 8 });
        const progress = new Gtk.Box({
            orientation: Gtk.Orientation.VERTICAL, spacing: 8,
            margin_top: 12, margin_bottom: 16, margin_start: 16, margin_end: 16,
        });
        progress.append(status);
        progress.append(new Gtk.ScrolledWindow({ child: terminal, hscrollbar_policy: Gtk.PolicyType.NEVER, vexpand: true }));
        progress.append(cancel);
        toolbar.set_content(progress);
        dialog.can_close = false;
        terminal.grab_focus();

        let finished = false;
        let cancelling = false;
        const spawn = new Gio.Cancellable();
        const finish = message => {
            if (finished)
                return;
            finished = true;
            dialog.can_close = true;
            terminal.input_enabled = false;
            this.refreshInstalled();
            if (this.installed.has(item.publishedfileid)) {
                dialog.close();
                this.overlay.add_toast(new Adw.Toast({ title: 'Wallpaper downloaded' }));
                return;
            }
            status.label = cancelling ? 'Download cancelled' : message;
            cancel.label = 'Back';
            cancel.sensitive = true;
        };
        cancel.connect('clicked', () => {
            if (finished) {
                toolbar.set_content(form);
            } else {
                cancelling = true;
                cancel.sensitive = false;
                spawn.cancel();
                terminal.feed_child(Uint8Array.of(3));
            }
        });
        terminal.connect('child-exited', () => finish('SteamCMD did not deliver a playable video. See the output below.'));
        terminal.spawn_async(Vte.PtyFlags.DEFAULT, root,
            [STEAMCMD, '+force_install_dir', root, '+login', this.downloadAccount,
                '+workshop_download_item', APP_ID, item.publishedfileid, '+quit'],
            environment, GLib.SpawnFlags.DEFAULT, null, -1, spawn, (_terminal, _pid, error) => {
                if (error)
                    finish('Could not start SteamCMD');
            });
    }

    async loadPreview(picture, url, request) {
        try {
            const bytes = await this.get(url, request);
            if (!request.is_cancelled())
                picture.paintable = Gdk.Texture.new_from_bytes(bytes);
        } catch {
            // A missing preview should not hide the Workshop item.
        }
    }

    refreshInstalled() {
        this.installed = new Map();
        const chosen = this.settings.get_string('item');
        for (const dir of itemDirectories({ workshopOnly: true })) {
            const project = readProject(dir);
            if (project?.video && (dir === chosen || !this.installed.has(project.id)))
                this.installed.set(project.id, project);
        }
        this.updateCards();
    }

    updateCards() {
        for (const [id, { installed }] of this.cards)
            installed.visible = this.installed.has(id);
        this.detailUpdate?.();
    }

    openInSteam(id) {
        const url = `${COMMUNITY}/sharedfiles/filedetails/?id=${id}`;
        for (const uri of [`steam://openurl/${url}`, url]) {
            try {
                if (Gio.AppInfo.launch_default_for_uri(uri, null))
                    return;
            } catch {
                // A browser can open the same item if the Steam handler is unavailable.
            }
        }
        this.overlay.add_toast(new Adw.Toast({ title: 'Could not open the Workshop item' }));
    }
}

app.connect('startup', () => {
    const css = new Gtk.CssProvider();
    css.load_from_string(`
        button.workshop-card {
            padding: 0;
            background: var(--card-bg-color);
            box-shadow: 0 2px 6px alpha(black, .18);
            border-radius: 12px;
            transition: box-shadow 160ms ease, background 160ms ease;
        }
        button.workshop-card:hover {
            background: color-mix(in srgb, var(--card-bg-color), var(--accent-bg-color) 12%);
            box-shadow: 0 3px 12px alpha(black, .28), 0 0 0 1px var(--accent-bg-color);
        }
        button.workshop-card:active {
            background: color-mix(in srgb, var(--card-bg-color), var(--accent-bg-color) 24%);
        }
        .workshop-cover { border-radius: 12px 12px 0 0; }
        .workshop-caption {
            padding: 12px 12px 8px;
            color: white;
            background: linear-gradient(transparent, alpha(black, .84));
            opacity: 0;
            transition: opacity 160ms ease;
        }
        button.workshop-card:hover .workshop-caption,
        button.workshop-card:focus-visible .workshop-caption {
            opacity: 1;
        }
        .workshop-installed {
            padding: 5px;
            border-radius: 999px;
            color: white;
            background: alpha(black, .72);
        }
    `);
    Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
});

app.connect('activate', () => {
    const window = app.active_window ?? new WorkshopWindow(app).window;
    window.present();
});

app.run(ARGV);
