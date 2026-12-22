pragma Singleton

import QtQuick
import Quickshell

Singleton {
    id: root

    enum Urgency {
        Now,
        Day,
        Week,
        Later
    }

    readonly property int minute: 60 * 1000
    readonly property int day: 24 * 60 * root.minute
    readonly property int listDays: 180
    readonly property int timelineDays: 42
    readonly property int refreshInterval: 10 * root.minute

    property alias timelineVisible: persisted.timelineVisible

    property var events: []
    property string error: ""
    property double updated: 0
    property bool loaded: false

    readonly property double now: clock.date.getTime()
    readonly property var upcoming: root.events.filter(event => event.end > root.now)
    readonly property var next: root.upcoming.find(event => event.start > root.now) ?? null
    readonly property string summary: {
        if (root.next)
            return `${root.remaining(root.next.start, true)} - ${root.next.title}`;
        if (root.error.length > 0)
            return root.error;
        return root.loaded ? `Nothing in ${root.listDays} days` : "Loading";
    }

    function apply(text) {
        let data;
        try {
            data = JSON.parse(text.trim());
        } catch (error) {
            root.events = [];
            root.error = "The deadlines helper printed no JSON";
            root.loaded = true;
            return;
        }
        root.events = Array.isArray(data.events) ? data.events : [];
        root.error = data.error || "";
        root.updated = data.updated || 0;
        root.loaded = true;
    }

    function refresh() {
        poller.refresh();
    }

    function toggleTimeline() {
        root.timelineVisible = !root.timelineVisible;
    }

    function remaining(time, precise) {
        const minutes = Math.max(0, Math.floor((time - root.now) / root.minute));
        const days = Math.floor(minutes / (24 * 60));
        const hours = Math.floor(minutes % (24 * 60) / 60);
        if (days > 0)
            return days < 7 ? `${days}d ${hours}h` : `${days}d`;
        if (hours > 0)
            return precise ? `${hours}h ${minutes % 60}m` : `${hours}h`;
        return `${minutes}m`;
    }

    function internal(event) {
        return /\(internal\)\s*$/i.test(event.title);
    }

    function urgency(event) {
        const left = event.start - root.now;
        if (left <= 0)
            return DeadlineService.Urgency.Now;
        if (left < root.day)
            return DeadlineService.Urgency.Day;
        return left < 7 * root.day ? DeadlineService.Urgency.Week : DeadlineService.Urgency.Later;
    }

    function colour(event) {
        switch (root.urgency(event)) {
        case DeadlineService.Urgency.Now:
            return ShellPalette.foreground;
        case DeadlineService.Urgency.Day:
            return Theme.palette.m3error;
        case DeadlineService.Urgency.Week:
            return Theme.palette.m3warning;
        default:
            return Theme.palette.m3primary;
        }
    }

    function when(event) {
        const start = new Date(event.start);
        if (!event.allDay)
            return Qt.formatDateTime(start, "ddd d MMM HH:mm");
        const last = new Date(event.end - root.day);
        if (last <= start)
            return Qt.formatDate(start, "ddd d MMM");
        return `${Qt.formatDate(start, "ddd d MMM")} - ${Qt.formatDate(last, "ddd d MMM")}`;
    }

    function status(event, precise) {
        return event.start > root.now ? root.remaining(event.start, precise) : `${root.remaining(event.end, precise)} left`;
    }

    PersistentProperties {
        id: persisted

        reloadableId: "deadlines"

        property bool timelineVisible: false
    }

    SystemClock {
        id: clock

        precision: SystemClock.Minutes
    }

    PollingCommand {
        id: poller

        command: ["deadlines", "json", "--days", String(root.listDays)]
        interval: root.refreshInterval
        onOutput: text => root.apply(text)
    }
}
