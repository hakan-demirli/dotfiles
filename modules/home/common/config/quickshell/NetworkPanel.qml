pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Networking

Item {
    id: root

    enum Page {
        List,
        Password,
        Details,
        Share
    }

    property int page: NetworkPanel.Page.List
    property WifiNetwork selectedNetwork: null
    property string password: ""
    property bool passwordVisible: false
    property string errorMessage: ""

    readonly property var sortedNetworks: NetworkService.networks

    signal requestClose

    implicitWidth: Theme.metrics.menuWidth
    implicitHeight: {
        switch (page) {
        case NetworkPanel.Page.Password:
            return Theme.metrics.panelDialogHeight;
        case NetworkPanel.Page.Details:
        case NetworkPanel.Page.Share:
            return Theme.metrics.panelExtraTallHeight;
        default:
            return Theme.metrics.panelTallHeight;
        }
    }
    focus: true

    function showList() {
        page = NetworkPanel.Page.List;
        selectedNetwork = null;
        password = "";
        errorMessage = "";
        forceActiveFocus();
    }

    function beginPassword(network) {
        selectedNetwork = network;
        page = NetworkPanel.Page.Password;
        password = "";
        errorMessage = "";
        Qt.callLater(() => passwordInput.forceActiveFocus());
    }

    function showDetails(network) {
        selectedNetwork = network;
        page = NetworkPanel.Page.Details;
    }

    function back() {
        if (page === NetworkPanel.Page.Share)
            page = NetworkPanel.Page.Details;
        else
            showList();
    }

    function connectPending() {
        if (page !== NetworkPanel.Page.Password || !selectedNetwork || password.length < 8)
            return;
        errorMessage = "";
        NetworkService.connectNetwork(selectedNetwork, password);
    }

    onSelectedNetworkChanged: {
        if (!selectedNetwork && page !== NetworkPanel.Page.List)
            showList();
    }

    Component.onCompleted: NetworkService.scanning = true
    Component.onDestruction: NetworkService.scanning = false

    Keys.onEscapePressed: {
        if (page === NetworkPanel.Page.List)
            requestClose();
        else
            back();
    }

    ScriptModel {
        id: networkModel

        values: root.sortedNetworks
    }

    Connections {
        target: NetworkService

        function onActiveNetworkChanged() {
            if (root.page === NetworkPanel.Page.Password && root.selectedNetwork === NetworkService.activeNetwork)
                root.showList();
        }

        function onLastErrorChanged() {
            root.errorMessage = NetworkService.lastError;
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Theme.space.large
        spacing: Theme.space.small

        MenuHeader {
            Layout.fillWidth: true
            title: root.page === NetworkPanel.Page.List || !root.selectedNetwork ? "Network" : root.selectedNetwork.name || "Hidden network"
            subtitle: {
                switch (root.page) {
                case NetworkPanel.Page.Password:
                    return "Enter the network password";
                case NetworkPanel.Page.Details:
                    return "Network details";
                case NetworkPanel.Page.Share:
                    return "Share the network";
                default:
                    return NetworkService.status;
                }
            }
            showBack: root.page !== NetworkPanel.Page.List
            onBack: root.back()
            onClose: root.requestClose()
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.page === NetworkPanel.Page.List
            spacing: Theme.space.small

            Rectangle {
                Layout.fillWidth: true
                visible: NetworkService.wiredDevice !== null
                implicitHeight: Theme.metrics.controlRowHeight
                radius: Theme.shape.large
                color: ShellPalette.surface
                border.width: Theme.metrics.stroke
                border.color: ShellPalette.indicator

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: Theme.space.medium
                    anchors.rightMargin: Theme.space.medium
                    spacing: Theme.space.medium

                    Text {
                        text: "\ueb2f"
                        color: NetworkService.wiredConnected ? ShellPalette.foreground : ShellPalette.foregroundMuted
                        font.family: Theme.font.symbols
                        font.pixelSize: Theme.icon.medium
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0

                        Text {
                            Layout.fillWidth: true
                            text: NetworkService.wiredConnected ? NetworkService.connectionName : "Ethernet"
                            textFormat: Text.PlainText
                            color: ShellPalette.foreground
                            elide: Text.ElideRight
                            font.family: Theme.font.plain
                            font.pixelSize: Theme.font.bodyLargeSize
                            font.weight: Theme.font.titleMediumWeight
                        }

                        Text {
                            Layout.fillWidth: true
                            text: NetworkService.wiredConnected ? NetworkService.status : NetworkService.wiredDevice && NetworkService.wiredDevice.hasLink ? "Not connected" : "Cable unplugged"
                            textFormat: Text.PlainText
                            color: ShellPalette.foregroundMuted
                            elide: Text.ElideRight
                            font.family: Theme.font.plain
                            font.pixelSize: Theme.font.bodySmallSize
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                visible: NetworkService.wirelessDevice !== null
                implicitHeight: Theme.metrics.controlRowHeight
                radius: Theme.shape.large
                color: ShellPalette.surface
                border.width: Theme.metrics.stroke
                border.color: ShellPalette.indicator

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: Theme.space.medium
                    anchors.rightMargin: Theme.space.medium
                    spacing: Theme.space.medium

                    Text {
                        text: NetworkService.wifiEnabled ? "\ue63e" : "\ue648"
                        color: NetworkService.wifiEnabled ? ShellPalette.foreground : ShellPalette.foregroundMuted
                        font.family: Theme.font.symbols
                        font.pixelSize: Theme.icon.medium
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0

                        Text {
                            text: "Wi-Fi"
                            color: ShellPalette.foreground
                            font.family: Theme.font.plain
                            font.pixelSize: Theme.font.bodyLargeSize
                            font.weight: Theme.font.titleMediumWeight
                        }

                        Text {
                            text: NetworkService.wifiEnabled ? "On" : "Off"
                            color: ShellPalette.foregroundMuted
                            font.family: Theme.font.plain
                            font.pixelSize: Theme.font.bodySmallSize
                        }
                    }

                    ToggleSwitch {
                        checked: NetworkService.wifiEnabled
                        onToggled: checked => NetworkService.setWifi(checked)
                    }
                }
            }

            Text {
                Layout.fillWidth: true
                visible: root.errorMessage.length > 0
                text: root.errorMessage
                textFormat: Text.PlainText
                color: ShellPalette.foreground
                wrapMode: Text.Wrap
                font.family: Theme.font.plain
                font.pixelSize: Theme.font.bodySmallSize
            }

            Text {
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: !NetworkService.wifiAvailable || networkModel.values.length === 0
                text: NetworkService.wifiAvailable ? "Searching for networks..." : "Turn on Wi-Fi to see nearby networks."
                color: ShellPalette.foregroundMuted
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                font.family: Theme.font.plain
                font.pixelSize: Theme.font.bodyMediumSize
            }

            ListView {
                id: networkList

                keyNavigationEnabled: false

                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: NetworkService.wifiAvailable && count > 0
                clip: true
                spacing: Theme.metrics.listSpacing
                boundsBehavior: Flickable.StopAtBounds
                model: networkModel

                delegate: NetworkRow {
                    required property var modelData

                    width: networkList.width
                    network: modelData
                    onPasswordRequested: network => root.beginPassword(network)
                    onDetailsRequested: network => root.showDetails(network)
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.page === NetworkPanel.Page.Password
            spacing: Theme.space.medium

            Item {
                Layout.fillHeight: true
            }

            Text {
                Layout.alignment: Qt.AlignHCenter
                text: "\ue63e"
                color: ShellPalette.foreground
                font.family: Theme.font.symbols
                font.pixelSize: Theme.icon.extraLarge
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: Theme.metrics.textFieldHeight
                radius: Theme.shape.medium
                color: ShellPalette.surface
                border.width: passwordInput.activeFocus ? Theme.metrics.focusStroke : Theme.metrics.stroke
                border.color: passwordInput.activeFocus ? ShellPalette.foreground : ShellPalette.indicator

                TextInput {
                    id: passwordInput

                    anchors.left: parent.left
                    anchors.right: showPassword.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.leftMargin: Theme.space.medium
                    anchors.rightMargin: Theme.space.small
                    text: root.password
                    color: ShellPalette.foreground
                    selectionColor: ShellPalette.indicator
                    selectedTextColor: ShellPalette.foreground
                    echoMode: root.passwordVisible ? TextInput.Normal : TextInput.Password
                    verticalAlignment: TextInput.AlignVCenter
                    clip: true
                    font.family: Theme.font.plain
                    font.pixelSize: Theme.font.bodyLargeSize
                    onTextChanged: root.password = text
                    Keys.onReturnPressed: root.connectPending()
                    // A console has no keyboard, so the on-screen one comes with the field.
                    onActiveFocusChanged: {
                        if (!SystemActions.consoleShell)
                            return;
                        if (activeFocus)
                            KeyboardService.open();
                        else
                            KeyboardService.close();
                    }
                }

                Text {
                    id: showPassword

                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.rightMargin: Theme.space.medium
                    text: root.passwordVisible ? "\ue8f5" : "\ue8f4"
                    color: ShellPalette.foregroundMuted
                    font.family: Theme.font.symbols
                    font.pixelSize: Theme.icon.small

                    ActionArea {
                        anchors.margins: -Theme.space.medium
                        cornerRadius: Theme.shape.full
                        onActivated: root.passwordVisible = !root.passwordVisible
                    }
                }
            }

            Text {
                Layout.fillWidth: true
                visible: root.errorMessage.length > 0
                text: root.errorMessage
                textFormat: Text.PlainText
                color: ShellPalette.foreground
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                font.family: Theme.font.plain
                font.pixelSize: Theme.font.bodySmallSize
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: Theme.metrics.primaryButtonHeight
                radius: Theme.shape.full
                color: root.password.length >= 8 ? ShellPalette.foreground : ShellPalette.indicator

                Text {
                    anchors.centerIn: parent
                    text: root.selectedNetwork && NetworkService.connectingNetwork === root.selectedNetwork ? "Connecting..." : "Connect"
                    color: root.password.length >= 8 ? ShellPalette.background : ShellPalette.foregroundMuted
                    font.family: Theme.font.plain
                    font.pixelSize: Theme.font.labelLargeSize
                    font.weight: Theme.font.labelLargeWeight
                }

                ActionArea {
                    enabled: root.password.length >= 8 && root.selectedNetwork && NetworkService.connectingNetwork !== root.selectedNetwork
                    cornerRadius: parent.radius
                    onActivated: root.connectPending()
                }
            }

            Item {
                Layout.fillHeight: true
            }
        }

        Loader {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: sourceComponent !== null
            sourceComponent: {
                switch (root.page) {
                case NetworkPanel.Page.Details:
                    return detailsComponent;
                case NetworkPanel.Page.Share:
                    return shareComponent;
                default:
                    return null;
                }
            }
        }
    }

    Component {
        id: detailsComponent

        NetworkDetails {
            network: root.selectedNetwork
            onShareRequested: root.page = NetworkPanel.Page.Share
        }
    }

    Component {
        id: shareComponent

        NetworkShare {
            network: root.selectedNetwork
        }
    }
}
