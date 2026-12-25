import QtQuick
import Quickshell

// Compositor questions. A client disconnects once it has its answer, or when
// Hyprland withdraws the question because the application responds again.
Scope {
    id: root
    property var requests: []
    property var data: ({title: "", body: "", unresponsiveApp: "", buttons: [], dismissAnswer: ""})
    property bool pending: false
    function present() {
        data = requests[0].dialog;
        pending = true;
    }
    function answer(text) { if (pending) endpoint.reply(requests[0].client, {answer: text}); }
    function cancel() { answer(data.dismissAnswer); }
    CaptureEndpoint {
        id: endpoint
        endpoint: "dotfiles-dialog-shell.sock"
        onRequest: (message, sender) => {
            root.requests = root.requests.concat({client: sender, dialog: message});
            reply(sender, {accepted: true});
            if (!root.pending && !collapse.running) root.present();
        }
        onDisconnected: client => {
            const presented = root.pending && root.requests[0].client === client;
            root.requests = root.requests.filter(request => request.client !== client);
            if (!presented) return;
            root.pending = false;
            collapse.start();
        }
    }
    Timer { id: collapse; interval: 230; onTriggered: { if (root.requests.length > 0) root.present(); } }
}
