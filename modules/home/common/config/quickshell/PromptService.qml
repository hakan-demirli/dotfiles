pragma Singleton

import QtQuick
import Quickshell

// The one question that is on the screen, from polkit or from desktop-agent.
Singleton {
    id: root

    readonly property var flow: PolkitService.pending(PolkitService.flow) ? PolkitService.flow : null
    readonly property var question: root.flow === null ? AgentService.prompts[0] ?? null : null
    readonly property bool active: root.flow !== null || root.question !== null
    // The same window shows the next question, which starts with empty fields.
    readonly property string key: root.flow !== null ? `polkit ${root.flow.cookie}` : root.question !== null ? `agent ${root.question.id}` : ""

    readonly property string icon: root.flow !== null ? "\ue9e0" : root.question?.source === "bluetooth" ? "\ue1a7" : root.question?.source === "disk" ? "\ue897" : "\ue63e"
    readonly property string title: root.flow !== null ? "Administrator rights" : root.question?.title ?? ""
    readonly property string message: root.flow !== null ? root.flow.message : root.question?.message ?? ""
    readonly property string note: root.flow?.supplementaryMessage ?? ""
    readonly property bool failed: root.flow !== null && (root.flow.failed || root.flow.supplementaryIsError)
    readonly property string code: root.question?.code ?? ""
    readonly property string accept: root.flow !== null ? "Allow" : root.question?.accept ?? ""
    readonly property var fields: {
        if (root.flow === null)
            return root.question?.fields ?? [];
        if (!root.flow.isResponseRequired)
            return [];
        return [
            {
                name: "response",
                label: root.flow.inputPrompt.replace(/:\s*$/, "") || "Password",
                secret: !root.flow.responseVisible,
                value: ""
            }
        ];
    }
    // A fingerprint needs no button.
    readonly property bool acceptable: root.flow === null || root.flow.isResponseRequired

    function submit(values: var): void {
        if (root.flow !== null)
            root.flow.submit(values.response ?? "");
        else if (root.question !== null)
            AgentService.answer(root.question.id, values);
    }

    function cancel(): void {
        if (root.flow !== null)
            PolkitService.cancel();
        else if (root.question !== null)
            AgentService.cancel(root.question.id);
    }

    Connections {
        target: AgentService

        function onLocked() {
            PolkitService.cancel();
        }
    }
}
