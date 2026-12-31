import Adw from 'gi://Adw?version=1';
import Gdk from 'gi://Gdk?version=4.0';
import GdkPixbuf from 'gi://GdkPixbuf';
import Gio from 'gi://Gio';
import GioUnix from 'gi://GioUnix';
import GLib from 'gi://GLib';
import GObject from 'gi://GObject';
import Gtk from 'gi://Gtk?version=4.0';
import Pango from 'gi://Pango';
import Soup from 'gi://Soup?version=3.0';
import Vte from 'gi://Vte?version=3.91';

import { SteamDownloadProgress } from './steam-progress.js';
import {
    APP_ID, isPlayable, itemDirectories, readProject, steamCmdDirectory,
    wallpaperEngineAssets, wallpaperEngineDirectory,
} from './workshop.js';

const COMMUNITY = 'https://steamcommunity.com';
const SORTS = [
    { id: 'trend-30', sort: 'trend', days: 30, label: 'Trending (30 days)' },
    { id: 'trend-7', sort: 'trend', days: 7, label: 'Trending (7 days)' },
    { id: 'trend-365', sort: 'trend', days: 365, label: 'Trending (1 year)' },
    { id: 'mostrecent', sort: 'mostrecent', label: 'Most Recent' },
    { id: 'toprated', sort: 'toprated', label: 'Top Rated' },
];
const STEAMCMD = GLib.getenv('WPEBG_STEAMCMD');
const STEAM_ACCOUNT = /^[A-Za-z0-9_]{3,64}$/;
const APPROVED_TAG = 'Approved';
const RESOLUTION_MINIMUMS = [0, 720, 768, 1080, 1440, 2160];
const TYPES = ['', 'Video', 'Scene', 'Web'];
// Tag groups for Workshop assets and scripts, not for wallpapers.
const HIDDEN_GROUPS = ['Type', 'Resolution', 'Asset Type', 'Asset Genre', 'Script Type'];
const RESULTS_PER_BATCH = 12;
const PAGES_PER_BATCH = 8;
const app = new Adw.Application({ application_id: 'de.lucsoft.wpebg.Workshop' });

Gio._promisify(Soup.Session.prototype, 'send_and_read_async');
Gio._promisify(Gio.OutputStream.prototype, 'write_all_async');
Gio._promisify(Gio.DBusConnection.prototype, 'call');
Gio._promisify(GdkPixbuf.PixbufAnimation, 'new_from_stream_async', 'new_from_stream_finish');
Gio._promisify(GdkPixbuf.Pixbuf, 'new_from_stream_at_scale_async', 'new_from_stream_finish');
Gio._promisify(Gio.File.prototype, 'read_async');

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

// A 16:9 tile that takes the width its grid column gives it.
const LibraryCover = GObject.registerClass(class LibraryCover extends Gtk.Picture {
    vfunc_get_request_mode() {
        return Gtk.SizeRequestMode.HEIGHT_FOR_WIDTH;
    }

    vfunc_measure(orientation, forSize) {
        if (orientation === Gtk.Orientation.HORIZONTAL)
            return [160, 240, -1, -1];
        return [0, Math.round((forSize >= 0 ? forSize : 240) * 9 / 16), -1, -1];
    }
});

