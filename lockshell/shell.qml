// depthlock lockshell — custom session-lock daemon (the qylock technique).
//
// One quickshell daemon speaking ext-session-lock-v1. Layer sandwich per
// output: normal wallpaper (crisp) -> giant clock -> subject cutout -> auth
// bar. Auth runs Noctalia's PAM helper with the password passed through the
// environment (never argv, so `ps` can't see it).
//
// Recovery (the 2026-12-20 lockout lessons):
// - A runtime-dir flag (/run/user/$UID/depthlock.locked, cleared on
//   logout/reboot) records "locked". On daemon restart the flag re-acquires
//   the lock WITH a working password field — a crashed daemon can never
//   leave the session red-locked without a way back in.
// - logind's Unlock signal is honored: `loginctl unlock-session <id>`
//   releases our lock, like Noctalia does. Always pass an explicit session
//   id — the no-ID form signals ALL sessions.
//
// Control: quickshell IpcHandler target "depthlock"
//   qs ipc -p ~/Documents/Coding/swayfx-lock/lockshell call depthlock lock
//   qs ipc -p ~/Documents/Coding/swayfx-lock/lockshell call depthlock status
// Break-glass: loginctl unlock-session <session-id>

import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick

ShellRoot {
    id: root

    readonly property string flagFile: (Quickshell.env("XDG_RUNTIME_DIR") || "/run/user/1000") + "/depthlock.locked"
    property bool wantLock: false
    property real reveal: 0 // 0..1 content fade level, animated per surface
    property bool authBusy: false
    property bool authFailed: false
    // one root-owned clock, bound by every surface: the heartbeat below
    // (plus the PrepareForSleep snap in logindWatch) keeps it current even
    // while the session is locked.
    property date clockNow: new Date()
    property var wallMap: ({})
    // clock position, shared by ALL outputs: each value is a fraction of
    // that output's AVAILABLE movement space (screen minus clock plate),
    // so 0/1 = edge-to-edge consistently on every monitor.
    property var placement: ({ xf: 0.66, yf: 0.16 })

    // fade out, then release the session lock once the animation is done
    function beginRelease() {
        log("release requested — fading out");
        root.reveal = 0;
        releaseTimer.restart();
    }

    Timer {
        id: revealTimer
        interval: 150
        onTriggered: root.reveal = 1
    }

    Timer {
        id: releaseTimer
        interval: 420
        onTriggered: {
            root.wantLock = false;
            flagClear.running = true;
            log("session released");
        }
    }

    // the single clock tick — replaces the per-surface Timer in
    // LockSurface (frozen per-surface state was stale after sleep/resume).
    // NOTE: on this system a plain QML Timer goes silent once a session
    // lock is active (the quickshell event loop stops servicing timers
    // until an fd event arrives and never recovers), so the clock is
    // driven by a heartbeat process instead — pipe reads are fd events
    // the loop keeps servicing, including while locked. This also makes
    // the clock self-correcting after sleep/resume (first line within
    // ~1 s of waking).
    Process {
        id: heartbeat
        running: true
        command: ["sh", "-c", "while :; do date +%s; sleep 1; done"]
        stdout: SplitParser {
            onRead: root.clockNow = new Date()
        }
    }

    // clock placement, steered on the lock screen, persisted on correct login
    function setClockPos(xf, yf) {
        root.placement = {
            xf: Math.max(0, Math.min(1, xf)),
            yf: Math.max(0, Math.min(1, yf))
        };
    }

    Process {
        id: placementProc
        command: ["cat", "/home/ricardo/.config/depthlock/placement.json"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const j = JSON.parse(text);
                    if (typeof j.xf === "number") {
                        root.placement = { xf: j.xf, yf: j.yf };
                    } else {
                        // migrate the old per-connector pixel map (2560x1440)
                        for (const k in j)
                            if (Array.isArray(j[k])) {
                                root.placement = { xf: j[k][0] / 2560, yf: j[k][1] / 1440 };
                                break;
                            }
                    }
                } catch (e) {
                    root.placement = { xf: 0.66, yf: 0.16 };
                }
            }
        }
    }

    Process {
        id: cfgWrite
        // never clobber the file with an empty frame (write race guard)
        command: ["sh", "-c", "test -n \"$DEPTHLOCK_CFG\" && mkdir -p \"$HOME/.config/depthlock\" && printf %s \"$DEPTHLOCK_CFG\" > \"$HOME/.config/depthlock/placement.json\""]
    }

    function log(msg) {
        console.info("[depthlock] " + Qt.formatDateTime(new Date(), "HH:mm:ss") + " " + msg);
    }

    IpcHandler {
        target: "depthlock"

        function lock(): string {
            root.wantLock = true;
            flagSet.running = true;
            log("lock requested");
            return "locking";
        }

        function status(): string {
            return root.wantLock ? "locked" : "unlocked";
        }
    }

    // logout from the lock screen: two-step confirm (button click or Ctrl+Q
    // on any surface) — it ends the whole session, so one accidental press
    // must not do it. Clearing the flag first means an intentional logout
    // while locked does not make the NEXT session auto-lock on daemon
    // restart. swaymsg exit ends the compositor; the tty login prompt returns.
    property bool logoutArmed: false

    function requestLogout() {
        if (root.logoutArmed) {
            root.logoutArmed = false;
            logoutProc.running = true;
        } else {
            root.logoutArmed = true;
            logoutArmTimer.restart();
        }
    }

    Timer {
        id: logoutArmTimer
        interval: 3000
        onTriggered: root.logoutArmed = false
    }

    Process {
        id: logoutProc
        command: ["sh", "-c", "rm -f \"$XDG_RUNTIME_DIR/depthlock.locked\"; swaymsg exit"]
    }

    // startup: re-acquire if the flag says the session was locked when we died
    Process {
        id: flagCheck
        command: ["sh", "-c", "test -f \"$XDG_RUNTIME_DIR/depthlock.locked\" && echo LOCKED"]
        stdout: StdioCollector {
            onStreamFinished: if (text.indexOf("LOCKED") !== -1) {
                root.wantLock = true;
                log("re-acquiring lock after restart");
            }
        }
    }

    Process {
        id: flagSet
        command: ["sh", "-c", "touch \"$XDG_RUNTIME_DIR/depthlock.locked\""]
    }

    Process {
        id: flagClear
        command: ["sh", "-c", "rm -f \"$XDG_RUNTIME_DIR/depthlock.locked\""]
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

    onWantLockChanged: if (wantLock) {
        wallMapProc.running = true
        revealTimer.restart()
    }
    Component.onCompleted: {
        wallMapProc.running = true;
        flagCheck.running = true;
        placementProc.running = true;
    }

    // logind integration: `loginctl lock-session` engages, `unlock-session`
    // releases (wlogout's lock button uses the former; break-glass is the latter)
    Process {
        id: logindWatch
        running: true
        command: ["dbus-monitor", "--system",
            "type='signal',interface='org.freedesktop.login1.Session',member='Unlock'",
            "type='signal',interface='org.freedesktop.login1.Session',member='Lock'",
            "type='signal',interface='org.freedesktop.login1',member='PrepareForSleep'"]
        stdout: SplitParser {
            onRead: data => {
                if (data.indexOf("member=Unlock") !== -1 && root.wantLock) {
                    root.beginRelease();
                } else if (data.indexOf("member=Lock") !== -1 && !root.wantLock) {
                    root.wantLock = true;
                    flagSet.running = true;
                } else if (data.indexOf("member=PrepareForSleep") !== -1) {
                    // sleep/resume boundary: snap the clock to now so the
                    // surface doesn't keep showing the time we went to sleep
                    // at — the pre-sleep frame can linger on screen until
                    // the first post-wake redraw, which may not come until
                    // the first keystroke.
                    root.clockNow = new Date();
                    log("PrepareForSleep — clock snapped to now");
                }
            }
        }
    }

    // shared auth: one attempt at a time; every surface delegates here.
    // The password text is mirrored across all surfaces via pwText.
    property string pwText: ""

    function submitPassword() {
        if (root.authBusy || root.pwText.length === 0)
            return;
        root.authBusy = true;
        root.authFailed = false;
        // The raw password rides the env (never argv, so ps can't see it);
        // python builds the binary frame and pipes it to the helper — the
        // frame contains NUL bytes and cannot travel via the environment.
        // NOTE: quickshell's Process.environment takes a JS object, not a
        // "KEY=VALUE" list — the list form is silently dropped.
        pamProc.environment = ({ DEPTHLOCK_PW: root.pwText });
        pamProc.running = true;
    }

    Process {
        id: pamProc
        // The helper speaks a binary frame: u8 version(1), u32 length (LE),
        // password bytes; exit codes 0 success, 1 auth failed, 2 protocol
        // error. Python builds the frame (NUL-safe) and pipes it into the
        // helper — the pipeline exit status is the helper's.
        command: ["sh", "-c",
            "python3 -c 'import os,sys; pw=os.environ.get(\"DEPTHLOCK_PW\",\"\").encode(); sys.stdout.buffer.write(b\"\\x01\"+len(pw).to_bytes(4,\"little\")+pw)' | /usr/lib/noctalia/noctalia-pam-helper"]
        stdout: StdioCollector {}
        stderr: StdioCollector {}

        onExited: {
            root.authBusy = false;
            if (exitCode !== 0)
                log("auth failed (helper exit " + exitCode + ")");
            root.pwText = ""; // clear every surface's field
            if (exitCode === 0) {
                log("auth ok — unlocking");
                // same object-format rule as pamProc's environment
                cfgWrite.environment = ({ DEPTHLOCK_CFG: JSON.stringify({
                        xf: root.placement.xf,
                        yf: root.placement.yf
                    }) });
                cfgWrite.running = true; // persist the steered clock placement
                root.beginRelease(); // fade out, then release
            } else {
                root.authFailed = true;
                authFailTimer.restart();
            }
        }
    }

    // let the "Wrong password" flash linger briefly, then fade the bar away
    Timer {
        id: authFailTimer
        interval: 3000
        onTriggered: root.authFailed = false
    }

    WlSessionLock {
        locked: root.wantLock

        LockSurface {
            lockRoot: root
        }
    }
}
