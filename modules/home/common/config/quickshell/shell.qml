import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

ShellRoot {
    id: shell

    readonly property string activeMenu: MenuTrail.menu
    property bool barVisible: true
    property bool navigating: false
    property int menuInput: MenuFocus.Input.Pointer

    function toggleMenu(menu) {
        menuInput = MenuFocus.Input.Pointer;
        MenuTrail.open(activeMenu === menu ? "" : menu);
    }

    function navigate(menu, input) {
        if (activeMenu.length > 0) {
            MenuTrail.close();
            return;
        }
        navigating = true;
        menuInput = input;
        MenuTrail.open(menu);
    }

    onActiveMenuChanged: {
        if (activeMenu.length === 0) {
            navigating = false;
            menuInput = MenuFocus.Input.Pointer;
        }
    }

    PanelWindow {
        id: panel

        property int thickness: Theme.metrics.barThickness

        property int armLength: thickness * 4

        readonly property bool fullscreenActive: {
            const toplevel = ToplevelManager.activeToplevel;
            return toplevel !== null && toplevel.fullscreen && toplevel.screens.some(screen => screen.name === panel.screen.name);
        }

        screen: Quickshell.screens[0]
        visible: shell.barVisible && !fullscreenActive && !SystemActions.consoleShell

        anchors.bottom: true
        anchors.right: true

        implicitWidth: armLength
        implicitHeight: armLength

        color: "transparent"

        aboveWindows: true
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "quickshell-bar"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        mask: Region {
            Region {
                x: panel.armLength - panel.thickness
                y: 0
                width: panel.thickness
                height: panel.armLength
            }

            Region {
                x: 0
                y: panel.armLength - panel.thickness
                width: panel.armLength
                height: panel.thickness
            }
        }

        CornerBar {
            anchors.fill: parent
            thickness: panel.thickness
            armLength: panel.armLength
            onMenuRequested: menu => shell.toggleMenu(menu)
        }
    }

    PanelWindow {
        id: menuWindow

        screen: panel.screen
        visible: shell.activeMenu.length > 0
        anchors.top: true
        anchors.bottom: true
        anchors.right: true
        margins.top: Theme.space.small
        margins.bottom: (SystemActions.consoleShell ? 0 : panel.thickness) + Theme.space.small
        margins.right: (SystemActions.consoleShell ? 0 : panel.thickness) + Theme.space.small
        implicitWidth: menuSurface.implicitWidth
        color: "transparent"

        mask: Region {
            item: menuSurface
        }

        aboveWindows: true
        exclusionMode: ExclusionMode.Ignore
        focusable: true
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "quickshell-menu"
        WlrLayershell.keyboardFocus: shell.navigating ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.OnDemand

        onVisibleChanged: {
            if (!visible)
                MenuTrail.close();
        }

        onBackingWindowVisibleChanged: {
            if (!backingWindowVisible)
                SystemActions.runQueuedRecording();
        }

        MenuSurface {
            id: menuSurface

            anchors.right: parent.right
            anchors.bottom: parent.bottom
            width: implicitWidth
            height: Math.min(implicitHeight, parent.height)
            menu: shell.activeMenu
            input: shell.menuInput
            onRequestClose: MenuTrail.close()
            onRequestMenu: menu => MenuTrail.follow(menu)
            onRequestInput: input => shell.menuInput = input
        }
    }

    Binding {
        target: SystemActions
        property: "polling"
        value: menuWindow.visible
    }

    Process {
        command: ["input-profile", "hold", "navigate"]
        running: SystemActions.inputProfilesInstalled && !LockService.locked && (shell.navigating && menuWindow.visible || SystemActions.consoleShell && Launcher.navigation)
    }

    // A console has a home screen in place of a desktop.
    LazyLoader {
        active: SystemActions.consoleShell

        ConsoleShell {
            screen: panel.screen
            menuVisible: menuWindow.visible
            onMenuRequested: (menu, input) => shell.navigate(menu, input)
        }
    }

    PanelWindow {
        id: dismissWindow

        screen: panel.screen
        visible: menuWindow.visible

        anchors.top: true
        anchors.bottom: true
        anchors.left: true
        anchors.right: true

        color: "transparent"

        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.namespace: "quickshell-menu-dismiss"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
            onPressed: MenuTrail.close()
        }
    }

    PanelWindow {
        id: keyboardWindow

        readonly property bool floating: !KeyboardService.docked

        screen: panel.screen
        visible: KeyboardService.active

        anchors.top: keyboardWindow.floating
        anchors.bottom: true
        anchors.left: keyboardWindow.floating
        anchors.right: keyboardWindow.floating
        margins.bottom: keyboardWindow.floating ? 0 : Theme.space.small

        implicitWidth: keyboardPanel.width
        implicitHeight: keyboardPanel.height

        color: "transparent"

        aboveWindows: true
        exclusionMode: keyboardWindow.floating ? ExclusionMode.Ignore : ExclusionMode.Normal
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "quickshell-keyboard"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        mask: Region {
            item: keyboardPanel
        }

        KeyboardPanel {
            id: keyboardPanel

            fieldWidth: keyboardWindow.screen.width
            fieldHeight: keyboardWindow.screen.height
            width: Math.min(keyboardWindow.screen.width - Theme.space.small * 2, keyboardPanel.implicitWidth)
            height: keyboardPanel.implicitHeight
            x: keyboardWindow.floating ? KeyboardService.positionX : 0
            y: keyboardWindow.floating ? KeyboardService.positionY : 0
            onRequestClose: KeyboardService.close()
        }
    }

    PanelWindow {
        id: deadlineWindow

        screen: panel.screen
        visible: DeadlineService.timelineVisible && panel.visible

        anchors.bottom: true
        anchors.left: true
        anchors.right: true
        margins.bottom: Theme.space.extraSmall
        margins.left: Theme.space.small
        margins.right: Theme.space.small + panel.armLength

        implicitHeight: timeline.implicitHeight

        color: "transparent"

        mask: Region {}

        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.namespace: "quickshell-deadlines"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        DeadlineTimeline {
            id: timeline

            anchors.fill: parent
        }
    }

    PanelWindow {
        id: toastWindow

        screen: panel.screen
        visible: NotificationService.popups.length > 0

        anchors.top: true
        anchors.right: true
        margins.top: Theme.space.small
        margins.right: Theme.space.small

        implicitWidth: toasts.implicitWidth
        implicitHeight: toastWindow.screen.height - Theme.space.small

        color: "transparent"

        mask: Region {
            item: toasts
        }

        aboveWindows: true
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "quickshell-notifications"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        NotificationToasts {
            id: toasts

            anchors.top: parent.top
            anchors.right: parent.right
            width: implicitWidth
            height: implicitHeight
            onRequestPanel: MenuTrail.open("notifications")
        }
    }

    PanelWindow {
        id: promptWindow

        screen: panel.screen
        visible: PromptService.active

        anchors.top: true
        anchors.bottom: true
        anchors.left: true
        anchors.right: true

        color: Qt.alpha(Theme.palette.m3scrim, Theme.opacity.muted)

        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "quickshell-prompt"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

        // A console has no keyboard, and a question can need one.
        onVisibleChanged: {
            if (!SystemActions.consoleShell)
                return;
            if (!visible)
                KeyboardService.close();
            else if (PromptService.fields.length > 0)
                KeyboardService.open();
        }

        LazyLoader {
            active: promptWindow.visible

            PromptCard {
                parent: promptWindow.contentItem
                anchors.centerIn: parent
            }
        }
    }

    Binding {
        target: LevelService
        property: "menu"
        value: shell.activeMenu
    }

    PanelWindow {
        screen: panel.screen
        // The window stays for the time that the popup fades out.
        visible: LevelService.active || levelPopup.opacity > 0

        anchors.bottom: true
        margins.bottom: Theme.space.extraExtraLarge

        implicitWidth: levelPopup.implicitWidth
        implicitHeight: levelPopup.implicitHeight

        color: "transparent"

        mask: Region {}

        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "quickshell-level"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        LevelPopup {
            id: levelPopup

            anchors.fill: parent
            opacity: LevelService.active ? 1 : 0

            Behavior on opacity {
                NumberAnimation {
                    duration: Theme.duration.short3
                    easing.type: Easing.OutCubic
                }
            }
        }
    }

    IpcHandler {
        target: "shell"

        function menu(name: string): void {
            shell.toggleMenu(name);
        }

        function navigate(name: string): void {
            shell.navigate(name, MenuFocus.Input.Directional);
        }

        function close(): void {
            MenuTrail.close();
        }

        function toggleBarVisibility(): void {
            shell.barVisible = !shell.barVisible;
            if (!shell.barVisible)
                MenuTrail.close();
        }
    }

    IpcHandler {
        target: "deadlines"

        function toggle(): void {
            DeadlineService.toggleTimeline();
        }

        function refresh(): void {
            DeadlineService.refresh();
        }

        function next(): string {
            return DeadlineService.summary;
        }
    }

    IpcHandler {
        target: "osk"

        function toggle(): void {
            KeyboardService.toggle();
        }

        function open(): void {
            KeyboardService.open();
        }

        function close(): void {
            KeyboardService.close();
        }
    }

    IpcHandler {
        target: "notifications"

        function toggle(): void {
            shell.toggleMenu("notifications");
        }

        function clear(): void {
            NotificationService.clear();
        }

        function toggleDoNotDisturb(): void {
            NotificationService.toggleDoNotDisturb();
        }

        function count(): int {
            return NotificationService.count;
        }

        function doNotDisturb(): bool {
            return NotificationService.doNotDisturb;
        }
    }
}
