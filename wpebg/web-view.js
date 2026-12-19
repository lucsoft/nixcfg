// A web wallpaper in a WebKit view: the desktop helper (web.js) and the
// Workshop viewer's preview both draw with it.

import Gdk from 'gi://Gdk?version=4.0';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import WebKit from 'gi://WebKit?version=6.0';

import { inside } from './workshop.js';

const SCHEME = 'wpebg-item';

export function webView(dir, project) {
    // Workshop pages are anyone's upload, so the page only reaches files
    // inside its own item through a scheme of its own, never through
    // file://. The context is the view's own, so the scheme serves this item.
    const context = new WebKit.WebContext();
    context.register_uri_scheme(SCHEME, request => {
        const name = GLib.Uri.unescape_string(request.get_path().replace(/^\/+/, ''), null);
        const path = name ? inside(dir, name) : null;
        if (!path) {
            request.finish_error(new GLib.Error(Gio.IOErrorEnum, Gio.IOErrorEnum.NOT_FOUND, name ?? ''));
            return;
        }
        const file = Gio.File.new_for_path(path);
        const [type] = Gio.content_type_guess(path, null);
        const size = file.query_info('standard::size', Gio.FileQueryInfoFlags.NONE, null).get_size();
        request.finish(file.read(null), size, Gio.content_type_get_mime_type(type));
    });
    context.get_security_manager().register_uri_scheme_as_cors_enabled(SCHEME);
    context.get_security_manager().register_uri_scheme_as_secure(SCHEME);

    // Wallpaper Engine's page API. Audio and media listeners never fire; the
    // user properties get the defaults the item ships with.
    const content = new WebKit.UserContentManager();
    content.add_script(new WebKit.UserScript(`
        (() => {
            const properties = ${JSON.stringify(project.properties)};
            for (const name of ['wallpaperRegisterAudioListener', 'wallpaperRegisterMediaStatusListener',
                'wallpaperRegisterMediaPropertiesListener', 'wallpaperRegisterMediaThumbnailListener',
                'wallpaperRegisterMediaPlaybackListener', 'wallpaperRegisterMediaTimelineListener',
                'wallpaperRequestRandomFileForProperty'])
                window[name] = () => {};
            // System Animator pages build file:/// URLs from their own location;
            // point those back at the item.
            // Wrapped right after the script defining it ran, before it is used.
            document.addEventListener('load', function wrap() {
                const toFileProtocol = window.toFileProtocol;
                if (typeof toFileProtocol !== 'function')
                    return;
                document.removeEventListener('load', wrap, true);
                window.toFileProtocol = url => {
                    const path = decodeURIComponent(url);
                    if (!path.startsWith('${SCHEME}:'))
                        return toFileProtocol(url);
                    return encodeURI(path.replace(/\\\\/g, '/').replace(/^${SCHEME}:\\/+item\\/*/, '${SCHEME}://item/'))
                        .replace(/\\(/g, '%28').replace(/\\)/g, '%29');
                };
            }, true);
            window.addEventListener('load', () => setTimeout(() => {
                const listener = window.wallpaperPropertyListener;
                listener?.applyUserProperties?.(properties);
                listener?.applyGeneralProperties?.({ fps: 30 });
            }));
        })();`, WebKit.UserContentInjectedFrames.TOP_FRAME, WebKit.UserScriptInjectionTime.START, null, null));

    const settings = new WebKit.Settings({
        enable_webgl: true,
        enable_developer_extras: false,
        media_playback_requires_user_gesture: false,
        allow_file_access_from_file_urls: false,
        allow_universal_access_from_file_urls: false,
    });
    const view = new WebKit.WebView({ settings, user_content_manager: content, web_context: context });
    view.set_is_muted(true);
    view.set_background_color(new Gdk.RGBA({ red: 0, green: 0, blue: 0, alpha: 1 }));
    view.connect('decide-policy', (_view, decision, type) => {
        // Links open in the browser instead of replacing the wallpaper.
        if (type !== WebKit.PolicyDecisionType.NAVIGATION_ACTION && type !== WebKit.PolicyDecisionType.NEW_WINDOW_ACTION)
            return false;
        const uri = decision.get_navigation_action().get_request().get_uri();
        if (uri.startsWith(`${SCHEME}:`) && type === WebKit.PolicyDecisionType.NAVIGATION_ACTION)
            return false;
        decision.ignore();
        if (/^https?:/.test(uri) && decision.get_navigation_action().is_user_gesture())
            Gio.AppInfo.launch_default_for_uri_async(uri, null, null, null);
        return true;
    });

    const page = Gio.File.new_for_path(dir).get_relative_path(Gio.File.new_for_path(project.page));
    view.load_uri(`${SCHEME}://item/${GLib.Uri.escape_string(page, '/', false)}`);
    return view;
}
