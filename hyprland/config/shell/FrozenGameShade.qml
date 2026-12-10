import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

Scope {
    id: root
    required property var shell
    property var frozenOutputs: []

    Process {
        command: [root.shell.backend, "shell", "frozen-games-watch"]
        running: !root.shell.fixture
        stdout: SplitParser {
            onRead: line => {
                try {
                    const parsed = JSON.parse(line);
                    if (Array.isArray(parsed.outputs)) root.frozenOutputs = parsed.outputs;
                } catch (e) {}
            }
        }
        onExited: (code, status) => { root.frozenOutputs = []; }
    }

    Variants {
        model: Quickshell.screens
        PanelWindow {
            required property var modelData
            screen: modelData
            visible: root.frozenOutputs.includes(modelData.name)
            anchors { top: true; bottom: true; left: true; right: true }
            exclusionMode: ExclusionMode.Ignore
            color: "#0b0d0e26"
            mask: Region {}
            WlrLayershell.namespace: "dotfiles-frozen-game"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        }
    }
}
