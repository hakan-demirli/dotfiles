pragma Singleton

import Quickshell
import Quickshell.Services.SystemTray

Singleton {
    id: root

    // The apps that have something to show. A passive item asks to stay hidden.
    readonly property var items: SystemTray.items.values.filter(item => item.status !== Status.Passive)
    readonly property bool attention: root.items.some(item => item.status === Status.NeedsAttention)
    property SystemTrayItem selected: null

    function label(item: SystemTrayItem): string {
        return item.title || item.tooltipTitle || item.id || "Unknown app";
    }

    function detail(item: SystemTrayItem): string {
        const text = item.tooltipTitle && item.tooltipTitle !== root.label(item) ? item.tooltipTitle : item.tooltipDescription;
        return text.split("\n")[0];
    }

    // Some apps have only a menu, and for these a click opens it.
    function opensMenu(item: SystemTrayItem): bool {
        return item.onlyMenu && item.hasMenu;
    }

    // What an app says about itself, which is all that identifies it.
    function identity(item: SystemTrayItem): var {
        return {
            id: item.id,
            title: item.title,
            tooltip: item.tooltipTitle
        };
    }

    // Two apps that look the same cannot be told apart, and the desktop of Wine
    // owns the icons of its apps. These apps close from their own menus.
    function closable(item: SystemTrayItem): bool {
        const identity = JSON.stringify(root.identity(item));
        return !item.id.startsWith("wine-") && SystemTray.items.values.filter(other => JSON.stringify(root.identity(other)) === identity).length === 1;
    }

    function quit(item: SystemTrayItem): void {
        AgentService.quitApp(root.identity(item));
    }

    // An app of Wine keeps its menu to itself and draws it when it is asked.
    function drawMenu(item: SystemTrayItem, x: int, y: int): void {
        AgentService.openTrayMenu(root.identity(item), x, y);
    }
}
