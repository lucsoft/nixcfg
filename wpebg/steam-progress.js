import Gio from 'gi://Gio';
import GLib from 'gi://GLib';

import { APP_ID, wallpaperEngineDirectory } from './workshop.js';

const decoder = new TextDecoder();
const MAX_LOG_READ = 64 * 1024;
const SPEED_WINDOW_US = 3 * GLib.USEC_PER_SEC;

// SteamCMD writes chunks out of order into sparse files, so the file size
// runs ahead of the download; allocated blocks track it closely.
function allocatedBytes(dir) {
    let total = 0;
    let children;
    try {
        children = dir.enumerate_children('standard::name,standard::type,unix::blocks',
            Gio.FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
    } catch {
        return 0;
    }
    try {
        let info;
        while ((info = children.next_file(null))) {
            if (info.get_file_type() === Gio.FileType.DIRECTORY)
                total += allocatedBytes(dir.get_child(info.get_name()));
            else
                total += info.get_attribute_uint64('unix::blocks') * 512;
        }
    } catch {
        // Steam moves files away while committing.
    } finally {
        children.close(null);
    }
    return total;
}

export class SteamDownloadProgress {
    constructor(root, itemId) {
        const steam = GLib.build_filenamev([root, 'home', 'Steam']);
        this.log = Gio.File.new_for_path(GLib.build_filenamev([steam, 'logs', 'content_log.txt']));
        this.itemStaging = Gio.File.new_for_path(
            GLib.build_filenamev([steam, 'steamapps', 'workshop', 'downloads', APP_ID, itemId]));
        // Wallpaper Engine itself, fetched with the first scene wallpaper.
        this.appStaging = Gio.File.new_for_path(
            GLib.build_filenamev([wallpaperEngineDirectory, 'steamapps', 'downloading', APP_ID]));
        this.kind = 'Workshop';
        const info = this.logInfo();
        this.offset = info?.get_size() ?? 0;
        this.inode = info?.get_attribute_uint64('unix::inode') ?? 0;
        this.total = 0;
        this.committing = false;
        this.samples = [];
    }

    logInfo() {
        try {
            return this.log.query_info('standard::size,unix::inode', Gio.FileQueryInfoFlags.NONE, null);
        } catch {
            return null;
        }
    }

    newLogLines() {
        const info = this.logInfo();
        if (!info)
            return '';
        const size = info.get_size();
        const inode = info.get_attribute_uint64('unix::inode');
        if (inode !== this.inode || size < this.offset)
            this.offset = 0;
        this.inode = inode;
        if (size === this.offset)
            return '';

        try {
            const stream = this.log.read(null);
            try {
                stream.seek(Math.max(this.offset, size - MAX_LOG_READ), GLib.SeekType.SET, null);
                const bytes = stream.read_bytes(MAX_LOG_READ, null).get_data();
                // Leave a partial line for the next poll.
                const end = bytes.lastIndexOf(10);
                if (end < 0)
                    return '';
                this.offset = stream.tell() - bytes.length + end + 1;
                return decoder.decode(bytes.subarray(0, end + 1));
            } finally {
                stream.close(null);
            }
        } catch {
            return '';
        }
    }

    speed(done) {
        const now = GLib.get_monotonic_time();
        this.samples.push({ now, done });
        while (this.samples.length > 2 && now - this.samples[0].now > SPEED_WINDOW_US)
            this.samples.shift();
        const first = this.samples[0];
        const elapsed = (now - first.now) / GLib.USEC_PER_SEC;
        return elapsed >= 1 ? Math.max(0, done - first.done) / elapsed : null;
    }

    read() {
        for (const line of this.newLogLines().split('\n')) {
            if (!line.includes(`AppID ${APP_ID} `))
                continue;
            const start = line.match(/update started.*\bstage\s+\d+\/(\d+)/);
            const change = line.match(/\b(Workshop|App) update changed\b/);
            if (start) {
                this.total = Number(start[1]);
                this.committing = false;
                this.samples = [];
            } else if (change) {
                if (change[1] !== this.kind) {
                    this.kind = change[1];
                    this.total = 0;
                    this.committing = false;
                }
                this.committing ||= line.includes('Committing');
            }
        }
        const assets = this.kind === 'App';
        if (this.committing)
            return { committing: true, assets };
        if (!this.total)
            return null;
        const done = Math.min(allocatedBytes(assets ? this.appStaging : this.itemStaging), this.total);
        return { done, total: this.total, speed: this.speed(done), assets };
    }
}
