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

            property real plateX: 0
            property real plateY: 0

            Component.onCompleted: {
                const saved = lockRoot.placement[surface.out];
                if (saved !== undefined) {
                    plateX = saved[0];
                    plateY = saved[1];
                } else {
                    plateX = parent.width * 0.66 - clockPlate.width / 2;
                    plateY = parent.height * 0.16;
                }
            }

            function moveClock(dx, dy) {
                plateX = Math.max(0, Math.min(parent.width - clockPlate.width, plateX + dx));
                plateY = Math.max(0, Math.min(parent.height - clockPlate.height, plateY + dy));
                lockRoot.setClockPos(surface.out, plateX, plateY);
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

            // -- layer 2: giant clock on a tinted plate (steerable) --
            Rectangle {
                id: clockPlate

                x: contentRoot.plateX
                y: contentRoot.plateY
                width: clock.implicitWidth + 88
                height: clock.implicitHeight + 44
                radius: 20
                color: "#8C15151A"

                Text {
                    id: clock

                    property date now: new Date()

                    anchors.centerIn: parent
                    text: Qt.formatDateTime(now, "HH:mm")
                    font.pixelSize: surface.height * 0.16
                    font.weight: Font.Thin
                    font.letterSpacing: 4
                    color: "#FFFFFF"
                    style: Text.Raised
                    styleColor: "#59000000"
                }
            }

            Timer {
                interval: 1000
                running: true
                triggeredOnStart: true
                onTriggered: clock.now = new Date()
            }

            // -- layer 3: subject cutout (canvas is output-sized -> 1:1) --
            Image {
                anchors.fill: parent
                source: "file:///home/ricardo/.local/share/depthlock/subject-" + surface.out + ".png"
                asynchronous: true
                smooth: true
                cache: false
            }

            // -- layer 4: auth UI — invisible until typing starts; the field
            // itself stays focused at opacity 0 so keystrokes always land --
            readonly property bool showAuth: lockRoot.pwText.length > 0 || lockRoot.authBusy || lockRoot.authFailed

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
        }
    }
}
