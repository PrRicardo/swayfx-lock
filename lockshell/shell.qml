// depthlock lockshell — custom session-lock daemon (the qylock technique).
//
// One quickshell daemon speaking ext-session-lock-v1. Layer sandwich per
// output: normal wallpaper (crisp) -> giant clock -> subject cutout -> auth
// bar. Auth runs Noctalia's PAM helper with the password passed through the
// environment (never argv, so `ps` can't see it).
//
// Control: quickshell IpcHandler target "depthlock"
//   qs ipc -p ~/Documents/Coding/noctalia-depthlock/lockshell call depthlock lock
//   qs ipc -p ~/Documents/Coding/noctalia-depthlock/lockshell call depthlock status
//   (unlock is test-only — see README)

import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick

ShellRoot {
    id: root

    property bool wantLock: false
    property bool authBusy: false
    property bool authFailed: false
    property var wallMap: ({})

    IpcHandler {
        target: "depthlock"

        function lock() {
            root.wantLock = true;
            return "locking";
        }

        function unlock() {
            root.wantLock = false;
            return "unlocked (test-only path, see README)";
        }

        function status() {
            return root.wantLock ? "locked" : "unlocked";
        }
    }

    // per-connector wallpaper map, refreshed at start and on every lock
    Process {
        id: wallMapProc
        command: ["cat", "/home/ricardo/.local/share/depthlock/walls.json"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.wallMap = JSON.parse(text);
                } catch (e) {
                    root.wallMap = {};
                }
            }
        }
    }

    onWantLockChanged: if (wantLock)
        wallMapProc.running = true
    Component.onCompleted: wallMapProc.running = true

    // shared auth: one attempt at a time; every surface delegates here
    function submitPassword(pw) {
        if (root.authBusy || pw.length === 0)
            return;
        root.authBusy = true;
        root.authFailed = false;
        pamProc.environment = ["DEPTHLOCK_PW=" + pw];
        pamProc.running = true;
    }

    Process {
        id: pamProc
        command: ["sh", "-c", "printf '%s\\n' \"$DEPTHLOCK_PW\" | /usr/lib/noctalia/noctalia-pam-helper"]
        stdout: StdioCollector {}
        stderr: StdioCollector {}

        onExited: {
            root.authBusy = false;
            if (exitCode === 0) {
                root.wantLock = false;
            } else {
                root.authFailed = true;
            }
        }
    }

    WlSessionLock {
        locked: root.wantLock

        LockSurface {
            lockRoot: root
        }
    }
}
