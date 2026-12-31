import QtQuick
import QtQuick.Layouts

// The question before the app in front ends.
Item {
    id: root

    // The app can end by itself while the question is open.
    readonly property bool pending: Launcher.active

    signal requestClose

    implicitWidth: Theme.metrics.menuWidth
    implicitHeight: content.implicitHeight + Theme.space.large * 2
    focus: true

    onPendingChanged: {
        if (!root.pending)
            root.requestClose();
    }
    Keys.onEscapePressed: MenuTrail.back()

    ColumnLayout {
        id: content

        anchors.fill: parent
        anchors.margins: Theme.space.large
        spacing: Theme.space.medium

        MenuHeader {
            Layout.fillWidth: true
            title: Launcher.title
            onClose: root.requestClose()
        }

        ConfirmAction {
            Layout.fillWidth: true
            Layout.fillHeight: true
            icon: "\ue879"
            title: Launcher.held ? "End game" : "Quit"
            prompt: Launcher.held ? `The game can stay open on ${Launcher.item.host}. If you end it, you can lose progress that you did not save.` : "You can lose progress that you did not save."
            alternative: Launcher.held ? "Leave stream" : ""
            onCancelled: MenuTrail.back()
            onAlternativeChosen: {
                root.requestClose();
                Launcher.leave();
            }
            onConfirmed: {
                root.requestClose();
                Launcher.quit();
            }
        }
    }
}
