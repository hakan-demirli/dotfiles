pragma ComponentBehavior: Bound

import QtQuick

Item {
    id: root

    readonly property double start: DeadlineService.now
    readonly property double span: DeadlineService.timelineDays * DeadlineService.day
    readonly property int markerSize: Theme.space.small
    readonly property int trackHeight: Theme.space.extraSmall
    readonly property int gap: Theme.space.extraSmall
    readonly property int pillPadding: Theme.space.small
    readonly property real maximumLabelWidth: root.width / 5
    readonly property color backdrop: Qt.alpha(ShellPalette.background, 1 - Theme.opacity.inactive)
    readonly property var placed: root.place(DeadlineService.upcoming.filter(event => event.start < root.start + root.span))
    readonly property var ticks: root.mondays()

    function position(time) {
        const fraction = Math.max(0, Math.min(1, (time - root.start) / root.span));
        return Math.sqrt(fraction) * root.width;
    }

    function series(title) {
        const match = title.match(/^([^\s:]+)(:?)\s/);
        if (!match || (match[2].length === 0 && !/\d/.test(match[1])))
            return "";
        return match[1];
    }

    function brief(title, previous) {
        const text = title.replace(/\s*\(internal\)\s*$/i, "");
        const name = root.series(text);
        if (name.length === 0 || name !== previous)
            return text;
        const rest = text.slice(name.length).replace(/^:?\s*/, "");
        return rest.length > 0 ? rest : text;
    }

    function textWidth(text) {
        return labelMetrics.advanceWidth(text);
    }

    function place(events) {
        let previous = "";
        const entries = events.map(event => {
            const title = root.brief(event.title, previous);
            previous = root.series(event.title);
            return {
                event: event,
                x: root.position(event.start),
                end: root.position(event.end),
                range: event.end - event.start >= DeadlineService.day,
                internal: DeadlineService.internal(event),
                time: DeadlineService.status(event, false),
                title: title,
                left: 0,
                width: 0,
                shown: false
            };
        });
        entries.forEach((entry, index) => {
            const timeWidth = root.textWidth(entry.time) + root.pillPadding * 2;
            const desired = Math.min(root.maximumLabelWidth, timeWidth + root.gap + root.textWidth(entry.title));
            const nextDot = index + 1 < entries.length ? entries[index + 1].x - root.markerSize / 2 - root.gap : root.width;
            const previousEdge = index > 0 ? Math.max(entries[index - 1].x + root.markerSize / 2, entries[index - 1].shown ? entries[index - 1].left + entries[index - 1].width : 0) + root.gap : 0;
            const rightStart = entry.x + root.markerSize / 2 + root.gap;
            const rightRoom = nextDot - rightStart;
            const leftEnd = entry.x - root.markerSize / 2 - root.gap;
            const leftRoom = leftEnd - previousEdge;
            if (rightRoom >= timeWidth) {
                entry.width = Math.min(desired, rightRoom);
                entry.left = rightStart;
                entry.shown = true;
            } else if (leftRoom >= timeWidth) {
                entry.width = Math.min(desired, leftRoom);
                entry.left = leftEnd - entry.width;
                entry.shown = true;
            }
        });
        return entries;
    }

    function mondays() {
        const day = new Date(root.start);
        day.setHours(0, 0, 0, 0);
        day.setDate(day.getDate() + ((8 - day.getDay()) % 7 || 7));
        const found = [];
        while (day.getTime() < root.start + root.span) {
            found.push(day.getTime());
            day.setDate(day.getDate() + 7);
        }
        return found;
    }

    implicitHeight: Theme.font.labelSmallLine

    FontMetrics {
        id: labelMetrics

        font.family: Theme.font.plain
        font.pixelSize: Theme.font.labelSmallSize
        font.weight: Theme.font.labelSmallWeight
    }

    Rectangle {
        y: (root.height - height) / 2
        width: root.width
        height: root.trackHeight
        radius: Theme.shape.full
        color: root.backdrop
    }

    Rectangle {
        y: (root.height - height) / 2
        width: Theme.metrics.focusStroke
        height: root.markerSize
        color: ShellPalette.foreground
    }

    Repeater {
        model: root.ticks

        Rectangle {
            required property double modelData

            x: root.position(modelData)
            y: (root.height - height) / 2
            width: Theme.metrics.stroke
            height: root.trackHeight
            color: ShellPalette.foregroundMuted
        }
    }

    Repeater {
        model: root.placed

        Item {
            id: entry

            required property var modelData

            readonly property color tone: DeadlineService.colour(entry.modelData.event)

            anchors.fill: parent

            Rectangle {
                x: entry.modelData.range ? entry.modelData.x : entry.modelData.x - root.markerSize / 2
                y: (root.height - height) / 2
                width: entry.modelData.range ? Math.max(root.markerSize, entry.modelData.end - entry.modelData.x) : root.markerSize
                height: root.markerSize
                radius: Theme.shape.full
                color: entry.modelData.internal ? root.backdrop : entry.tone
                border.width: entry.modelData.internal ? Theme.metrics.focusStroke : 0
                border.color: entry.tone
            }

            Rectangle {
                visible: entry.modelData.shown
                x: entry.modelData.left
                width: entry.modelData.width
                height: root.height
                radius: Theme.shape.full
                color: root.backdrop

                Row {
                    anchors.fill: parent
                    anchors.leftMargin: root.pillPadding
                    anchors.rightMargin: root.pillPadding
                    spacing: root.gap

                    Text {
                        id: time

                        anchors.verticalCenter: parent.verticalCenter
                        text: entry.modelData.time
                        color: entry.tone
                        font: labelMetrics.font
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(0, parent.width - time.width - parent.spacing)
                        visible: width > root.textWidth("ab…")
                        text: entry.modelData.title
                        textFormat: Text.PlainText
                        color: ShellPalette.foreground
                        elide: Text.ElideRight
                        font: labelMetrics.font
                    }
                }
            }
        }
    }
}
