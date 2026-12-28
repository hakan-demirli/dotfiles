pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Networking

Singleton {
    id: root

    enum Link {
        Down,
        Wired,
        Wireless
    }

    enum Band {
        Unknown,
        TwoPointFour,
        Five,
        Six
    }

    property bool scanning: false
    property string lastError: ""
    property WifiNetwork connectingNetwork: null
    readonly property bool connecting: connectingNetwork !== null || AgentService.connecting.length > 0

    readonly property var devices: Networking.devices.values
    readonly property var wiredDevice: pickDevice(DeviceType.Wired)
    readonly property var wirelessDevice: pickDevice(DeviceType.Wifi)
    readonly property bool wifiEnabled: Networking.wifiEnabled
    readonly property bool wiredConnected: wiredDevice !== null && wiredDevice.connected
    readonly property bool wifiAvailable: wifiEnabled && Networking.wifiHardwareEnabled && wirelessDevice !== null && wirelessDevice.nmManaged
    readonly property bool activating: devices.some(device => device.state === ConnectionState.Connecting)
    readonly property var networks: wirelessDevice ? sortNetworks(wirelessDevice.networks.values) : []
    readonly property var activeNetwork: networks.find(network => network.connected) || null
    readonly property int link: wiredConnected ? NetworkService.Link.Wired : wirelessDevice && wirelessDevice.connected ? NetworkService.Link.Wireless : NetworkService.Link.Down
    readonly property bool degraded: link !== NetworkService.Link.Down && [NetworkConnectivity.None, NetworkConnectivity.Portal, NetworkConnectivity.Limited].includes(Networking.connectivity)
    readonly property real signalLevel: link === NetworkService.Link.Wireless && activeNetwork ? Math.max(0, Math.min(1, activeNetwork.signalStrength)) : -1

    readonly property var wirelessIcons: ["\uf0b0", "\uebe4", "\uebd6", "\uebe1", "\ue1ba"]

    readonly property string connectionName: {
        switch (link) {
        case NetworkService.Link.Wired:
            return "Ethernet";
        case NetworkService.Link.Wireless:
            return activeNetwork ? activeNetwork.name : "Wi-Fi";
        default:
            return "Network";
        }
    }

    readonly property string icon: {
        switch (link) {
        case NetworkService.Link.Wired:
            return "\ueb2f";
        case NetworkService.Link.Wireless:
            return wirelessIcon(signalLevel);
        default:
            return wifiAvailable ? "\uf0ef" : "\uf1ca";
        }
    }

    readonly property string badge: degraded ? "\ue645" : ""

    readonly property string status: {
        if (activating)
            return "Connecting...";
        if (link === NetworkService.Link.Down)
            return wifiAvailable ? "Not connected" : wirelessDevice ? "Wi-Fi off" : "No network";
        switch (Networking.connectivity) {
        case NetworkConnectivity.Portal:
            return "Sign-in required";
        case NetworkConnectivity.Limited:
        case NetworkConnectivity.None:
            return "No internet access";
        default:
            return link === NetworkService.Link.Wired ? "Connected" : `Connected - ${Math.round(signalLevel * 100)}%`;
        }
    }

    function wirelessIcon(level) {
        const steps = wirelessIcons.length - 1;
        if (level < 0)
            return wirelessIcons[steps];
        return wirelessIcons[Math.max(0, Math.min(steps, Math.ceil(level * steps)))];
    }

    function pickDevice(type) {
        const matches = devices.filter(device => device.type === type);
        return matches.find(device => device.connected) || matches.find(device => device.state === ConnectionState.Connecting) || matches[0] || null;
    }

    function sortNetworks(values) {
        return Array.from(values).sort((a, b) => {
            if (a.connected !== b.connected)
                return a.connected ? -1 : 1;
            if (a.stateChanging !== b.stateChanging)
                return a.stateChanging ? -1 : 1;
            if (a.known !== b.known)
                return a.known ? -1 : 1;
            return b.signalStrength - a.signalStrength;
        });
    }

    function isOpen(network) {
        return [WifiSecurityType.Open, WifiSecurityType.Owe].includes(network.security);
    }

    function usesPassword(network) {
        return [WifiSecurityType.WpaPsk, WifiSecurityType.Wpa2Psk, WifiSecurityType.Sae].includes(network.security);
    }

    function requiresLogin(network) {
        return !network.known && !isOpen(network);
    }

    // The names that desktop-agent has for the security of a network.
    function securityKey(security) {
        switch (security) {
        case WifiSecurityType.Open:
            return "open";
        case WifiSecurityType.Owe:
            return "owe";
        case WifiSecurityType.StaticWep:
            return "wep";
        case WifiSecurityType.WpaPsk:
        case WifiSecurityType.Wpa2Psk:
            return "wpa-psk";
        case WifiSecurityType.Sae:
            return "sae";
        case WifiSecurityType.WpaEap:
        case WifiSecurityType.Wpa2Eap:
            return "wpa-eap";
        case WifiSecurityType.Wpa3SuiteB192:
            return "wpa-eap-suite-b-192";
        default:
            return "";
        }
    }

    function shareable(network) {
        return network.known && (usesPassword(network) || isOpen(network));
    }

    function securityName(security) {
        switch (security) {
        case WifiSecurityType.Open:
            return "Open";
        case WifiSecurityType.Owe:
            return "Enhanced Open";
        case WifiSecurityType.StaticWep:
        case WifiSecurityType.DynamicWep:
            return "WEP";
        case WifiSecurityType.Leap:
            return "LEAP";
        case WifiSecurityType.WpaPsk:
            return "WPA Personal";
        case WifiSecurityType.WpaEap:
            return "WPA Enterprise";
        case WifiSecurityType.Wpa2Psk:
            return "WPA2 Personal";
        case WifiSecurityType.Wpa2Eap:
            return "WPA2 Enterprise";
        case WifiSecurityType.Sae:
            return "WPA3 Personal";
        case WifiSecurityType.Wpa3SuiteB192:
            return "WPA3 Enterprise 192-bit";
        default:
            return "Unknown";
        }
    }

    function bandOf(frequency) {
        if (frequency >= 2400 && frequency < 2500)
            return NetworkService.Band.TwoPointFour;
        if (frequency >= 4900 && frequency < 5925)
            return NetworkService.Band.Five;
        if (frequency >= 5925 && frequency < 7125)
            return NetworkService.Band.Six;
        return NetworkService.Band.Unknown;
    }

    function bandName(band) {
        switch (band) {
        case NetworkService.Band.TwoPointFour:
            return "2.4 GHz";
        case NetworkService.Band.Five:
            return "5 GHz";
        case NetworkService.Band.Six:
            return "6 GHz";
        default:
            return "Unknown";
        }
    }

    function failureText(reason) {
        switch (reason) {
        case ConnectionFailReason.NoSecrets:
            return "Wrong or missing password";
        case ConnectionFailReason.WifiAuthTimeout:
            return "Authentication timed out";
        case ConnectionFailReason.WifiNetworkLost:
            return "Network out of range";
        default:
            return "Could not connect";
        }
    }

    function setWifi(enabled) {
        Networking.wifiEnabled = enabled;
    }

    function connectNetwork(network) {
        lastError = "";
        connectingNetwork = network;
        network.connect();
    }

    // Quickshell makes a profile only for a password, and desktop-agent makes
    // it for each kind of login.
    function login(network, request) {
        lastError = "";
        connectingNetwork = network;
        AgentService.connectNetwork(Object.assign({
            interface: wirelessDevice.name
        }, request));
    }

    function disconnectNetwork(network) {
        network.disconnect();
    }

    function forgetNetwork(network) {
        lastError = "";
        network.forget();
    }

    Connections {
        target: root.connectingNetwork

        function onConnectionFailed(reason) {
            root.lastError = root.failureText(reason);
            root.connectingNetwork = null;
        }

        function onConnectedChanged() {
            if (root.connectingNetwork.connected)
                root.connectingNetwork = null;
        }
    }

    Connections {
        target: AgentService

        function onConnectionFinished(ssid, error) {
            root.lastError = error;
            root.connectingNetwork = null;
        }
    }

    Binding {
        target: root.wirelessDevice
        property: "scannerEnabled"
        value: root.scanning
        when: root.wirelessDevice !== null
    }
}
