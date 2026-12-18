import Gio from 'gi://Gio';
import GLib from 'gi://GLib';

import { APP_ID } from './workshop.js';

const decoder = new TextDecoder();
const MAX_LOG_READ = 64 * 1024;

function fileContents(path) {
    try {
        return decoder.decode(GLib.file_get_contents(path)[1]);
    } catch {
        return '';
    }
}

function steamCommandPid(rootPid) {
    // The Nix launcher wraps SteamCMD in a shell and a bubblewrap process.
    const pending = [rootPid];
    for (let index = 0; index < pending.length && index < 32; index++) {
        const pid = pending[index];
        if (fileContents(`/proc/${pid}/comm`).trim() === 'steamcmd')
            return pid;
        const children = fileContents(`/proc/${pid}/task/${pid}/children`).match(/\d+/g) ?? [];
        pending.push(...children);
    }
    return null;
}

function writtenBytes(pid) {
    // wchar counts bytes passed to write(), including cached file writes.
    const match = fileContents(`/proc/${pid}/io`).match(/^wchar:\s*(\d+)/m);
    return match ? Number(match[1]) : null;
}

export class SteamDownloadProgress {
    constructor(root) {
        this.log = Gio.File.new_for_path(GLib.build_filenamev([root, 'home', 'Steam', 'logs', 'content_log.txt']));
        const info = this.logInfo();
        this.offset = info?.get_size() ?? 0;
        this.inode = info?.get_attribute_uint64('unix::inode') ?? 0;
        this.total = 0;
        this.staged = 0;
        this.committing = false;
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

    read() {
        this.commandPid ??= this.pid ? steamCommandPid(this.pid) : null;
        const bytes = this.commandPid ? writtenBytes(this.commandPid) : null;
        if (bytes == null)
            this.commandPid = null;
        for (const line of this.newLogLines().split('\n')) {
            if (!line.includes(`AppID ${APP_ID} `))
                continue;
            const start = line.match(/update started.*\bstage\s+(\d+)\/(\d+)/);
            if (start) {
                this.staged = Number(start[1]);
                this.total = Number(start[2]);
                this.baseline = this.lastBytes ?? bytes;
                this.committing = false;
            } else if (line.includes('Workshop update changed') && line.includes('Committing')) {
                this.committing = true;
            }
        }
        this.lastBytes = bytes;
        if (this.committing)
            return { committing: true };
        if (!this.total || this.baseline == null || bytes == null)
            return null;
        const done = this.staged + Math.max(0, bytes - this.baseline);
        return { done: Math.min(done, this.total), total: this.total };
    }
}
