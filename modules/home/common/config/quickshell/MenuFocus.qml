import QtQuick

Item {
    id: root

    // A pointer acts on an item directly, so only a directional input shows the focus.
    enum Input {
        Pointer,
        Directional
    }

    property Item scope: null
    property int input: MenuFocus.Input.Pointer
    property Item lastTarget: null
    // The header has the focus only until the menu has something in it.
    property bool provisional: false

    signal requestInput(int input)

    function isInside(item, ancestor) {
        for (let parent = item; parent; parent = parent.parent) {
            if (parent === ancestor)
                return true;
        }
        return false;
    }

    function isHeader(item) {
        for (let parent = item; parent && parent !== root.scope; parent = parent.parent) {
            if (parent as MenuHeader)
                return true;
        }
        return false;
    }

    function isTextEntry(item) {
        return !!item && ((item as TextInput) !== null || (item as TextEdit) !== null) && item.visible && item.enabled;
    }

    function targets() {
        const found = [];
        const seen = new Set();
        let item = root.scope ? root.scope.nextItemInFocusChain(true) : null;
        while (item && !seen.has(item)) {
            seen.add(item);
            if (item.visible && item.enabled && root.isInside(item, root.scope))
                found.push(item);
            item = item.nextItemInFocusChain(true);
        }
        return found;
    }

    function firstTarget(found) {
        return found.find(target => !root.isHeader(target)) ?? found[0] ?? null;
    }

    function reveal(item) {
        for (let parent = item.parent; parent && parent !== root.scope; parent = parent.parent) {
            const view = parent as Flickable;
            if (!view)
                continue;
            const area = item.mapToItem(view.contentItem, 0, 0, item.width, item.height);
            const top = Math.min(area.y, Math.max(view.contentY, area.y + area.height - view.height));
            view.contentY = Math.max(view.originY, Math.min(top, view.originY + view.contentHeight - view.height));
        }
    }

    function focusTarget(item) {
        if (!item)
            return;
        root.lastTarget = item;
        item.forceActiveFocus(Qt.TabFocusReason);
        root.reveal(item);
    }

    function settle() {
        if (!root.scope)
            return;
        const found = root.targets();
        const current = root.Window.activeFocusItem;
        const first = root.firstTarget(found);
        const filled = root.provisional && first !== null && !root.isHeader(first);
        if (found.includes(current) && !filled) {
            root.lastTarget = current;
            return;
        }
        if (root.isTextEntry(current))
            return;
        if (root.input !== MenuFocus.Input.Directional)
            return;
        if (!root.Window.active && root.lastTarget)
            return;
        root.provisional = first !== null && root.isHeader(first);
        root.focusTarget(found.includes(root.lastTarget) && !filled ? root.lastTarget : first);
    }

    function point() {
        root.provisional = false;
        root.requestInput(MenuFocus.Input.Pointer);
        const current = root.Window.activeFocusItem;
        if (root.scope && !root.isTextEntry(current) && root.targets().includes(current))
            root.scope.forceActiveFocus();
    }

    function move(dx, dy) {
        root.provisional = false;
        root.requestInput(MenuFocus.Input.Directional);
        const found = root.targets();
        const current = root.Window.activeFocusItem;
        if (!found.includes(current) && !root.isTextEntry(current)) {
            root.focusTarget(found.includes(root.lastTarget) ? root.lastTarget : root.firstTarget(found));
            return;
        }
        const horizontal = dx !== 0;
        const direction = horizontal ? dx : dy;
        const from = current.mapToItem(root.scope, 0, 0, current.width, current.height);
        const fromStart = horizontal ? from.x : from.y;
        const fromEnd = fromStart + (horizontal ? from.width : from.height);
        const crossFrom = horizontal ? from.y : from.x;
        const crossFromEnd = crossFrom + (horizontal ? from.height : from.width);
        let best = null;
        let bestScore = Infinity;
        for (const target of found) {
            const to = target.mapToItem(root.scope, 0, 0, target.width, target.height);
            const toStart = horizontal ? to.x : to.y;
            const toEnd = toStart + (horizontal ? to.width : to.height);
            if ((toStart + toEnd - fromStart - fromEnd) * direction <= 0)
                continue;
            const crossTo = horizontal ? to.y : to.x;
            const crossToEnd = crossTo + (horizontal ? to.height : to.width);
            if (horizontal && (crossToEnd <= crossFrom || crossTo >= crossFromEnd))
                continue;
            const major = Math.max(0, direction > 0 ? toStart - fromEnd : fromStart - toEnd);
            const minor = (crossTo + crossToEnd - crossFrom - crossFromEnd) / 2;
            const score = 13 * major * major + minor * minor;
            if (score < bestScore) {
                best = target;
                bestScore = score;
            }
        }
        root.focusTarget(best);
    }

    width: 0
    height: 0

    onScopeChanged: Qt.callLater(root.settle)
    onInputChanged: Qt.callLater(root.settle)
    Window.onActiveFocusItemChanged: Qt.callLater(root.settle)
    Window.onActiveChanged: Qt.callLater(root.settle)

    Connections {
        target: root.Window.activeFocusItem

        function onVisibleChanged() {
            Qt.callLater(root.settle);
        }

        function onEnabledChanged() {
            Qt.callLater(root.settle);
        }
    }

    Connections {
        target: root.scope

        function onImplicitHeightChanged() {
            Qt.callLater(root.settle);
        }
    }
}
