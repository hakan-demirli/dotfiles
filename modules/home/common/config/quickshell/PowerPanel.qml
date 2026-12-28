import QtQuick
import QtQuick.Layouts

Item {
    id: root

    property string pendingAction: ""

    signal requestClose

    implicitWidth: Theme.metrics.menuWidth
    implicitHeight: actionLayout.implicitHeight + Theme.space.large * 2
    focus: true

    function actionIcon(action) {
        switch (action) {
        case "suspend":
            return "\ue1a6";
        case "hibernate":
            return "\ue897";
        case "logout":
            return "\ue9ba";
        case "reboot":
            return "\ue042";
        case "shutdown":
            return "\ue8ac";
        default:
            return "";
        }
    }

    function actionTitle(action) {
        switch (action) {
        case "suspend":
            return "Suspend";
        case "hibernate":
            return "Hibernate";
        case "logout":
            return "Log out";
        case "reboot":
            return "Restart";
        case "shutdown":
            return "Shut down";
        default:
            return "";
        }
    }

    function actionPrompt(action) {
        switch (action) {
        case "suspend":
            return "Suspend this device now?";
        case "hibernate":
            return "Hibernate this device now?";
        case "logout":
            return "Log out of this session now?";
        case "reboot":
            return "Restart this device now?";
        case "shutdown":
            return "Shut down this device now?";
        default:
            return "";
        }
    }

    function confirmAction() {
        const action = pendingAction;
        pendingAction = "";
        requestClose();
        SystemActions.executePowerAction(action);
    }

    Keys.onEscapePressed: {
        if (pendingAction)
            pendingAction = "";
        else
            MenuTrail.back();
    }

    ColumnLayout {
        id: actionLayout

        anchors.fill: parent
        anchors.margins: Theme.space.large
        visible: root.pendingAction.length === 0
        spacing: Theme.space.small

        MenuHeader {
            Layout.fillWidth: true
            title: "Power"
            subtitle: "Session and system"
            onClose: root.requestClose()
        }

        ControlTile {
            Layout.fillWidth: true
            visible: SystemActions.canSuspend
            icon: "\ue1a6"
            title: "Suspend"
            onActivated: root.pendingAction = "suspend"
        }

        ControlTile {
            Layout.fillWidth: true
            visible: SystemActions.canHibernate
            icon: "\ue897"
            title: "Hibernate"
            onActivated: root.pendingAction = "hibernate"
        }

        ControlTile {
            Layout.fillWidth: true
            icon: "\ue9ba"
            title: "Log out"
            onActivated: root.pendingAction = "logout"
        }

        ControlTile {
            Layout.fillWidth: true
            icon: "\ue042"
            title: "Restart"
            onActivated: root.pendingAction = "reboot"
        }

        ControlTile {
            Layout.fillWidth: true
            icon: "\ue8ac"
            title: "Shut down"
            onActivated: root.pendingAction = "shutdown"
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Theme.space.large
        visible: root.pendingAction.length > 0
        spacing: Theme.space.medium

        MenuHeader {
            Layout.fillWidth: true
            title: "Confirm action"
            showBack: true
            onBack: root.pendingAction = ""
            onClose: root.requestClose()
        }

        ConfirmAction {
            Layout.fillWidth: true
            Layout.fillHeight: true
            icon: root.actionIcon(root.pendingAction)
            title: root.actionTitle(root.pendingAction)
            prompt: root.actionPrompt(root.pendingAction)
            onCancelled: root.pendingAction = ""
            onConfirmed: root.confirmAction()
        }
    }
}
