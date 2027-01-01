pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Installed apps, the dock's favourites (GNOME's own list, so both sessions
// share it) and the search behind Spotlight and Launchpad.
Singleton {
    id: root

    readonly property var all: [...DesktopEntries.applications.values]
        .filter(entry => !entry.noDisplay)
        .sort((a, b) => a.name.localeCompare(b.name))
    property var favouriteIds: []
    readonly property var favourites: favouriteIds
        .map(id => all.find(entry => entry.id === id))
        .filter(entry => entry)

    // Qt draws SVG masks and filters as black boxes, so app icons go through
    // librsvg once; render-icons prints the names it has a PNG for. Until it
    // has, there is no icon at all rather than a black one.
    property var rendered: null
    // Not Quickshell.cacheDir, which is a new one after every rebuild.
    readonly property string iconCache: `${Quickshell.env("XDG_CACHE_HOME") || Quickshell.env("HOME") + "/.cache"}/glass-icons`
    function icon(entry: var): string {
        if (!rendered) return "";
        if (rendered[entry?.icon]) return `file://${iconCache}/${entry.icon}.png`;
        return Quickshell.iconPath(entry?.icon ?? "", true) || Qt.resolvedUrl("app.svg");
    }
    function forWindow(appId: string): var {
        // Naming `all` makes bindings look again once the entries are loaded.
        return all.length ? DesktopEntries.heuristicLookup(appId ?? "") : null;
    }
    function launch(entry: var): void {
        if (entry.id === "org.gnome.Settings")
            Session.settings("");
        else if (entry.runInTerminal)
            Session.run(["kgx", "--", ...entry.command]);
        else
            Session.run(entry.command);
    }

    function fold(text: string): string {
        return (text ?? "").toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "");
    }
    // Prefix beats word start beats substring beats scattered letters.
    function score(text: string, query: string): int {
        const hay = fold(text);
        if (hay === query) return 100;
        if (hay.startsWith(query)) return 90;
        if (hay.split(/[\s\-_.]+/).some(word => word.startsWith(query))) return 75;
        if (hay.includes(query)) return 55;
        let at = -1;
        for (const letter of query) {
            at = hay.indexOf(letter, at + 1);
            if (at < 0) return 0;
        }
        return query.length > 2 && hay.length < 24 ? 25 : 0;
    }
    function search(text: string): var {
        const query = fold(text.trim());
        if (!query) return all;
        return all.map(entry => ({
            entry,
            score: Math.max(score(entry.name, query),
                score(entry.genericName, query) * 0.7,
                ...entry.keywords.map(word => fold(word).startsWith(query) ? 50 : 0)),
        })).filter(hit => hit.score > 20)
            .sort((a, b) => b.score - a.score || a.entry.name.localeCompare(b.entry.name))
            .map(hit => hit.entry);
    }

    Process {
        running: root.all.length > 0
        command: ["glass-render-icons", root.iconCache, ...root.all.map(entry => entry.icon)]
        stdout: StdioCollector {
            // Entries that load late restart the process; "--" ends a whole run.
            onStreamFinished: if (text.endsWith("--\n"))
                root.rendered = text.split("\n").reduce((names, name) => { names[name] = true; return names; }, {})
        }
    }
    Process {
        running: true
        command: ["dconf", "read", "/org/gnome/shell/favorite-apps"]
        stdout: StdioCollector {
            onStreamFinished: root.favouriteIds = (text.match(/'([^']+)\.desktop'/g) ?? [])
                .map(id => id.slice(1, -9))
        }
    }
}