function browseUrl(term, { sort, days }, page, tags, type) {
    // Without a type, everything wpebg can show: Applications are Windows programs.
    const required = [...(type ? [type] : []), ...tags.include].map(tag =>
        '&requiredtags%5B%5D=' + GLib.Uri.escape_string(tag, null, false)).join('');
    const excluded = [...tags.exclude, ...(type ? [] : ['Application'])].map(tag =>
        '&excludedtags%5B%5D=' + GLib.Uri.escape_string(tag, null, false)).join('');
    return COMMUNITY + '/workshop/browse/?appid=' + APP_ID +
        '&section=readytouseitems&l=english' + required + excluded +
        '&browsesort=' + sort + '&actualsort=' + sort + '&p=' + page + (days ? '&days=' + days : '') +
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

// The picture GNOME shows when no wallpaper is chosen; slideshows have none.
function gnomeBackground() {
    const settings = new Gio.Settings({ schema_id: 'org.gnome.desktop.background' });
    const dark = Adw.StyleManager.get_default().dark;
    const uri = settings.get_string(dark ? 'picture-uri-dark' : 'picture-uri') || settings.get_string('picture-uri');
    const path = uri ? Gio.File.new_for_uri(uri).get_path() : null;
    return path && !path.endsWith('.xml') && GLib.file_test(path, GLib.FileTest.IS_REGULAR) ? path : null;
}

function deleteTree(file) {
    const info = file.query_info('standard::type', Gio.FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
    if (info.get_file_type() === Gio.FileType.DIRECTORY) {
        for (const child of file.enumerate_children('standard::name', Gio.FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null))
            deleteTree(file.get_child(child.get_name()));
    }
    file.delete(null);
}

// The item ID in a Workshop link, a steam://url/CommunityFilePage/ link, or bare.
function itemIdFromLink(text) {
    const link = text.trim();
    const match = link.match(/^(\d+)$/) ?? link.match(/CommunityFilePage\/(\d+)/i) ??
        link.match(/filedetails\/?\?(?:[^#]*&)?id=(\d+)/i);
    return match?.[1] ?? null;
}

function isScene(item) {
    return item.tags?.some(tag => tag.tag === 'Scene') ?? false;
}

function isApproved(item) {
    return item.tags?.some(tag => tag.tag === APPROVED_TAG) ?? false;
}

function resolutionShortEdge(tag) {
    const dimensions = tag?.match(/(\d{3,5})\s*[x×]\s*(\d{3,5})$/i);
    return dimensions ? Math.min(Number(dimensions[1]), Number(dimensions[2])) : 0;
}

function isResolutionTag(tag) {
    return resolutionShortEdge(tag) > 0 || /(?:Standard Definition|^(?:Other|Dynamic) resolution)$/i.test(tag);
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

        this.pages = new Adw.ViewStack({ vexpand: true });
        const switcher = new Adw.ViewSwitcher({ stack: this.pages, policy: Adw.ViewSwitcherPolicy.WIDE });
        const header = new Adw.HeaderBar({ title_widget: switcher });
        const addLink = new Gtk.Button({ icon_name: 'list-add-symbolic', tooltip_text: 'Add from Link' });
        addLink.connect('clicked', () => this.requestLink());
        header.pack_start(addLink);
        toolbar.add_top_bar(header);
        const switcherBar = new Adw.ViewSwitcherBar({ stack: this.pages });
        toolbar.add_bottom_bar(switcherBar);
        toolbar.set_content(this.pages);

        const filters = new Gtk.Box({
            spacing: 12, margin_top: 12, margin_bottom: 12, margin_start: 16, margin_end: 16,
        });
        this.search = new Gtk.SearchEntry({ placeholder_text: 'Search wallpapers', hexpand: true });
        this.sort = Gtk.DropDown.new_from_strings(SORTS.map(({ label }) => label));
        filters.append(this.search);
        filters.append(this.sort);
        this.filterMenu = new Gtk.ToggleButton({ label: 'Filters', sensitive: false });
        filters.append(this.filterMenu);
        const discover = new Adw.ToolbarView();
        discover.add_top_bar(filters);

        this.status = new Adw.StatusPage();
        this.retry = new Gtk.Button({ label: 'Retry', halign: Gtk.Align.CENTER });
        this.status.set_child(this.retry);
        this.spinner = new Adw.Spinner({ width_request: 32, height_request: 32,
            halign: Gtk.Align.CENTER, valign: Gtk.Align.CENTER });
        this.stack = new Gtk.Stack({ vexpand: true });
        this.stack.add_named(this.status, 'status');
        this.stack.add_named(this.spinner, 'loading');
        this.filterSplit = new Adw.OverlaySplitView({
            content: this.stack, min_sidebar_width: 270, max_sidebar_width: 330,
            sidebar_width_fraction: 0.33, sidebar_position: Gtk.PackType.END, show_sidebar: false,
        });
        this.filterSplit.add_css_class('workshop-split');
        this.filterSplit.bind_property('show-sidebar', this.filterMenu, 'active',
            GObject.BindingFlags.BIDIRECTIONAL | GObject.BindingFlags.SYNC_CREATE);
        discover.set_content(this.filterSplit);
        this.pages.add_titled_with_icon(discover, 'discover', 'Discover', 'system-search-symbolic');
        this.pages.add_titled_with_icon(this.buildLibrary(), 'installed', 'Installed', 'folder-download-symbolic');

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
        const catalog = new Adw.BreakpointBin({
            child: this.scroller, width_request: 180, height_request: 180,
        });
        this.stack.add_named(catalog, 'results');

        const schemaDir = Gio.File.new_for_uri(import.meta.url).get_parent().get_child('schemas');
        const source = Gio.SettingsSchemaSource.new_from_directory(
            schemaDir.get_path(), Gio.SettingsSchemaSource.get_default(), false);
        this.settings = new Gio.Settings({ settings_schema: source.lookup('de.lucsoft.wpebg', false) });
        this.minRating = this.settings.get_uint('workshop-min-rating');
        this.wallpaperType = TYPES.includes(this.settings.get_string('workshop-type'))
            ? this.settings.get_string('workshop-type') : '';
        const [include, exclude] = this.settings.get_value('workshop-tags').deep_unpack();
        const minResolution = this.settings.get_uint('workshop-min-resolution') ||
            Math.max(0, ...include.map(resolutionShortEdge));
        this.minResolution = RESOLUTION_MINIMUMS.findLast(value => value <= minResolution);
        const includedTags = include.filter(tag => !isResolutionTag(tag));
        const excludedTags = exclude.filter(tag => !isResolutionTag(tag));
        if (includedTags.length !== include.length || excludedTags.length !== exclude.length) {
            this.settings.set_uint('workshop-min-resolution', this.minResolution);
            this.settings.set_value('workshop-tags', new GLib.Variant('(asas)', [includedTags, excludedTags]));
        }
        this.setTags(includedTags, excludedTags);
        const sortId = this.settings.get_string('workshop-sort');
        this.sort.selected = Math.max(0, SORTS.findIndex(({ id }) => id === sortId));
        this.session = new Soup.Session({ timeout: 15, user_agent: 'wpebg/0.1' });
        this.cards = new Map();
        this.downloads = new Map();
        this.downloadQueue = [];
        this.setColumns(5);
        for (const [width, columns] of [[1000, 4], [790, 3], [585, 2], [380, 1]]) {
            const breakpoint = new Adw.Breakpoint({
                condition: Adw.BreakpointCondition.parse(`max-width: ${width}px`),
            });
            breakpoint.connect('apply', () => this.setColumns(columns));
            breakpoint.connect('unapply', () => this.setColumns(5));
            catalog.add_breakpoint(breakpoint);
        }
        const compact = new Adw.Breakpoint({ condition: Adw.BreakpointCondition.parse('max-width: 760px') });
        compact.add_setter(this.filterSplit, 'collapsed', true);
        compact.connect('apply', () => { this.filterSplit.show_sidebar = false; });
        this.window.add_breakpoint(compact);
        // Only one breakpoint applies at a time, so this one repeats compact's.
        const narrow = new Adw.Breakpoint({ condition: Adw.BreakpointCondition.parse('max-width: 550px') });
        narrow.add_setter(this.filterSplit, 'collapsed', true);
        narrow.add_setter(header, 'title-widget', new Adw.WindowTitle({ title: 'Wallpaper Workshop' }));
        narrow.add_setter(switcherBar, 'reveal', true);
        narrow.connect('apply', () => { this.filterSplit.show_sidebar = false; });
        this.window.add_breakpoint(narrow);

        const changed = this.settings.connect('changed::item', () => this.updateCards());
        this.pages.visible_child_name = this.settings.get_string('workshop-page') === 'installed' ? 'installed' : 'discover';
        this.pages.connect('notify::visible-child-name', () => {
            this.settings.set_string('workshop-page', this.pages.visible_child_name);
            this.refreshLibrary();
        });
        this.window.connect('notify::is-active', () => {
            if (this.window.is_active)
                this.refreshInstalled();
        });
        this.window.connect('close-request', () => {
            if (this.downloads.size && !this.closeConfirmed) {
                this.confirmClose();
                return true;
            }
            for (const job of this.downloads.values())
                this.cancelDownload(job);
            this.request?.cancel();
            this.clearFilterReload();
            this.settings.disconnect(changed);
            return false;
        });
        this.search.connect('search-changed', () => this.load(1));
        this.sort.connect('notify::selected', () => {
            this.settings.set_string('workshop-sort', SORTS[this.sort.selected].id);
            this.load(1);
        });
        this.retry.connect('clicked', () => this.load(1));
        this.footer.connect('clicked', () => this.load(this.page + 1));
        this.scroller.vadjustment.connect('value-changed', () => {
            const scroll = this.scroller.vadjustment;
            if (this.more && !this.loading && !this.pageFailed && !this.filterReload &&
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
        if (!first && (this.loading || this.filterReload || !this.more))
            return;

        if (first) {
            this.clearFilterReload();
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
        const term = this.search.text.trim();
        const sort = SORTS[this.sort.selected];
        const tags = this.tags;
        const type = this.wallpaperType;
        const minRating = this.minRating;
        const minResolution = this.minResolution;
        try {
            const items = new Map();
            let lastPage = page - 1;
            let more = this.more;
            // Steam paginates before wpebg applies the local filters.
            for (let attempt = 0; attempt < PAGES_PER_BATCH; attempt++, page++) {
                let result;
                try {
                    const bytes = await this.get(browseUrl(term, sort, page, tags, type), request);
                    result = browseResults(new TextDecoder().decode(bytes.get_data()));
                } catch (error) {
                    if (request.is_cancelled())
                        return;
                    console.warn(error.message);
                    this.pageFailed = true;
                    break;
                }
                if (request.is_cancelled())
                    return;
                if (!this.filterSplit.sidebar && result.groups.length)
                    this.buildFilters(result.groups);
                for (const item of result.items) {
                    if ((!minRating || item.star_rating >= minRating) &&
                        (!minResolution || item.tags?.some(tag => resolutionShortEdge(tag.tag) >= minResolution)) &&
                        (first || !this.cards.has(item.publishedfileid)))
                        items.set(item.publishedfileid, item);
                }
                lastPage = page;
                more = result.more;
                if (items.size >= RESULTS_PER_BATCH || !more)
                    break;
            }
            if (first && this.pageFailed && lastPage === 0) {
                this.showStatus('Could Not Load the Workshop', 'Check your connection and try again.', true);
                return;
            }
            if (first) {
                for (const { button } of this.cards.values())
                    button.get_parent().remove(button);
                this.cards.clear();
                this.scroller.vadjustment.value = 0;
            }
            this.refreshInstalled();
            for (const item of items.values())
                this.addCard(item, request);
            this.page = lastPage;
            this.more = more;
            this.footer.visible = more;
            this.footer.sensitive = true;
            this.footer.label = this.pageFailed ? 'Retry Loading More' :
                this.cards.size ? 'Load More' : 'Search More Results';
            if (this.cards.size || more)
                this.stack.visible_child_name = 'results';
            else
                this.showStatus('No Wallpapers Found', 'Try a different search or change the filters.', false);
        } finally {
            if (!request.is_cancelled())
                this.loading = false;
        }
    }

    buildFilters(groups) {
        const available = groups.filter(group => !HIDDEN_GROUPS.includes(group.name) &&
            group.tags.some(tag => !tag.admin_only))
            .sort((a, b) => Number(b.name === 'Genre') - Number(a.name === 'Genre'));
        if (!available.length)
            return;

        const sidebar = new Adw.ToolbarView();
        sidebar.add_css_class('workshop-filters');
        this.filterSplit.sidebar = sidebar;

        const reset = new Gtk.Button({ label: 'Reset' });
        reset.add_css_class('flat');
        const header = new Adw.HeaderBar({
            show_start_title_buttons: false, show_end_title_buttons: false,
            title_widget: new Adw.WindowTitle({ title: 'Filters' }),
        });
        header.pack_end(reset);
        sidebar.add_top_bar(header);

        const sections = new Gtk.Box({
            orientation: Gtk.Orientation.VERTICAL, spacing: 18,
            margin_start: 12, margin_end: 12, margin_top: 12, margin_bottom: 16,
        });
        sidebar.set_content(new Gtk.ScrolledWindow({
            hscrollbar_policy: Gtk.PolicyType.NEVER, child: sections,
        }));
        const types = new Adw.PreferencesGroup({ title: 'Type' });
        const typeRow = new Adw.ComboRow({
            title: 'Wallpaper type', selected: TYPES.indexOf(this.wallpaperType),
            model: Gtk.StringList.new(['Any', 'Video', 'Scene', 'Web']),
        });
        types.add(typeRow);
        sections.append(types);
        const curation = new Adw.PreferencesGroup({ title: 'Curation' });
        const approval = new Adw.ComboRow({
            title: 'Team approval',
            selected: this.tags.include.includes(APPROVED_TAG) ? 1 :
                this.tags.exclude.includes(APPROVED_TAG) ? 2 : 0,
            model: Gtk.StringList.new(['Any', 'Approved only', 'Exclude approved']),
        });
        curation.add(approval);
        sections.append(curation);
        const ratings = new Adw.PreferencesGroup({ title: 'Rating' });
        const rating = new Adw.ComboRow({
            title: 'Minimum stars', selected: this.minRating,
            model: Gtk.StringList.new(['Any', '1 star', '2 stars', '3 stars', '4 stars', '5 stars']),
        });
        ratings.add(rating);
        sections.append(ratings);
        const resolutions = new Adw.PreferencesGroup({ title: 'Resolution' });
        const resolution = new Adw.ComboRow({
            title: 'Minimum resolution',
            subtitle: 'Short edge in pixels',
            selected: RESOLUTION_MINIMUMS.indexOf(this.minResolution),
            model: Gtk.StringList.new(RESOLUTION_MINIMUMS.map(value => value ? String(value) + 'p' : 'Any')),
        });
        resolutions.add(resolution);
        sections.append(resolutions);
        const rules = [];
        const actions = new Gio.SimpleActionGroup();
        const choose = new Gio.SimpleAction({ name: 'choose', parameter_type: new GLib.VariantType('(is)') });
        actions.add_action(choose);
        sidebar.insert_action_group('tags', actions);

        const createChips = () => new Adw.WrapBox({ child_spacing: 6, line_spacing: 6 });
        const createChip = rule => {
            const chip = new Gtk.MenuButton({
                child: new Gtk.Label({ label: rule.label, ellipsize: Pango.EllipsizeMode.END }),
                menu_model: rule.menu,
            });
            chip.add_css_class('workshop-tag');
            return chip;
        };
        const menuItem = (label, state, index) => {
            const item = Gio.MenuItem.new(label, null);
            item.set_action_and_target_value('tags.choose', new GLib.Variant('(is)', [index, state]));
            return item;
        };
        const setState = (rule, state) => {
            rule.state = state;
            rule.button.remove_css_class('workshop-included');
            rule.button.remove_css_class('workshop-excluded');
            if (state)
                rule.button.add_css_class(state === 'include' ? 'workshop-included' : 'workshop-excluded');
            rule.button.tooltip_text = state === 'include'
                ? `Included: ${rule.label}`
                : state === 'exclude' ? `Excluded: ${rule.label}` : rule.label;
            if (rule.searchable)
                rule.button.visible = state !== null;
            if (rule.menu.get_n_items() === 3 && !state)
                rule.menu.remove(2);
            if (rule.menu.get_n_items() === 2 && state)
                rule.menu.append_item(menuItem('Remove Filter', 'any', rule.index));
        };

        const refreshSuggestions = [];
        for (const group of available) {
            const groupRules = [];
            const tags = group.tags.filter(tag => !tag.admin_only && tag.name !== APPROVED_TAG);
            if (!tags.length)
                continue;
            const searchable = group.name === 'Genre' || tags.length > 10;
            const section = new Adw.PreferencesGroup({ title: group.name });
            sections.append(section);
            const chips = createChips();
            const panel = new Gtk.Box({ orientation: Gtk.Orientation.VERTICAL, spacing: 8 });
            section.add(panel);
            panel.append(chips);
            for (const tag of tags) {
                const index = rules.length;
                const menu = new Gio.Menu();
                menu.append_item(menuItem('Include', 'include', index));
                menu.append_item(menuItem('Exclude', 'exclude', index));
                const rule = { index, tag: tag.name, label: tag.display_name, menu, searchable, groupRules,
                    exclusive: group.htmlelement === 'select' };
                rule.button = createChip(rule);
                groupRules.push(rule);
                rules.push(rule);
                chips.append(rule.button);
            }

            if (searchable) {
                const search = new Gtk.SearchEntry({
                    placeholder_text: group.name === 'Genre' ? 'Add a genre' : `Search ${group.name.toLocaleLowerCase()}`,
                });
                panel.prepend(search);
                const suggestions = createChips();
                panel.append(suggestions);
                const choices = groupRules.map(rule => {
                    const button = createChip(rule);
                    suggestions.append(button);
                    return { rule, button };
                });
                const refresh = () => {
                    const query = search.text.trim().toLocaleLowerCase();
                    let shown = 0;
                    for (const { rule, button } of choices) {
                        const matches = !rule.state && rule.label.toLocaleLowerCase().includes(query);
                        button.visible = matches && shown++ < 8;
                    }
                    chips.visible = groupRules.some(rule => rule.state !== null);
                };
                refreshSuggestions.push(refresh);
                search.connect('search-changed', refresh);
                search.connect('activate', () => {
                    refresh();
                    choices.find(({ button }) => button.visible)?.button.popup();
                });
            }
        }
        const updateSuggestions = () => {
            for (const refresh of refreshSuggestions)
                refresh();
        };
        for (const rule of rules) {
            const state = this.tags.include.includes(rule.tag) ? 'include' :
                this.tags.exclude.includes(rule.tag) ? 'exclude' : null;
            setState(rule, state);
        }
        updateSuggestions();
        this.filterMenu.sensitive = true;
        const filtered = () => Boolean(this.tags.include.length || this.tags.exclude.length ||
            this.minRating || this.minResolution || this.wallpaperType);
        reset.sensitive = filtered();

        const saveFilters = () => {
            const include = rules.filter(({ state }) => state === 'include').map(({ tag }) => tag);
            const exclude = rules.filter(({ state }) => state === 'exclude').map(({ tag }) => tag);
            if (approval.selected === 1)
                include.push(APPROVED_TAG);
            else if (approval.selected === 2)
                exclude.push(APPROVED_TAG);
            this.settings.set_value('workshop-tags', new GLib.Variant('(asas)', [include, exclude]));
            this.setTags(include, exclude);
            reset.sensitive = filtered();
            this.clearFilterReload();
            this.filterReload = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 220, () => {
                this.filterReload = 0;
                this.load(1);
                return GLib.SOURCE_REMOVE;
            });
        };
        choose.connect('activate', (_action, parameter) => {
            const [index, value] = parameter.deep_unpack();
            const rule = rules[index];
            if (value === 'include' && rule.exclusive) {
                for (const other of rule.groupRules) {
                    if (other !== rule && other.state === 'include')
                        setState(other, null);
                }
            }
            setState(rule, value === 'any' ? null : value);
            updateSuggestions();
            saveFilters();
        });
        approval.connect('notify::selected', saveFilters);
        typeRow.connect('notify::selected', () => {
            this.wallpaperType = TYPES[typeRow.selected];
            this.settings.set_string('workshop-type', this.wallpaperType);
            saveFilters();
        });
        rating.connect('notify::selected', () => {
            this.minRating = rating.selected;
            this.settings.set_uint('workshop-min-rating', this.minRating);
            saveFilters();
        });
        resolution.connect('notify::selected', () => {
            this.minResolution = RESOLUTION_MINIMUMS[resolution.selected];
            this.settings.set_uint('workshop-min-resolution', this.minResolution);
            saveFilters();
        });
        reset.connect('clicked', () => {
            for (const rule of rules)
                setState(rule, null);
            updateSuggestions();
            approval.selected = 0;
            typeRow.selected = 0;
            rating.selected = 0;
            resolution.selected = 0;
            saveFilters();
        });
    }

    clearFilterReload() {
        if (this.filterReload) {
            GLib.Source.remove(this.filterReload);
            this.filterReload = 0;
        }
    }

    setTags(include, exclude) {
        this.tags = { include, exclude };
        const count = include.length + exclude.length + Number(this.minRating > 0) + Number(this.minResolution > 0);
        this.filterMenu.label = count ? `Filters (${count})` : 'Filters';
    }

    setColumns(count) {
        if (this.columns?.length === count)
            return;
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

    confirmClose() {
        const count = this.downloads.size;
        const dialog = new Adw.AlertDialog({
            heading: 'Cancel Downloads?',
            body: count === 1 ? 'Closing the window cancels the running download.'
                : `Closing the window cancels ${count} downloads.`,
            default_response: 'keep', close_response: 'keep',
        });
        dialog.add_response('keep', 'Keep Downloading');
        dialog.add_response('close', 'Cancel and Close');
        dialog.set_response_appearance('close', Adw.ResponseAppearance.DESTRUCTIVE);
        dialog.connect('response', (_dialog, response) => {
            if (response === 'close') {
                this.closeConfirmed = true;
                this.window.close();
            }
        });
        dialog.present(this.window);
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
        if (isApproved(item)) {
            const approved = new Gtk.Label({
                label: 'Approved', tooltip_text: 'Hand-picked by the Wallpaper Engine team',
                halign: Gtk.Align.START, valign: Gtk.Align.START, margin_top: 8, margin_start: 8,
            });
            approved.add_css_class('workshop-approved');
            previewFrame.add_overlay(approved);
        }
        const installed = new Gtk.Image({
            icon_name: 'object-select-symbolic', tooltip_text: 'Downloaded',
            halign: Gtk.Align.END, valign: Gtk.Align.START, margin_top: 8, margin_end: 8,
        });
        installed.add_css_class('workshop-installed');
        previewFrame.add_overlay(installed);
        const progress = new Gtk.ProgressBar({ valign: Gtk.Align.END, visible: false });
        progress.add_css_class('workshop-progress');
        previewFrame.add_overlay(progress);
        const card = { button, installed, progress };
        this.cards.set(item.publishedfileid, card);
        installed.visible = this.installed.has(item.publishedfileid);
        this.showCardDownload(card, this.downloads.get(item.publishedfileid));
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

        const tags = (item.tags ?? []).filter(tag => tag.tag !== APPROVED_TAG)
            .map(tag => tag.display_name).filter(Boolean);
        if (tags.length) {
            const label = new Gtk.Label({ label: tags.join(', '), wrap: true, xalign: 0 });
            label.add_css_class('dim-label');
            body.append(label);
        }
        if (item.short_description)
            body.append(new Gtk.Label({ label: item.short_description, wrap: true, xalign: 0 }));

        const metadata = new Adw.PreferencesGroup();
        if (isApproved(item)) {
            metadata.add(new Adw.ActionRow({
                title: 'Approved', subtitle: 'Hand-picked by the Wallpaper Engine team',
            }));
        }
        if (Number(item.file_size) > 0) {
            metadata.add(new Adw.ActionRow({
                title: 'Download Size', subtitle: GLib.format_size(Number(item.file_size)),
            }));
        }
        const assetsRow = new Adw.ActionRow({
            title: 'Wallpaper Engine Assets',
            subtitle: 'Scene wallpapers draw with them. The first scene download also fetches them, about 700 MB.',
            visible: false,
        });
        metadata.add(assetsRow);
        if (Number.isInteger(item.star_rating) && item.star_rating > 0) {
            metadata.add(new Adw.ActionRow({
                title: 'Steam Rating', subtitle: `${item.star_rating} of 5 stars`,
            }));
        }
        if (Number.isInteger(item.subscriptions)) {
            metadata.add(new Adw.ActionRow({
                title: 'Subscriptions', subtitle: item.subscriptions.toLocaleString(),
            }));
        }
        body.append(metadata);

        const downloadStatus = new Gtk.Label({ xalign: 0, hexpand: true, ellipsize: Pango.EllipsizeMode.END });
        downloadStatus.add_css_class('heading');
        const downloadDetail = new Gtk.Label({ xalign: 1 });
        downloadDetail.add_css_class('dim-label');
        downloadDetail.add_css_class('numeric');
        const downloadBar = new Gtk.ProgressBar({ hexpand: true, valign: Gtk.Align.CENTER });
        const showLog = new Gtk.Button({ icon_name: 'utilities-terminal-symbolic', tooltip_text: 'Show SteamCMD Log' });
        const cancelDownload = new Gtk.Button({ icon_name: 'process-stop-symbolic', tooltip_text: 'Cancel Download' });
        for (const button of [showLog, cancelDownload]) {
            button.add_css_class('flat');
            button.add_css_class('circular');
        }
        showLog.connect('clicked', () => this.showDownloadLog(this.downloads.get(id)));
        cancelDownload.connect('clicked', () => this.cancelDownload(this.downloads.get(id)));
        const downloadText = new Gtk.Box({ spacing: 12 });
        downloadText.append(downloadStatus);
        downloadText.append(downloadDetail);
        const downloadRow = new Gtk.Box({ spacing: 6 });
        for (const widget of [downloadBar, showLog, cancelDownload])
            downloadRow.append(widget);
        const downloadBox = new Gtk.Box({
            orientation: Gtk.Orientation.VERTICAL, spacing: 4, visible: false,
            margin_top: 10, margin_start: 20, margin_end: 14,
        });
        downloadBox.append(downloadText);
        downloadBox.append(downloadRow);
        toolbar.add_bottom_bar(downloadBox);

        const actions = new Adw.WrapBox({
            child_spacing: 8, line_spacing: 8,
            margin_top: 8, margin_bottom: 12, margin_start: 20, margin_end: 20,
        });
        let remoteMedia = null;
        const request = new Gio.Cancellable();
        const previewButton = new Gtk.Button({ label: 'Preview', visible: false });
        // A downloaded wallpaper previews as itself, others as Steam's preview.
        previewButton.connect('clicked', () => {
            const project = this.installed.get(id);
            if (project || remoteMedia)
                this.preview(item.title, image.paintable, project ? { project } : { media: remoteMedia });
        });
        actions.append(previewButton);
        const steam = new Gtk.Button({ label: 'Steam Workshop' });
        steam.connect('clicked', () => this.openInSteam(id));
        actions.append(steam);
        const accountKnown = STEAM_ACCOUNT.test(this.settings.get_string('workshop-steam-account'));
        const download = accountKnown ? new Adw.SplitButton({ label: 'Download' }) : new Gtk.Button({ label: 'Download' });
        if (accountKnown) {
            const menu = new Gio.Menu();
            menu.append('Use Another Steam Account', 'download.change-account');
            const actions = new Gio.SimpleActionGroup();
            const changeAccount = new Gio.SimpleAction({ name: 'change-account' });
            changeAccount.connect('activate', () => this.requestDownload(item, { changeAccount: true }));
            actions.add_action(changeAccount);
            download.insert_action_group('download', actions);
            download.menu_model = menu;
        }
        download.add_css_class('suggested-action');
        download.connect('clicked', () => this.requestDownload(item));
        actions.append(download);
        const remove = new Gtk.Button({ label: 'Delete' });
        remove.add_css_class('destructive-action');
        remove.connect('clicked', () => this.confirmDelete(this.installed.get(id)));
        actions.append(remove);
        const apply = new Gtk.Button({ label: 'Set as Wallpaper' });
        apply.add_css_class('suggested-action');
        actions.append(apply);
        toolbar.add_bottom_bar(actions);

        const update = () => {
            const project = this.installed.get(id);
            const active = project?.dir === this.settings.get_string('item');
            const job = this.downloads.get(id);
            previewButton.visible = Boolean(project || remoteMedia);
            download.visible = Boolean(STEAMCMD) && !project && !job;
            assetsRow.visible = !project && isScene(item) && !wallpaperEngineAssets();
            downloadBox.visible = Boolean(job);
            if (job) {
                downloadStatus.label = job.status;
                downloadDetail.label = job.detail;
                if (job.fraction !== null)
                    downloadBar.fraction = job.fraction;
                showLog.visible = Boolean(job.terminal);
                cancelDownload.sensitive = !job.cancelling;
            }
            remove.visible = Boolean(project?.dir.startsWith(steamCmdDirectory + '/'));
            apply.visible = Boolean(project);
            apply.sensitive = !active;
            apply.label = active ? 'Current Wallpaper' : 'Set as Wallpaper';
        };
        apply.connect('clicked', () => {
            if (this.setWallpaper(id))
                update();
        });
        this.detailUpdate = update;
        this.detailPulse = () => {
            const job = this.downloads.get(id);
            if (job?.fraction === null && !job.prompt)
                downloadBar.pulse();
        };
        dialog.connect('closed', () => {
            request.cancel();
            if (this.detailUpdate === update) {
                this.detailUpdate = null;
                this.detailPulse = null;
            }
        });
        update();
        const preview = previewUrl(item.preview_url, 960);
        if (preview)
            this.loadPreview(image, preview, request);
        if (!this.installed.has(id)) {
            this.findPreviewMedia(item, request).then(media => {
                if (!request.is_cancelled()) {
                    remoteMedia = media;
                    update();
                }
            });
        }
        dialog.present(this.window);
    }

    async findPreviewMedia(item, request) {
        const url = previewUrl(item.preview_url, 0);
        if (!url)
            return null;
        try {
            const message = Soup.Message.new('HEAD', url);
            await this.session.send_and_read_async(message, GLib.PRIORITY_DEFAULT, request);
            if (message.status_code !== Soup.Status.OK || request.is_cancelled())
                return null;
            const [type] = message.response_headers.get_content_type();
            if (type?.startsWith('video/'))
                return Gio.File.new_for_uri(url);
            if (type === 'image/gif') {
                const bytes = await this.get(url, request);
                const stream = Gio.MemoryInputStream.new_from_bytes(bytes);
                const animation = await GdkPixbuf.PixbufAnimation.new_from_stream_async(stream, request);
                if (!animation.is_static_image())
                    return Gio.File.new_for_uri(url);
            }
        } catch {
            // A missing or unreadable Steam preview does not affect the details.
        }
        return null;
    }

    // A real render of a downloaded wallpaper, or Steam's preview media.
    async preview(title, paintable, { project = null, media = null }) {
        const dialog = new Adw.Dialog({ title, content_width: 760, content_height: 510 });
        const toolbar = new Adw.ToolbarView();
        toolbar.add_top_bar(new Adw.HeaderBar());
        dialog.set_child(toolbar);

        const stack = new Gtk.Stack();
        const artwork = new Gtk.Picture({ paintable, content_fit: Gtk.ContentFit.CONTAIN });
        stack.add_named(artwork, 'artwork');
        stack.add_named(new Adw.Spinner({ width_request: 32, height_request: 32,
            halign: Gtk.Align.CENTER, valign: Gtk.Align.CENTER }), 'loading');
        stack.visible_child_name = paintable ? 'artwork' : 'loading';
        toolbar.set_content(stack);
        const status = new Gtk.Label({
            wrap: true, visible: false, margin_start: 12, margin_end: 12, margin_top: 8, margin_bottom: 8,
        });
        status.add_css_class('dim-label');
        toolbar.add_bottom_bar(status);
        const failed = message => {
            if (message)
                console.warn(`wpebg: ${title} — ${message}`);
            stack.visible_child_name = 'artwork';
            status.label = 'This preview could not be played.';
            status.visible = true;
        };

        let closed = false;
        let stop = null;
        dialog.connect('closed', () => {
            closed = true;
            stop?.();
        });
        dialog.present(this.window);

        try {
            if (project?.scene)
                stop = await this.previewScene(project, stack, failed);
            else if (project?.page)
                stop = await this.previewPage(project, stack);
            else if (project?.video || media)
                stop = this.previewVideo(project?.video ? Gio.File.new_for_path(project.video) : media, stack, failed);
        } catch (error) {
            failed(error.message);
        }
        if (closed)
            stop?.();
    }

    previewVideo(file, stack, failed) {
        const video = new Gtk.Video({ autoplay: true, loop: true });
        stack.add_named(video, 'live');
        const stream = Gtk.MediaFile.new_for_file(file);
        stream.muted = true;
        stream.connect('notify::error', () => {
            if (stream.error)
                failed(stream.error.message);
        });
        video.media_stream = stream;
        stack.visible_child_name = 'live';
        return () => {
            stream.pause();
            video.media_stream = null;
        };
    }

    // Loaded on first use: WebKit is heavy and only previews need it here.
    async previewPage(project, stack) {
        const { webView } = await import('./web-view.js');
        const view = webView(project.dir, project);
        stack.add_named(view, 'live');
        stack.visible_child_name = 'live';
        return () => view.terminate_web_process();
    }

    // skwd-paper renders at the size of the monitor showing this window,
    // within 1920 pixels across, as reading frames back costs per pixel.
    async previewScene(project, stack, failed) {
        const assets = wallpaperEngineAssets();
        if (!assets)
            throw new Error('the assets of Wallpaper Engine are missing');
        const { default: WpeBgGtk } = await import('gi://WpeBgGtk');
        const display = this.window.get_display();
        const surface = this.window.get_surface();
        const monitor = (surface && display.get_monitor_at_surface(surface)) ?? display.get_monitors().get_item(0);
        const { width, height } = monitor.geometry;
        const scale = Math.min(monitor.scale_factor, 1920 / width);
        const size = `${Math.round(width * scale)}x${Math.round(height * scale)}`;

        const scene = WpeBgGtk.Scene.new();
        const picture = new Gtk.Picture({ paintable: scene, content_fit: Gtk.ContentFit.CONTAIN });
        stack.add_named(picture, 'live');
        let shown = false;
        scene.connect('invalidate-contents', () => {
            if (!shown) {
                shown = true;
                stack.visible_child_name = 'live';
            }
        });
        scene.connect('error', (_scene, message) => failed(message));
        const assignment = JSON.stringify({
            outputs: ['preview'],
            source: { kind: 'we', path: project.dir },
            scene: { assets_dir: assets },
            mute: true,
        });
        const binary = GLib.canonicalize_filename('../../../../bin/wpebg-scene',
            Gio.File.new_for_uri(import.meta.url).get_parent().get_path());
        scene.start([binary, 'present-plasma', '--assignment', assignment, '--stream-size', size,
            '--stream-fps', '30', '--stream-fd', '3', '--stream-logical', `${width}x${height}`,
            '--stream-output', 'preview'], []);
        return () => scene.stop();
    }

    requestDownload(item, { changeAccount = false } = {}) {
        const saved = this.settings.get_string('workshop-steam-account');
        if (!changeAccount && STEAM_ACCOUNT.test(saved)) {
            this.startDownload(item, saved);
            return;
        }

        const account = new Adw.EntryRow({ title: 'Steam account name', text: saved });
        const list = new Gtk.ListBox({ selection_mode: Gtk.SelectionMode.NONE });
        list.add_css_class('boxed-list');
        list.append(account);
        const dialog = new Adw.AlertDialog({
            heading: 'Download with Steam',
            body: 'Use the Steam account that owns Wallpaper Engine.',
            extra_child: list, default_response: 'download', close_response: 'cancel',
        });
        dialog.add_response('cancel', 'Cancel');
        dialog.add_response('download', 'Download');
        dialog.set_response_appearance('download', Adw.ResponseAppearance.SUGGESTED);
        const valid = () => STEAM_ACCOUNT.test(account.text);
        const sync = () => dialog.set_response_enabled('download', valid());
        account.connect('changed', sync);
        sync();
        let started = false;
        const start = () => {
            started = true;
            this.startDownload(item, account.text);
        };
        account.connect('entry-activated', () => {
            if (valid()) {
                start();
                dialog.close();
            }
        });
        dialog.connect('response', (_dialog, response) => {
            if (response === 'download' && !started)
                start();
        });
        dialog.present(this.window);
        account.grab_focus();
    }

    startDownload(item, account) {
        const id = item.publishedfileid;
        if (this.downloads.has(id))
            return;
        const job = { item, account, status: 'Waiting for the current download', fraction: 0, detail: '' };
        this.downloads.set(id, job);
        this.downloadQueue.push(job);
        this.downloadPulse ??= GLib.timeout_add(GLib.PRIORITY_DEFAULT, 120, () => {
            if (!this.downloads.size) {
                this.downloadPulse = null;
                return GLib.SOURCE_REMOVE;
            }
            for (const [jobId, { fraction, prompt }] of this.downloads) {
                if (fraction === null && !prompt)
                    this.cards.get(jobId)?.progress.pulse();
            }
            this.detailPulse?.();
            return GLib.SOURCE_CONTINUE;
        });
        this.downloadChanged(job);
        this.nextDownload();
    }

    nextDownload() {
        if (this.activeDownload || !this.downloadQueue.length)
            return;
        this.activeDownload = this.downloadQueue.shift();
        this.runDownload(this.activeDownload);
    }

    downloadChanged(job) {
        const card = this.cards.get(job.item.publishedfileid);
        if (card)
            this.showCardDownload(card, this.downloads.get(job.item.publishedfileid));
        this.detailUpdate?.();
    }

    showCardDownload({ progress }, job) {
        progress.visible = Boolean(job);
        if (job && job.fraction !== null)
            progress.fraction = job.fraction;
    }

    setDownload(job, status, fraction = null, detail = '') {
        Object.assign(job, { status, fraction, detail });
        this.downloadChanged(job);
    }

    cancelDownload(job) {
        if (!job || job.finished || job.cancelling)
            return;
        job.cancelling = true;
        const queued = this.downloadQueue.indexOf(job);
        if (queued >= 0) {
            this.downloadQueue.splice(queued, 1);
            this.downloads.delete(job.item.publishedfileid);
            this.downloadChanged(job);
            return;
        }
        this.closePrompt(job);
        this.setDownload(job, 'Cancelling download');
        job.spawn?.cancel();
        job.sendInput?.('\x03').catch(() => {});
    }

    closePrompt(job) {
        if (!job.prompt)
            return;
        job.prompt.forced = true;
        job.prompt.dialog.force_close();
        job.prompt = null;
    }

    promptDownload(job, kind, key) {
        const [heading, body, field] = {
            password: ['Sign In to Steam', `Enter the Steam password for ${job.account}.`, 'Password'],
            guard: ['Steam Guard Code', 'Enter the code from the Steam Mobile app or from the email Steam sent you.', 'Code'],
            approve: ['Approve the Sign-In', 'Confirm this sign-in in the Steam Mobile app. The download continues afterwards.'],
        }[kind];
        const dialog = new Adw.AlertDialog({ heading, body, close_response: 'cancel' });
        dialog.add_response('cancel', 'Cancel Download');
        const prompt = { kind, key, dialog };
        job.prompt = prompt;
        this.setDownload(job, heading);

        const submit = text => {
            prompt.done = true;
            job.answeredKey = key;
            this.setDownload(job, 'Verifying the sign-in');
            job.sendInput(text + '\r').catch(() => {
                job.answeredKey = null;
                if (!job.finished && !job.cancelling)
                    this.setDownload(job, 'Could not send this response to SteamCMD');
            });
        };
        let entry = null;
        if (field) {
            entry = kind === 'password' ? new Adw.PasswordEntryRow({ title: field }) : new Adw.EntryRow({ title: field });
            const list = new Gtk.ListBox({ selection_mode: Gtk.SelectionMode.NONE });
            list.add_css_class('boxed-list');
            list.append(entry);
            dialog.extra_child = list;
            dialog.add_response('submit', kind === 'password' ? 'Sign In' : 'Verify');
            dialog.set_response_appearance('submit', Adw.ResponseAppearance.SUGGESTED);
            dialog.default_response = 'submit';
            const sync = () => dialog.set_response_enabled('submit', Boolean(entry.text));
            entry.connect('changed', sync);
            sync();
            entry.connect('entry-activated', () => {
                if (entry.text && !prompt.done) {
                    submit(entry.text);
                    dialog.close();
                }
            });
        } else {
            dialog.add_response('close', 'Close');
            dialog.default_response = 'close';
        }
        dialog.connect('response', (_dialog, response) => {
            if (job.prompt === prompt)
                job.prompt = null;
            if (prompt.done || prompt.forced)
                return;
            if (response === 'submit')
                submit(entry.text);
            else if (response === 'cancel')
                this.cancelDownload(job);
        });
        dialog.connect('closed', () => {
            if (entry)
                entry.text = '';
        });
        dialog.present(this.window);
        entry?.grab_focus();
    }

    showDownloadLog(job) {
        if (!job?.terminal || job.terminal.get_parent())
            return;
        const dialog = new Adw.Dialog({ title: 'SteamCMD Log', content_width: 680, content_height: 420 });
        const toolbar = new Adw.ToolbarView();
        toolbar.add_top_bar(new Adw.HeaderBar());
        if (job.failure)
            toolbar.add_top_bar(new Adw.Banner({ title: job.failure, revealed: true }));
        const scroller = new Gtk.ScrolledWindow({ child: job.terminal, hscrollbar_policy: Gtk.PolicyType.NEVER });
        toolbar.set_content(scroller);
        dialog.set_child(toolbar);
        // The terminal outlives the dialog while SteamCMD keeps running.
        dialog.connect('closed', () => { scroller.child = null; });
        dialog.present(this.window);
    }

    setWallpaper(id) {
        this.refreshInstalled();
        const project = this.installed.get(id);
        return isPlayable(project) && this.settings.set_string('item', project.dir);
    }

    downloadFinished(job, message) {
        const id = job.item.publishedfileid;
        this.closePrompt(job);
        job.terminal.input_enabled = false;
        this.downloads.delete(id);
        this.activeDownload = null;
        this.refreshInstalled();
        if (this.installed.has(id))
            this.settings.set_string('workshop-steam-account', job.account);
        if (this.installed.has(id) && job.assets && !wallpaperEngineAssets() && !job.cancelling) {
            job.failure = 'SteamCMD did not deliver the assets of Wallpaper Engine.';
            const toast = new Adw.Toast({
                title: 'Could not download the assets for scene wallpapers', button_label: 'Show Log', timeout: 0,
            });
            toast.connect('button-clicked', () => this.showDownloadLog(job));
            this.overlay.add_toast(toast);
        } else if (this.installed.has(id)) {
            const toast = new Adw.Toast({
                title: `Downloaded “${job.item.title}”`, use_markup: false, button_label: 'Set as Wallpaper',
            });
            toast.connect('button-clicked', () => this.setWallpaper(id));
            this.overlay.add_toast(toast);
        } else if (!job.cancelling) {
            job.failure = message;
            const toast = new Adw.Toast({
                title: `Could not download “${job.item.title}”`, use_markup: false,
                button_label: 'Show Log', timeout: 0,
            });
            toast.connect('button-clicked', () => this.showDownloadLog(job));
            this.overlay.add_toast(toast);
        }
        this.downloadChanged(job);
        this.nextDownload();
    }

    runDownload(job) {
        const { item, account } = job;
        const root = steamCmdDirectory;
        const isolatedHome = GLib.build_filenamev([root, 'home']);
        const terminal = new Vte.Terminal({ scrollback_lines: 500, allow_hyperlink: false });
        job.terminal = terminal;
        if (GLib.mkdir_with_parents(isolatedHome, 0o700) < 0) {
            job.finished = true;
            this.downloadFinished(job, 'Could not create the download folder');
            return;
        }
        const downloadProgress = new SteamDownloadProgress(root, item.publishedfileid);
        job.assets = isScene(item) && !wallpaperEngineAssets();
        const environment = [
            'LC_ALL=C',
            `WPEBG_STEAMCMD_ROOT=${root}`,
            `HOME=${isolatedHome}`,
            `XDG_DATA_HOME=${isolatedHome}/.local/share`,
            `XDG_CONFIG_HOME=${isolatedHome}/.config`,
            `XDG_CACHE_HOME=${isolatedHome}/.cache`,
        ];
        this.setDownload(job, 'Starting SteamCMD');

        let nativeWorkshopProgress = false;
        let lastConsoleLine = '';
        const sample = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 400, () => {
            if (job.cancelling || job.prompt)
                return GLib.SOURCE_CONTINUE;
            const estimate = downloadProgress.read();
            if (estimate?.committing) {
                this.setDownload(job, estimate.assets ? 'Installing Wallpaper Engine assets' : 'Installing the wallpaper', 1);
            } else if (estimate && !nativeWorkshopProgress) {
                const value = Math.min(estimate.done / estimate.total, 0.99);
                const written = GLib.format_size(estimate.done);
                const total = GLib.format_size(estimate.total);
                const speed = estimate.speed ? ` · ${GLib.format_size(estimate.speed)}/s` : '';
                this.setDownload(job, estimate.assets ? 'Downloading Wallpaper Engine assets' : 'Downloading', value,
                    `${Math.floor(value * 100)}% · ${written} of ${total}${speed}`);
            }
            return GLib.SOURCE_CONTINUE;
        });
        terminal.connect('contents-changed', () => {
            if (job.finished || job.cancelling)
                return;
            const [, row] = terminal.get_cursor_position();
            const [output] = terminal.get_text_range_format(
                Vte.Format.TEXT, Math.max(0, row - 4), 0, row, terminal.get_column_count());
            if (!output)
                return;
            const line = output.trimEnd().split('\n').at(-1)?.trim() ?? '';
            const password = /^password:$/i.test(line);
            const guard = /^(?:(?:please )?enter (?:the |your )?)?(?:(?:steam[ -]?)?guard|two[ -]factor|auth(?:entication|enticator)?|email|confirmation)?\s*code:$/i.test(line);
            if (password || guard) {
                const key = `${row}:${line}`;
                if (key !== job.answeredKey && job.prompt?.key !== key) {
                    this.closePrompt(job);
                    this.promptDownload(job, password ? 'password' : 'guard', key);
                }
                return;
            }

            if (job.prompt && job.prompt.kind !== 'approve')
                this.closePrompt(job);
            if (line === lastConsoleLine)
                return;
            lastConsoleLine = line;
            const percentage = line.match(/\[\s*(\d+(?:\.\d+)?)%\]|\bprogress:\s*(\d+(?:\.\d+)?)\s*%?/i);
            let status = null;
            let fraction = null;
            if (percentage) {
                nativeWorkshopProgress ||= Boolean(percentage[2]);
                status = percentage[1] ? 'Updating SteamCMD' : job.itemDone ? 'Downloading Wallpaper Engine assets' : 'Downloading';
                fraction = Math.min(1, Number(percentage[1] ?? percentage[2]) / 100);
            } else if (/\b(?:Downloading item|Starting Workshop download)\b/i.test(line)) {
                status = 'Downloading';
            } else if (/\b(?:Success\. Downloaded item|Download item \d+ result\s*:\s*OK)\b/i.test(line)) {
                job.itemDone = true;
                status = job.assets ? 'Downloading Wallpaper Engine assets' : 'Checking the download';
                fraction = job.assets ? null : 1;
            } else if (/\b(?:logging in|connecting.*Steam)\b/i.test(line)) {
                status = 'Connecting to Steam';
            } else if (/\b(?:confirm|approve).*(?:Steam Guard|Steam Mobile|mobile app)\b/i.test(line)) {
                if (job.prompt?.kind !== 'approve')
                    this.promptDownload(job, 'approve', line);
                return;
            }
            if (status) {
                this.closePrompt(job);
                this.setDownload(job, status, fraction);
            }
        });
        job.sendInput = async text => {
            const pty = terminal.get_pty();
            if (pty) {
                // The log is usually not on screen, so write to the PTY directly.
                const input = GioUnix.OutputStream.new(pty.get_fd(), false);
                await input.write_all_async(new TextEncoder().encode(text), GLib.PRIORITY_DEFAULT, null);
            }
        };

        const finish = message => {
            if (job.finished)
                return;
            job.finished = true;
            GLib.Source.remove(sample);
            this.downloadFinished(job, message);
        };
        job.spawn = new Gio.Cancellable();
        terminal.connect('child-exited', () => finish('SteamCMD did not deliver a playable video.'));
        terminal.spawn_async(Vte.PtyFlags.DEFAULT, root,
            [STEAMCMD, '+force_install_dir', root, '+login', account,
                '+workshop_download_item', APP_ID, item.publishedfileid,
                // Wallpaper Engine is a Windows app, so SteamCMD has to be told.
                ...(job.assets ? ['+@sSteamCmdForcePlatformType', 'windows',
                    '+force_install_dir', wallpaperEngineDirectory, '+app_update', APP_ID] : []),
                '+quit'],
            environment, GLib.SpawnFlags.DEFAULT, null, -1, job.spawn, (_terminal, _pid, error) => {
                if (error)
                    finish(job.cancelling ? null : 'Could not start SteamCMD');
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
            if (isPlayable(project) && (dir === chosen || !this.installed.has(project.id)))
                this.installed.set(project.id, project);
        }
        this.updateCards();
    }

    updateCards() {
        for (const [id, { installed }] of this.cards)
            installed.visible = this.installed.has(id);
        this.detailUpdate?.();
        this.refreshLibrary();
    }

    buildLibrary() {
        this.library = new Gtk.Box({
            homogeneous: true, spacing: 14, margin_top: 6, margin_bottom: 16, margin_start: 16, margin_end: 16,
        });
        this.libraryCards = [];
        this.libraryColumns = 5;

        const actions = new Gio.SimpleActionGroup();
        const project = parameter => this.libraryCards.find(({ project }) => project?.dir === parameter.unpack())?.project;
        for (const [name, run] of [
            ['preview', target => this.preview(target.title, null, { project: target })],
            ['steam', target => this.openInSteam(target.id)],
            ['delete', target => this.confirmDelete(target)],
        ]) {
            const action = new Gio.SimpleAction({ name, parameter_type: new GLib.VariantType('s') });
            action.connect('activate', (_action, parameter) => {
                const target = project(parameter);
                if (target)
                    run(target);
            });
            actions.add_action(action);
        }
        this.library.insert_action_group('library', actions);

        const discover = new Gtk.Button({ label: 'Discover Wallpapers', halign: Gtk.Align.CENTER });
        discover.add_css_class('pill');
        discover.add_css_class('suggested-action');
        discover.connect('clicked', () => { this.pages.visible_child_name = 'discover'; });
        const empty = new Adw.StatusPage({
            icon_name: 'folder-download-symbolic', title: 'No Wallpapers Yet',
            description: 'Wallpapers you download from the Workshop show up here.', child: discover,
        });
        const grid = new Adw.BreakpointBin({
            width_request: 180, height_request: 180,
            child: new Gtk.ScrolledWindow({
                hscrollbar_policy: Gtk.PolicyType.NEVER,
                child: new Gtk.Viewport({ child: this.library, vscroll_policy: Gtk.ScrollablePolicy.NATURAL }),
            }),
        });
        for (const [width, columns] of [[1000, 4], [790, 3], [585, 2], [380, 1]]) {
            const breakpoint = new Adw.Breakpoint({
                condition: Adw.BreakpointCondition.parse(`max-width: ${width}px`),
            });
            breakpoint.connect('apply', () => this.layoutLibrary(columns));
            breakpoint.connect('unapply', () => this.layoutLibrary(5));
            grid.add_breakpoint(breakpoint);
        }
        this.libraryStack = new Gtk.Stack();
        this.libraryStack.add_named(grid, 'items');
        this.libraryStack.add_named(empty, 'empty');
        return this.libraryStack;
    }

    // Same-height tiles dealt round-robin into columns line up as a grid.
    layoutLibrary(count = this.libraryColumns) {
        this.libraryColumns = count;
        for (const { button } of this.libraryCards)
            button.get_parent()?.remove(button);
        while (this.library.get_first_child())
            this.library.remove(this.library.get_first_child());
        const columns = Array.from({ length: count }, () => {
            const column = new Gtk.Box({ orientation: Gtk.Orientation.VERTICAL, spacing: 14 });
            this.library.append(column);
            return column;
        });
        this.libraryCards.forEach(({ button }, index) => columns[index % count].append(button));
    }

    refreshLibrary() {
        if (!this.library || this.pages.visible_child_name !== 'installed')
            return;
        const chosen = this.settings.get_string('item');
        const projects = new Map();
        for (const dir of itemDirectories()) {
            const project = readProject(dir);
            if (project && (dir === chosen || !projects.has(project.id)))
                projects.set(project.id, project);
        }
        const sorted = [...projects.values()].sort((a, b) =>
            Number(this.libraryReason(b) === null) - Number(this.libraryReason(a) === null) ||
            a.title.localeCompare(b.title));
        const key = JSON.stringify(sorted.map(({ dir }) => dir));
        if (key !== this.libraryKey) {
            this.libraryKey = key;
            this.libraryCards = [null, ...sorted].map(project => this.libraryCard(project));
            this.layoutLibrary();
        }
        for (const { project, button, current } of this.libraryCards) {
            const active = (project?.dir ?? '') === chosen;
            current.visible = active;
            if (active)
                button.add_css_class('workshop-current');
            else
                button.remove_css_class('workshop-current');
        }
        this.libraryStack.visible_child_name = sorted.length ? 'items' : 'empty';
    }

    // GTK's own loaders skip GIF, the usual Workshop preview; the first frame
    // at tile size is all a tile needs.
    async loadLibraryPreview(picture, path) {
        try {
            const stream = await Gio.File.new_for_path(path).read_async(GLib.PRIORITY_LOW, null);
            const pixbuf = await GdkPixbuf.Pixbuf.new_from_stream_at_scale_async(stream, 480, 480, true, null);
            picture.paintable = Gdk.Texture.new_for_pixbuf(pixbuf);
        } catch {
            // The tile keeps its plain background.
        }
    }

    // Why an installed item cannot be shown, or null when it can.
    libraryReason(project) {
        if (!isPlayable(project))
            return project.type === 'application' ? 'Windows programs cannot run as a wallpaper' : 'This wallpaper cannot be shown';
        if (project.scene && !wallpaperEngineAssets())
            return 'Needs the assets of Wallpaper Engine; download a scene wallpaper to fetch them';
        return null;
    }

    libraryCard(project) {
        const picture = new LibraryCover({ content_fit: Gtk.ContentFit.COVER });
        const preview = project ? project.preview : gnomeBackground();
        if (preview)
            this.loadLibraryPreview(picture, preview);
        const cover = new Gtk.Overlay({ child: picture, overflow: Gtk.Overflow.HIDDEN });
        cover.add_css_class('workshop-library-cover');
        if (!preview) {
            cover.add_overlay(new Gtk.Image({
                icon_name: project ? 'image-x-generic-symbolic' : 'preferences-desktop-wallpaper-symbolic',
                pixel_size: 32, halign: Gtk.Align.CENTER, valign: Gtk.Align.CENTER,
            }));
        }
        const current = new Gtk.Image({
            icon_name: 'object-select-symbolic', tooltip_text: 'Current wallpaper',
            halign: Gtk.Align.END, valign: Gtk.Align.START, margin_top: 8, margin_end: 8,
        });
        current.add_css_class('workshop-installed');
        cover.add_overlay(current);

        const reason = project ? this.libraryReason(project) : null;
        const kind = project ? project.type.replace(/^\w/, c => c.toUpperCase()) : null;
        // A short natural width, so long titles do not widen the columns.
        const title = new Gtk.Label({
            label: project?.title ?? 'None', xalign: 0, ellipsize: Pango.EllipsizeMode.END, max_width_chars: 16,
        });
        title.add_css_class('heading');
        const subtitle = new Gtk.Label({
            label: kind ?? 'The ordinary GNOME background',
            xalign: 0, ellipsize: Pango.EllipsizeMode.END, max_width_chars: 16,
        });
        subtitle.add_css_class('dim-label');
        subtitle.add_css_class('caption');
        const caption = new Gtk.Box({
            orientation: Gtk.Orientation.VERTICAL, spacing: 2,
            margin_top: 8, margin_bottom: 10, margin_start: 12, margin_end: 12,
        });
        caption.append(title);
        caption.append(subtitle);
        const box = new Gtk.Box({ orientation: Gtk.Orientation.VERTICAL });
        box.append(cover);
        box.append(caption);
        const button = new Gtk.Button({ child: box, tooltip_text: reason ?? project?.title ?? null });
        button.add_css_class('workshop-card');
        if (reason)
            box.add_css_class('dim-label');
        button.connect('clicked', () => {
            if (reason)
                this.overlay.add_toast(new Adw.Toast({ title: reason }));
            else if (this.settings.set_string('item', project?.dir ?? '') && project)
                this.overlay.add_toast(new Adw.Toast({ title: `Wallpaper set to “${project.title}”`, use_markup: false }));
        });

        if (project) {
            const menu = new Gio.Menu();
            const target = new GLib.Variant('s', project.dir);
            const add = (label, action) => {
                const item = Gio.MenuItem.new(label, null);
                item.set_action_and_target_value(`library.${action}`, target);
                menu.append_item(item);
            };
            if (!reason)
                add('Preview', 'preview');
            if (/^\d+$/.test(project.id))
                add('Steam Workshop', 'steam');
            if (project.dir.startsWith(steamCmdDirectory + '/'))
                add('Delete', 'delete');
            const popover = new Gtk.PopoverMenu({ menu_model: menu, has_arrow: false, halign: Gtk.Align.START });
            popover.set_parent(button);
            const open = (x, y) => {
                popover.pointing_to = new Gdk.Rectangle({ x, y, width: 1, height: 1 });
                popover.popup();
            };
            const click = new Gtk.GestureClick({ button: Gdk.BUTTON_SECONDARY });
            click.connect('pressed', (_gesture, _count, x, y) => open(x, y));
            button.add_controller(click);
            const press = new Gtk.GestureLongPress();
            press.connect('pressed', (_gesture, x, y) => open(x, y));
            button.add_controller(press);
        }
        return { project, button, current };
    }

    confirmDelete(project) {
        const dialog = new Adw.AlertDialog({
            heading: 'Delete Wallpaper?', body: `“${project.title}” is removed from this computer.`,
            default_response: 'cancel', close_response: 'cancel',
        });
        dialog.add_response('cancel', 'Cancel');
        dialog.add_response('delete', 'Delete');
        dialog.set_response_appearance('delete', Adw.ResponseAppearance.DESTRUCTIVE);
        dialog.connect('response', (_dialog, response) => {
            if (response !== 'delete')
                return;
            if (this.settings.get_string('item') === project.dir)
                this.settings.set_string('item', '');
            try {
                deleteTree(Gio.File.new_for_path(project.dir));
            } catch (error) {
                console.warn(error.message);
                this.overlay.add_toast(new Adw.Toast({ title: 'Could not delete the wallpaper' }));
            }
            this.refreshInstalled();
        });
        dialog.present(this.window);
    }

    requestLink() {
        const entry = new Gtk.Entry({
            placeholder_text: 'steam://url/CommunityFilePage/…', activates_default: true,
        });
        const dialog = new Adw.AlertDialog({
            heading: 'Add from Link', body: 'Paste a Steam Workshop link or item ID.',
            extra_child: entry, default_response: 'open', close_response: 'cancel',
        });
        dialog.add_response('cancel', 'Cancel');
        dialog.add_response('open', 'Open');
        dialog.set_response_appearance('open', Adw.ResponseAppearance.SUGGESTED);
        const sync = () => dialog.set_response_enabled('open', Boolean(itemIdFromLink(entry.text)));
        entry.connect('changed', sync);
        sync();
        // A link already copied is the usual case.
        this.window.get_clipboard().read_text_async(null, (clipboard, result) => {
            try {
                const text = clipboard.read_text_finish(result);
                if (text && !entry.text && itemIdFromLink(text))
                    entry.text = text.trim();
            } catch {
                // Nothing to prefill.
            }
        });
        dialog.connect('response', (_dialog, response) => {
            const id = itemIdFromLink(entry.text);
            if (response === 'open' && id)
                this.openItem(id);
        });
        dialog.present(this.window);
    }

    async openItem(id) {
        let item;
        try {
            const message = Soup.Message.new_from_encoded_form('POST',
                'https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/',
                `itemcount=1&publishedfileids%5B0%5D=${id}`);
            const bytes = await this.session.send_and_read_async(message, GLib.PRIORITY_DEFAULT, null);
            if (message.status_code !== Soup.Status.OK)
                throw new Error(`Steam returned HTTP ${message.status_code}`);
            item = JSON.parse(new TextDecoder().decode(bytes.get_data())).response?.publishedfiledetails?.[0];
        } catch (error) {
            console.warn(error.message);
            this.overlay.add_toast(new Adw.Toast({ title: 'Could not reach the Steam Workshop' }));
            return;
        }
        if (item?.result !== 1 || typeof item.title !== 'string') {
            this.overlay.add_toast(new Adw.Toast({ title: 'No Workshop item with this ID' }));
            return;
        }
        if (String(item.consumer_app_id) !== APP_ID) {
            this.overlay.add_toast(new Adw.Toast({ title: 'This Workshop item is not a wallpaper' }));
            return;
        }
        const description = (item.description ?? '').replace(/\[[^\]]*\]/g, '').trim();
        this.showDetails({
            ...item,
            publishedfileid: id,
            tags: (item.tags ?? []).map(({ tag }) => ({ tag, display_name: tag })),
            short_description: description.length > 300 ? description.slice(0, 300).trimEnd() + '…' : description,
        }, null);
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
        .workshop-split {
            --sidebar-bg-color: var(--window-bg-color);
            --sidebar-fg-color: var(--window-fg-color);
            --sidebar-backdrop-color: var(--window-bg-color);
        }
        .workshop-filters {
            background-color: var(--window-bg-color);
        }
        .workshop-filters headerbar {
            background: transparent;
        }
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
        menubutton.workshop-tag > button {
            min-height: 25px;
            padding: 1px 9px;
            border-radius: 999px;
        }
        menubutton.workshop-included > button {
            color: var(--accent-fg-color);
            background: var(--accent-bg-color);
        }
        menubutton.workshop-excluded > button {
            color: var(--error-color);
            background: color-mix(in srgb, var(--error-color), var(--card-bg-color) 85%);
        }
        .workshop-cover { border-radius: 12px; }
        .workshop-caption {
            padding: 12px 12px 8px;
            border-radius: 0 0 12px 12px;
            color: white;
            background: linear-gradient(transparent, alpha(black, .84));
            opacity: 0;
            transition: opacity 160ms ease;
        }
        button.workshop-card:hover .workshop-caption,
        button.workshop-card:focus-visible .workshop-caption {
            opacity: 1;
        }
        progressbar.workshop-progress {
            margin: 0 10px 10px;
        }
        progressbar.workshop-progress > trough {
            min-height: 6px;
            border-radius: 999px;
            background: alpha(black, .6);
        }
        progressbar.workshop-progress > trough > progress {
            min-height: 6px;
            border-radius: 999px;
        }
        .workshop-library-cover {
            border-radius: 12px 12px 0 0;
            background: alpha(currentColor, .06);
        }
        button.workshop-card.workshop-current {
            box-shadow: 0 2px 6px alpha(black, .18), 0 0 0 2px var(--accent-bg-color);
        }
        .workshop-installed, .workshop-approved {
            padding: 5px;
            border-radius: 999px;
            color: white;
            background: alpha(black, .72);
        }
        .workshop-approved {
            padding: 4px 8px;
            font-size: .85em;
            font-weight: bold;
            opacity: 0;
            transition: opacity 160ms ease;
        }
        button.workshop-card:hover .workshop-approved,
        button.workshop-card:focus-visible .workshop-approved {
            opacity: 1;
        }
    `);
    Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
});

app.connect('activate', () => {
    const window = app.active_window ?? new WorkshopWindow(app).window;
    window.present();
});

app.run(ARGV);
