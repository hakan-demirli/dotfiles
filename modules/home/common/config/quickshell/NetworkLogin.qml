pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell.Networking

// The login of a network: a password, or an account that a server checks.
Flickable {
    id: root

    // A hidden network has no entry in the list, so its name is typed.
    property WifiNetwork network: null
    readonly property bool hidden: root.network === null
    property string hiddenSecurity: "wpa-psk"
    property string eap: "peap"
    property string inner: "mschapv2"
    // Most accounts need none of the options that only an expert knows.
    property bool advanced: false
    // The server name follows the user name until the user types it.
    property bool domainEdited: false

    readonly property string security: root.hidden ? root.hiddenSecurity : NetworkService.securityKey(root.network.security)
    readonly property bool enterprise: root.security.startsWith("wpa-eap")
    readonly property bool keyed: ["wpa-psk", "sae", "wep"].includes(root.security)
    readonly property bool tls: root.enterprise && root.eap === "tls"
    readonly property bool checksServer: root.enterprise && root.eap !== "pwd"
    readonly property bool busy: NetworkService.connecting
    readonly property bool complete: (!root.hidden || name.text.length > 0) && (!root.keyed || password.text.length >= (root.security === "wep" ? 5 : 8)) && (!root.enterprise || identity.text.length > 0 && (root.tls ? clientCertificate.text.length > 0 && privateKey.text.length > 0 : password.text.length > 0) && (!root.checksServer || domain.text.includes(".")))

    readonly property var securities: [
        {
            key: "wpa-psk",
            label: "Password"
        },
        {
            key: "sae",
            label: "WPA3"
        },
        {
            key: "wpa-eap",
            label: "Account"
        },
        {
            key: "open",
            label: "Open"
        }
    ]
    readonly property var methods: ["peap", "ttls", "pwd", "tls"]
    readonly property var inners: ["mschapv2", "pap", "gtc"]

    contentHeight: form.implicitHeight
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    function begin(): void {
        const first = root.hidden ? name : root.enterprise ? identity : password;
        first.input.forceActiveFocus();
    }

    function submit(): void {
        if (!root.complete || root.busy)
            return;
        const login = {
            ssid: root.hidden ? name.text : root.network.name,
            hidden: root.hidden,
            security: root.security
        };
        if (root.keyed)
            login.password = password.text;
        if (root.enterprise)
            Object.assign(login, {
                eap: root.eap,
                inner_auth: root.inner,
                identity: identity.text,
                password: password.text,
                server_domain: domain.text,
                ca_cert: authority.text,
                client_cert: clientCertificate.text,
                private_key: privateKey.text,
                private_key_password: password.text
            });
        NetworkService.login(root.network, login);
    }

    ColumnLayout {
        id: form

        width: root.width
        spacing: Theme.space.medium

        TextEntry {
            id: name

            Layout.fillWidth: true
            visible: root.hidden
            label: "Name of the network"
            onAccepted: root.submit()
        }

        RowLayout {
            Layout.fillWidth: true
            visible: root.hidden
            spacing: Theme.space.extraSmall

            Repeater {
                model: root.securities

                ChoiceButton {
                    required property var modelData

                    Layout.fillWidth: true
                    text: modelData.label
                    checked: root.hiddenSecurity === modelData.key
                    onActivated: root.hiddenSecurity = modelData.key
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            visible: root.enterprise && root.advanced
            spacing: Theme.space.extraSmall

            Repeater {
                model: root.methods

                ChoiceButton {
                    required property string modelData

                    Layout.fillWidth: true
                    text: modelData.toUpperCase()
                    checked: root.eap === modelData
                    onActivated: root.eap = modelData
                }
            }
        }

        TextEntry {
            id: identity

            Layout.fillWidth: true
            visible: root.enterprise
            label: "User name"
            onTextChanged: {
                if (!root.domainEdited)
                    domain.text = text.split("@")[1] ?? "";
            }
            onAccepted: root.submit()
        }

        TextEntry {
            id: clientCertificate

            Layout.fillWidth: true
            visible: root.tls
            label: "File of your certificate"
            onAccepted: root.submit()
        }

        TextEntry {
            id: privateKey

            Layout.fillWidth: true
            visible: root.tls
            label: "File of your private key"
            onAccepted: root.submit()
        }

        TextEntry {
            id: password

            Layout.fillWidth: true
            visible: root.keyed || root.enterprise
            label: root.tls ? "Password of the private key" : "Password"
            secret: true
            onAccepted: root.submit()
        }

        RowLayout {
            Layout.fillWidth: true
            visible: root.enterprise && root.advanced && (root.eap === "peap" || root.eap === "ttls")
            spacing: Theme.space.extraSmall

            Repeater {
                model: root.inners

                ChoiceButton {
                    required property string modelData

                    Layout.fillWidth: true
                    text: modelData === "mschapv2" ? "MSCHAPv2" : modelData.toUpperCase()
                    checked: root.inner === modelData
                    onActivated: root.inner = modelData
                }
            }
        }

        TextEntry {
            id: domain

            Layout.fillWidth: true
            visible: root.checksServer
            label: "Name of the login server"
            input.onTextEdited: root.domainEdited = true
            onAccepted: root.submit()
        }

        TextEntry {
            id: authority

            Layout.fillWidth: true
            visible: root.checksServer && root.advanced
            label: "File of its certificate (optional)"
            onAccepted: root.submit()
        }

        Text {
            Layout.fillWidth: true
            visible: root.checksServer
            text: "Your password goes only to a server with this name. The help page of your school or company has the name."
            color: ShellPalette.foregroundMuted
            wrapMode: Text.Wrap
            font.family: Theme.font.plain
            font.pixelSize: Theme.font.bodySmallSize
        }

        Text {
            Layout.fillWidth: true
            visible: NetworkService.lastError.length > 0
            text: NetworkService.lastError
            textFormat: Text.PlainText
            color: Theme.palette.m3error
            wrapMode: Text.Wrap
            font.family: Theme.font.plain
            font.pixelSize: Theme.font.bodySmallSize
        }

        PromptButton {
            Layout.fillWidth: true
            visible: root.enterprise
            text: root.advanced ? "Fewer options" : "More options"
            onActivated: root.advanced = !root.advanced
        }

        PromptButton {
            Layout.fillWidth: true
            enabled: root.complete && !root.busy
            primary: true
            text: root.busy ? "Connecting..." : "Connect"
            onActivated: root.submit()
        }
    }
}
