//@ pragma UseQApplication
//@ pragma IconTheme Adwaita
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

ShellRoot {
    Variants { model: Quickshell.screens; Desktop {} }
    Variants { model: Quickshell.screens; Backdrop {} }
    Variants { model: Quickshell.screens; Overlay {} }
    Variants { model: Quickshell.screens; Panel {} }
    Variants { model: Quickshell.screens; Bar {} }
    Variants { model: Quickshell.screens; Shelf {} }
    Variants { model: Quickshell.screens; AppMenuBar {} }
    Variants { model: Quickshell.screens; Corner {} }
    Variants { model: Quickshell.screens; Corner { right: true } }
    Toasts {}
    Landing {}
    VolumePopup { id: volume }

    // Bound in hyprland.lua through hl.dsp.global. Super is a release bind, and
    // Hyprland sends only `released` for those.
    GlobalShortcut { appid: "glass"; name: "overview"; onReleased: Session.mode || Session.panel ? Session.close() : Session.open("overview") }
    GlobalShortcut { appid: "glass"; name: "prepare"; onPressed: Session.prepare() }
    // The first time takes a second, for icons and shaders. Spend it unseen.
    Timer { running: true; interval: 1500; onTriggered: Session.prepare() }
    GlobalShortcut { appid: "glass"; name: "launchpad"; onPressed: Session.toggle("launchpad") }
    GlobalShortcut { appid: "glass"; name: "spotlight"; onPressed: Session.toggle("spotlight") }
    GlobalShortcut { appid: "glass"; name: "control"; onPressed: Session.drop("control", 0) }
    // The keys show it too, since at either end they change nothing.
    GlobalShortcut { appid: "glass"; name: "volume"; onPressed: volume.show() }

    IpcHandler {
        target: "shell"
        function open(mode: string, text: string): void { Session.open(mode, text); }
        function close(): void { Session.close(); }
        function panel(name: string): void { Session.drop(name, 0); }
    }
}
