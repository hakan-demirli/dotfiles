pragma Singleton

import Quickshell

// The menu that is open, and the menus that led to it.
Singleton {
    id: root

    property string menu: ""
    property var trail: []
    readonly property bool nested: root.trail.length > 0
    // The home screen of a console opens a menu without the control center,
    // which has all the other menus.
    readonly property bool hasUp: root.nested || SystemActions.consoleShell && root.menu !== "control"

    function open(menu: string): void {
        root.trail = [];
        root.menu = menu;
    }

    // Opens a menu from the menu that is open, which stays one step back.
    function follow(menu: string): void {
        root.trail = [...root.trail, root.menu];
        root.menu = menu;
    }

    // Goes to the menu that led here, or closes a menu that no menu led to.
    function back(): void {
        const menu = root.trail[root.trail.length - 1] ?? "";
        root.trail = root.trail.slice(0, -1);
        root.menu = menu;
    }

    function up(): void {
        if (root.nested)
            root.back();
        else
            root.open("control");
    }

    function close(): void {
        root.open("");
    }
}
