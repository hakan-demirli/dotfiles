pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Networking

Item {
    id: root

    enum Page {
        List,
        Login,
        Details,
        Share,
        Forget
    }

    readonly property bool typing: SystemActions.consoleShell && page === NetworkPanel.Page.Login
    property int page: NetworkPanel.Page.List
    property WifiNetwork selectedNetwork: null
    property bool hiddenLogin: false

    readonly property var sortedNetworks: NetworkService.networks

    signal requestClose
    signal requestMenu(string menu)

    implicitWidth: Theme.metrics.menuWidth
    implicitHeight: {
        switch (page) {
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
        hiddenLogin = false;
        forceActiveFocus();
    }

    function beginLogin(network) {
        selectedNetwork = network;
        hiddenLogin = network === null;
        NetworkService.lastError = "";
        page = NetworkPanel.Page.Login;
    }

    function showDetails(network) {
        selectedNetwork = network;
        page = NetworkPanel.Page.Details;
    }

    function back() {
        if (page === NetworkPanel.Page.Share || page === NetworkPanel.Page.Forget)
            page = NetworkPanel.Page.Details;
        else
            showList();
    }

    onSelectedNetworkChanged: {
        if (!selectedNetwork && !hiddenLogin && page !== NetworkPanel.Page.List)
            showList();
    }

    Component.onCompleted: NetworkService.scanning = true
    Component.onDestruction: {
        NetworkService.scanning = false;
        if (root.typing)
            KeyboardService.close();
    }
    // A console has no keyboard, and this page has only the login to type.
    onTypingChanged: {
        if (root.typing)
            KeyboardService.open();
        else
            KeyboardService.close();
    }

    Keys.onEscapePressed: {
        if (page === NetworkPanel.Page.List)
            MenuTrail.back();
        else
            back();
    }

    ScriptModel {
        id: networkModel

        values: root.sortedNetworks
    }

    Connections {
        target: AgentService

        function onConnectionFinished(ssid, error) {
            if (root.page === NetworkPanel.Page.Login && error.length === 0)
                root.showList();
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Theme.space.large
        spacing: Theme.space.small

        MenuHeader {
            Layout.fillWidth: true
            title: root.page === NetworkPanel.Page.List ? "Network" : root.selectedNetwork?.name || "Hidden network"
            showBack: root.page !== NetworkPanel.Page.List
            onBack: root.back()
            onClose: root.requestClose()
            actions: [
                HeaderButton {
                    visible: root.page === NetworkPanel.Page.List && TailscaleService.selectable
                    icon: "\ue0da"
                    attention: TailscaleService.exitNodeOffline
                    tooltip: `Tailscale: ${TailscaleService.status}`
                    onActivated: root.requestMenu("tailscale")
                },
                HeaderButton {
                    visible: root.page === NetworkPanel.Page.List && NetworkService.wifiAvailable
                    icon: "\ue145"
                    tooltip: "Join a hidden network"
                    onActivated: root.beginLogin(null)
                }
            ]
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
                            Layout.fillWidth: true
                            text: "Wi-Fi"
                            color: ShellPalette.foreground
                            font.family: Theme.font.plain
                            font.pixelSize: Theme.font.bodyLargeSize
                            font.weight: Theme.font.titleMediumWeight
                        }

                        Text {
                            Layout.fillWidth: true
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
                visible: NetworkService.lastError.length > 0
                text: NetworkService.lastError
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

            MenuList {
                visible: NetworkService.wifiAvailable && networkModel.values.length > 0
                spacing: Theme.metrics.listSpacing

                Repeater {
                    model: networkModel

                    NetworkRow {
                        required property var modelData

                        width: parent?.width ?? 0
                        network: modelData
                        onLoginRequested: network => root.beginLogin(network)
                        onDetailsRequested: network => root.showDetails(network)
                    }
                }
            }
        }

        Loader {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: sourceComponent !== null
            sourceComponent: {
                switch (root.page) {
                case NetworkPanel.Page.Login:
                    return loginComponent;
                case NetworkPanel.Page.Details:
                    return detailsComponent;
                case NetworkPanel.Page.Share:
                    return shareComponent;
                case NetworkPanel.Page.Forget:
                    return forgetComponent;
                default:
                    return null;
                }
            }
        }
    }

    Component {
        id: loginComponent

        NetworkLogin {
            network: root.selectedNetwork
            Component.onCompleted: Qt.callLater(begin)
        }
    }

    Component {
        id: detailsComponent

        NetworkDetails {
            network: root.selectedNetwork
            onShareRequested: root.page = NetworkPanel.Page.Share
            onForgetRequested: root.page = NetworkPanel.Page.Forget
        }
    }

    Component {
        id: shareComponent

        NetworkShare {
            network: root.selectedNetwork
        }
    }

    Component {
        id: forgetComponent

        ConfirmAction {
            icon: "\ue872"
            title: "Forget"
            prompt: "Delete the login of this network from this device?"
            onCancelled: root.back()
            onConfirmed: {
                NetworkService.forgetNetwork(root.selectedNetwork);
                root.showList();
            }
        }
    }
}
