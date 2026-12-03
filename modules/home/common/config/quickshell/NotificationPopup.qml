import QtQuick

Item {
    id: root

    required property var notification
    required property date now

    readonly property int lifetime: notification ? NotificationService.timeout(notification) : 0

    property int remaining: lifetime
    property double resumedAt: Date.now()

    implicitHeight: card.implicitHeight

    Component.onCompleted: entrance.start()

    HoverHandler {
        id: hover
    }

    Timer {
        interval: root.remaining
        running: root.lifetime > 0 && !hover.hovered
        onRunningChanged: {
            if (running)
                root.resumedAt = Date.now();
            else
                root.remaining = Math.max(0, root.remaining - (Date.now() - root.resumedAt));
        }
        onTriggered: NotificationService.retire(root.notification)
    }

    ParallelAnimation {
        id: entrance

        NumberAnimation {
            target: card
            property: "opacity"
            to: 1
            duration: Theme.duration.medium2
            easing.type: Easing.OutCubic
        }

        NumberAnimation {
            target: entranceOffset
            property: "x"
            to: 0
            duration: Theme.duration.medium2
            easing.type: Easing.OutCubic
        }
    }

    NotificationCard {
        id: card

        anchors.left: parent.left
        anchors.right: parent.right
        opacity: 0
        transform: Translate {
            id: entranceOffset

            x: root.width
        }
        notification: root.notification
        now: root.now
        onCloseRequested: NotificationService.close(root.notification)
    }
}
