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
        return text ? `${root.label(item)}\n${text}` : root.label(item);
    }

    // Some apps have only a menu, and for these a click opens it.
    function opensMenu(item: SystemTrayItem): bool {
        return item.onlyMenu && item.hasMenu;
    }
}
