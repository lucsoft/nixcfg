pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Services.Notifications

// Notifications: `popups` are on screen for a moment, `all` stay in the control
// center until they are dismissed.
Singleton {
    id: root
    property bool quiet: false
    property bool unseen: false
    property var popups: []
    property var times: ({})
    readonly property var all: [...server.trackedNotifications.values].reverse()
    readonly property bool open: Session.panel === "control"
    onOpenChanged: if (open) { unseen = false; popups = []; }
    onAllChanged: if (!all.length) unseen = false

    NotificationServer {
        id: server
        bodySupported: true
        actionsSupported: true
        imageSupported: true
        persistenceSupported: true
        onNotification: notification => {
            const id = notification.id, again = () => root.show(notification);
            notification.tracked = true;
            // An app may put new text into an old notification.
            notification.summaryChanged.connect(again);
            notification.bodyChanged.connect(again);
            notification.closed.connect(() => { root.hide(notification); delete root.times[id]; });
            root.show(notification);
            if (root.all.length > 50) root.all[root.all.length - 1].expire();
        }
    }

    function show(notification: var): void {
        times = Object.assign({}, times, { [notification.id]: new Date() });
        if (open) return;
        unseen = true;
        if ((!quiet || notification.urgency === NotificationUrgency.Critical) && !popups.includes(notification))
            popups = [notification, ...popups];
        else if (quiet && notification.transient) notification.expire();
    }
    function hide(notification: var): void { popups = popups.filter(other => other !== notification); }
    function timeOut(notification: var): void {
        hide(notification);
        if (notification.transient) notification.expire();
    }
    function pick(notification: var): void {
        const action = notification.actions.find(action => action.identifier === "default");
        if (action) action.invoke();
        else notification.dismiss();
    }
    function clear(): void { for (const notification of all) notification.dismiss(); }
    function age(notification: var, now: date): string {
        const minutes = Math.floor((now - (times[notification.id] ?? now)) / 60000);
        if (minutes < 1) return Theme.tr("now", "jetzt");
        if (minutes < 60) return Theme.tr(`${minutes} min`, `${minutes} Min.`);
        return minutes < 1440 ? `${Math.floor(minutes / 60)} h` : Theme.tr(`${Math.floor(minutes / 1440)} d`, `${Math.floor(minutes / 1440)} T.`);
    }
}
