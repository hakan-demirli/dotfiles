pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.Polkit

// Asks for the password when an app wants to do the work of an administrator.
Singleton {
    id: root

    readonly property AuthFlow flow: agent.flow
    property AuthFlow current: null

    function pending(flow: AuthFlow): bool {
        return flow !== null && !flow.isCompleted && !flow.isCancelled;
    }

    function cancel(): void {
        if (root.pending(root.flow))
            root.flow.cancelAuthenticationRequest();
    }

    // The agent shows only its newest request, and an older one would wait
    // for an answer that nobody can give.
    onFlowChanged: {
        const older = root.current;
        root.current = root.flow;
        if (older !== root.flow && root.pending(older))
            older.cancelAuthenticationRequest();
    }

    PolkitAgent {
        id: agent

        path: "/org/desktopagent/polkit"
    }
}
