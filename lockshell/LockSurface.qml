// One lock surface per output, instantiated by WlSessionLock.
// Layer sandwich: wallpaper (crisp) -> giant clock -> subject cutout -> auth.
// Content is Loader-gated: the surface width is 0 until the compositor
// configures it, and QML emits change signals during construction (picker
// lesson) — building before that fires layouts with garbage geometry.

import Quickshell
import Quickshell.Wayland
import QtQuick

WlSessionLockSurface {
    id: surface

    required property var lockRoot
    readonly property string out: screen ? screen.name : ""

    color: "#050508"

    Loader {
        id: content
        active: surface.width > 100
        anchors.fill: parent
        sourceComponent: contentComponent
    }

    Component {
        id: contentComponent

        Item {
            id: contentRoot

            anchors.fill: parent
            opacity: lockRoot.reveal
            Behavior on opacity {
                NumberAnimation {
                    duration: 400
                    easing.type: Easing.OutCubic
                }
            }

            readonly property bool showAuth: lockRoot.pwText.length > 0 || lockRoot.authBusy || lockRoot.authFailed

            function moveClock(dx, dy) {
                // pixel steps on this surface -> fraction of the available
                // movement space, so every monitor moves consistently
                const availX = Math.max(1, parent.width - clockPlate.width);
                const availY = Math.max(1, parent.height - clockPlate.height);
                lockRoot.setClockPos(lockRoot.placement.xf + dx / availX,
                                     lockRoot.placement.yf + dy / availY);
            }

            // -- layer 1: wallpaper, crisp, cover-fit (same math as the canvas) --
            Image {
                anchors.fill: parent
                source: lockRoot.wallMap[surface.out] || ""
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                smooth: true
                cache: false
            }

            // -- layer 2: giant clock on a tinted plate (relative, all outputs) --
            Rectangle {
                id: clockPlate

                // placement is a fraction of the AVAILABLE movement space
                // (screen minus plate), so the same xf/yf means the same
                // relative position on every monitor — an absolute
                // percentage pinned the portrait monitor's edge early
                x: lockRoot.placement.xf * Math.max(0, parent.width - width)
                y: lockRoot.placement.yf * Math.max(0, parent.height - height)
                width: clock.implicitWidth + 88
                height: clock.implicitHeight + 44
                radius: 20
                color: "#8C15151A"

                Text {
                    id: clock

                    anchors.centerIn: parent
                    // bound to the root clock (one tick for every output);
                    // re-evaluates on each heartbeat, incl. the first one
                    // after wake-from-sleep (see heartbeat in shell.qml)
                    text: Qt.formatDateTime(lockRoot.clockNow, "HH:mm")
                    // scale from the SMALLEST dimension so the clock keeps
                    // its proportions on rotated/scaled outputs — surface
                    // .height alone blew it up on the portrait monitor
                    font.pixelSize: Math.min(surface.width, surface.height) * 0.16
                    font.weight: Font.Thin
                    font.letterSpacing: 4
                    color: "#FFFFFF"
                    style: Text.Raised
                    styleColor: "#59000000"
                }
            }

            // -- layer 3: subject cutout (canvas is logical-output-sized
            // -> 1:1; re-run wallcut after layout/transform changes) --
            Image {
                anchors.fill: parent
                source: "file:///home/ricardo/.local/share/depthlock/subject-" + surface.out + ".png"
                asynchronous: true
                smooth: true
                cache: false
            }

            // -- layer 4: auth UI — invisible until typing starts; the field
            // itself stays focused at opacity 0 so keystrokes always land --
            Text {
                id: status
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: authBar.top
                anchors.bottomMargin: 14
                opacity: parent.showAuth ? 1 : 0
                Behavior on opacity {
                    NumberAnimation { duration: 160 }
                }
                text: lockRoot.authBusy ? "Authenticating…" : (lockRoot.authFailed ? "Wrong password" : "")
                color: lockRoot.authFailed ? "#FF8A93" : "#E8E2EE"
                font.pixelSize: 22
                style: Text.Raised
                styleColor: "#66000000"
            }

            Rectangle {
                id: authBar

                width: Math.min(620, parent.width * 0.5)
                height: 92
                radius: 16
                color: "#B3151518"
                anchors.centerIn: parent
                opacity: parent.showAuth ? 1 : 0
                Behavior on opacity {
                    NumberAnimation { duration: 160 }
                }

                TextInput {
                    id: pwField

                    anchors.fill: parent
                    anchors.leftMargin: 24
                    anchors.rightMargin: 24
                    echoMode: TextInput.Password
                    font.pixelSize: 28
                    color: "#FFFFFF"
                    verticalAlignment: TextInput.AlignVCenter
                    focus: true
                    // lock surfaces never become "active" Qt windows, so plain
                    // `focus: true` is not enough — force the active-focus chain
                    // inside this surface's own window.
                    Component.onCompleted: forceActiveFocus()
                    // mirrored typing: every surface shares the same password text
                    text: lockRoot.pwText
                    onTextChanged: if (text !== lockRoot.pwText)
                        lockRoot.pwText = text
                    onAccepted: lockRoot.submitPassword()
                    Keys.onEscapePressed: lockRoot.pwText = ""
                    // arrows steer the clock plate (Shift = coarse, 96 px)
                    Keys.onPressed: event => {
                        // Ctrl+Q: two-step logout (armed state on the button)
                        if (event.key === Qt.Key_Q && (event.modifiers & Qt.ControlModifier)) {
                            lockRoot.requestLogout();
                            event.accepted = true;
                            return;
                        }
                        const step = (event.modifiers & Qt.ShiftModifier) !== 0 ? 96 : 12;
                        let dx = 0;
                        let dy = 0;
                        if (event.key === Qt.Key_Left)
                            dx = -step;
                        else if (event.key === Qt.Key_Right)
                            dx = step;
                        else if (event.key === Qt.Key_Up)
                            dy = -step;
                        else if (event.key === Qt.Key_Down)
                            dy = step;
                        else
                            return;
                        event.accepted = true;
                        contentRoot.moveClock(dx, dy);
                    }
                }
            }
            // -- logout button (bottom-right): two-step confirm, click or
            // Ctrl+Q; ends the whole session, hence the deliberate double
            // press (logoutArmTimer reverts the armed state after 3 s) --
            Rectangle {
                id: logoutButton
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: 28
                width: logoutText.implicitWidth + 48
                height: logoutText.implicitHeight + 24
                radius: 12
                color: logoutArea.containsMouse ? "#80151518" : "#4D151518"
                border.color: "#33FFFFFF"
                border.width: 1

                Text {
                    id: logoutText
                    anchors.centerIn: parent
                    text: lockRoot.logoutArmed ? "Log out — press again" : "Log out"
                    color: "#E8E2EE"
                    font.pixelSize: 18
                }

                MouseArea {
                    id: logoutArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: lockRoot.requestLogout()
                }
            }
        }
    }
}
