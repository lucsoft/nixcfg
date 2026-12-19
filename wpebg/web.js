// Draws one web wallpaper in a window the extension turns into the desktop.
// Usage: gjs -m web.js <item directory> <width> <height>

import GLib from 'gi://GLib';
import Gtk from 'gi://Gtk?version=4.0';
import System from 'system';

import { webView } from './web-view.js';
import { readProject } from './workshop.js';

const [dir, width, height] = ARGV;
const project = readProject(dir);
if (!project?.page) {
    printerr(`wpebg-web: ${dir} is not a web wallpaper`);
    System.exit(1);
}

const view = webView(dir, project);
Gtk.init();
const window = new Gtk.Window({
    title: project.title, decorated: false, child: view,
    default_width: Number(width) || 1920, default_height: Number(height) || 1080,
});
const loop = new GLib.MainLoop(null, false);
window.connect('close-request', () => {
    loop.quit();
    return false;
});
window.present();
loop.run();
