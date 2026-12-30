pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Clipboard history: what's copied, text and images, goes to cliphist (on
// disk, in ~/.cache/cliphist) for the clipboard panel. It's off until you
// turn it on, in the panel or in the Customizer (Opening), since that
// includes whatever you copy. The shell starts this singleton once, not once
// per screen or per opened panel.
Singleton {
    id: root

    readonly property bool historyEnabled: settings.historyEnabled
    property bool started: false
    readonly property bool collecting: started && historyEnabled
    readonly property bool textRunning: textWatch.running
    readonly property bool imageRunning: imageWatch.running

    // Pass clipboard bytes directly from wl-paste to cliphist. Do not
    // record data marked sensitive, empty selections, or unknown states.
    // Not all applications label passwords or tokens as sensitive.
    readonly property string storeCommand: 'umask 077; if [ "$CLIPBOARD_STATE" = data ]; then exec /usr/bin/cliphist store; fi; exit 0'

    function start() {
        root.started = true;
    }

    function setEnabled(on) {
        if (settings.historyEnabled !== !!on) {
            settings.historyEnabled = !!on;
            preferencesFile.writeAdapter();
        }
    }

    // Clears the history and the panel's files of it, here rather than in the
    // panel, which may close meanwhile. If it couldn't, scripts/clipboard says
    // so in a notification, and `cleared` is false.
    signal wiped(bool cleared)

    function wipe() {
        if (!wipeProcess.running)
            wipeProcess.running = true;
    }

    Process {
        id: wipeProcess
        command: [Quickshell.shellPath("scripts/clipboard"), "wipe"]
        // (100: only some previews are left)
        onExited: (code, status) => root.wiped(status === 0 && (code === 0 || code === 100))
    }

    onCollectingChanged: {
        if (root.collecting) {
            textWatch.running = true;
            imageWatch.running = true;
        } else {
            textRetry.stop();
            imageRetry.stop();
            textWatch.running = false;
            imageWatch.running = false;
        }
    }

    // Non-detached children are stopped with Quickshell. Retry unexpected
    // exits with a delay, not a tight loop.
    Process {
        id: textWatch
        command: ["/usr/bin/wl-paste", "--type", "text", "--watch", "/bin/sh", "-c", root.storeCommand]
        onExited: if (root.collecting) textRetry.restart()
    }

    Process {
        id: imageWatch
        command: ["/usr/bin/wl-paste", "--type", "image", "--watch", "/bin/sh", "-c", root.storeCommand]
        onExited: if (root.collecting) imageRetry.restart()
    }

    Timer {
        id: textRetry
        interval: 5000
        onTriggered: if (root.collecting && !textWatch.running) textWatch.running = true
    }

    Timer {
        id: imageRetry
        interval: 5000
        onTriggered: if (root.collecting && !imageWatch.running) imageWatch.running = true
    }

    FileView {
        id: preferencesFile
        path: Quickshell.env("HOME") + "/.config/quickshell/clipboardhistory.json"
        blockLoading: true
        printErrors: false

        adapter: JsonAdapter {
            id: settings
            property bool historyEnabled: false
        }
    }
}
