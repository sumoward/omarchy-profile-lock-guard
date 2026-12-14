import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "sumoward.profile-lock-guard"

  readonly property string program: decodeURIComponent(Qt.resolvedUrl("omarchy-profile-lock-guard").toString().replace(/^file:\/\//, ""))
  readonly property string xdgState: Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")
  readonly property string xdgConfig: Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")
  readonly property string statePath: xdgState + "/omarchy/profile-lock-guard/state.json"
  readonly property string configPath: xdgConfig + "/omarchy/profile-lock-guard/config.json"

  property var state: null
  property bool refreshPending: false
  property bool error: false
  property bool popupOpen: false

  readonly property string mode: state ? state.mode : "stopped"
  readonly property bool isAlert: mode === "alert"
  readonly property bool isActive: mode === "active"
  readonly property bool isRunning: state !== null && state.running === true
  readonly property int staleCount: state !== null ? Number(state.stale_count || 0) : 0
  readonly property var staleLocks: (state && state.stale_locks) ? state.stale_locks : []
  readonly property int unlockedCount: state !== null ? Number(state.unlocked_count || 0) : 0
  readonly property string currentHost: (state && state.current_host) ? state.current_host : ""
  readonly property bool notifyEnabled: state !== null ? state.notify === true : true
  readonly property bool includeFlatpak: state !== null ? state.include_flatpak === true : true
  readonly property bool autoUnlock: state !== null ? state.auto_unlock === true : false
  readonly property bool serviceInstalled: state !== null && state.service_installed === true
  readonly property string serviceCommand: (state && state.service_command) ? state.service_command : "omarchy-profile-lock-guard install-service"

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  function refresh() {
    if (statusProcess.running) {
      refreshPending = true
    } else {
      statusProcess.running = true
    }
  }

  function runAction(args) {
    if (actionProcess.running) return
    actionProcess.command = [root.program].concat(args)
    actionProcess.running = true
  }

  Component.onCompleted: refresh()

  FileView {
    path: root.state === null ? "" : root.statePath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.refresh()
  }

  FileView {
    path: root.state === null ? "" : root.configPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.refresh()
  }

  Timer {
    interval: 10000
    repeat: true
    running: true
    onTriggered: root.refresh()
  }

  Process {
    id: statusProcess
    command: [root.program, "status", "--json"]
    stdout: StdioCollector {
      onStreamFinished: {
        if (!text.trim()) return
        try {
          root.state = JSON.parse(text)
          root.error = false
        } catch (e) {
          root.error = true
        }
      }
    }
    onExited: function(exitCode) {
      if (exitCode !== 0) root.error = true
      if (root.refreshPending) {
        root.refreshPending = false
        Qt.callLater(root.refresh)
      }
    }
  }

  Process {
    id: actionProcess
    onExited: function(exitCode) {
      if (exitCode === 0) root.refresh()
      else root.error = true
    }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: {
      if (root.error) return "!"
      if (!root.state) return "󰌿"
      return root.state.icon || (root.isAlert ? "󰌾" : "󰌿")
    }
    dimmed: !root.isAlert && !root.isActive
    fixedHeight: vertical ? labelWidth + 16 : -1
    textRotation: vertical ? 90 : 0
    tooltipText: root.error
      ? "Profile Lock Guard could not run. Try omarchy-profile-lock-guard status in a terminal."
      : (root.state ? root.state.tooltip : "Profile Lock Guard is loading")
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        root.runAction(["scan", "--notify"])
      } else if (mouseButton === Qt.MiddleButton) {
        root.runAction(["unlock", "--all"])
      } else {
        root.popupOpen = !root.popupOpen
        if (root.popupOpen) root.refresh()
      }
    }
  }

  PopupWindow {
    id: popup
    visible: root.popupOpen
    anchor.item: button
    anchor.edges: Edges.Bottom
    anchor.gravity: Edges.Bottom
    implicitWidth: 336
    implicitHeight: panelContent.implicitHeight + 28
    color: "transparent"

    Rectangle {
      anchors.fill: parent
      radius: Commons.Style.cornerRadius || 10
      color: Commons.Color.background
      border.width: 1
      border.color: Commons.Style.normalBorderColor

      ColumnLayout {
        id: panelContent
        anchors.fill: parent
        anchors.margins: 14
        spacing: 10

        RowLayout {
          Layout.fillWidth: true
          spacing: 8

          Text {
            text: "Profile Lock Guard"
            color: Commons.Color.foreground
            font.family: Commons.Style.fontFamily
            font.pixelSize: 13
            font.bold: true
            Layout.fillWidth: true
          }

          Rectangle {
            radius: 6
            color: (root.isAlert || root.isActive) ? Commons.Color.accent : Commons.Color.popups.background
            implicitWidth: badgeText.implicitWidth + 14
            implicitHeight: 22

            Text {
              id: badgeText
              anchors.centerIn: parent
              text: root.state ? root.state.label : "Stopped"
              color: (root.isAlert || root.isActive) ? Commons.Color.background : Commons.Color.muted
              font.family: Commons.Style.fontFamily
              font.pixelSize: 11
              font.bold: true
            }
          }
        }

        Rectangle {
          Layout.fillWidth: true
          height: 1
          color: Commons.Style.normalBorderColor
          opacity: 0.6
        }

        ColumnLayout {
          Layout.fillWidth: true
          spacing: 6
          visible: root.staleCount > 0

          Repeater {
            model: root.staleLocks

            Rectangle {
              required property var modelData
              Layout.fillWidth: true
              radius: 6
              color: Commons.Color.popups.background
              border.width: 1
              border.color: Commons.Style.normalBorderColor
              implicitHeight: lockRow.implicitHeight + 14

              RowLayout {
                id: lockRow
                anchors.fill: parent
                anchors.margins: 7
                spacing: 8

                ColumnLayout {
                  Layout.fillWidth: true
                  spacing: 2

                  Text {
                    text: modelData.app_name || "Browser profile"
                    color: Commons.Color.foreground
                    font.family: Commons.Style.fontFamily
                    font.pixelSize: 12
                    font.bold: true
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                  }

                  Text {
                    text: "Locked by " + modelData.lock_host + " (PID " + modelData.lock_pid + ")" + (modelData.shared_fs ? " · Network FS" : "")
                    color: Commons.Color.muted
                    font.family: Commons.Style.fontFamily
                    font.pixelSize: 10
                    elide: Text.ElideMiddle
                    Layout.fillWidth: true
                  }
                }

                Rectangle {
                  radius: 5
                  color: modelData.shared_fs
                    ? Commons.Color.popups.background
                    : (unlockOneArea.containsMouse ? Commons.Color.accent : Commons.Color.background)
                  border.width: 1
                  border.color: Commons.Style.normalBorderColor
                  implicitWidth: unlockOneText.implicitWidth + 14
                  implicitHeight: 24

                  Text {
                    id: unlockOneText
                    anchors.centerIn: parent
                    text: modelData.shared_fs ? "CLI only" : "Unlock"
                    color: modelData.shared_fs
                      ? Commons.Color.muted
                      : (unlockOneArea.containsMouse ? Commons.Color.background : Commons.Color.foreground)
                    font.family: Commons.Style.fontFamily
                    font.pixelSize: 11
                    font.bold: !modelData.shared_fs
                  }

                  MouseArea {
                    id: unlockOneArea
                    anchors.fill: parent
                    enabled: !modelData.shared_fs
                    hoverEnabled: true
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: root.runAction(["unlock", modelData.profile_dir])
                  }
                }
              }
            }
          }

          Rectangle {
            Layout.fillWidth: true
            radius: 6
            color: unlockAllArea.containsMouse ? Commons.Color.accent : Commons.Color.popups.background
            border.width: 1
            border.color: Commons.Color.accent
            implicitHeight: 28

            Text {
              anchors.centerIn: parent
              text: "Unlock All Local Stale Locks"
              color: unlockAllArea.containsMouse ? Commons.Color.background : Commons.Color.foreground
              font.family: Commons.Style.fontFamily
              font.pixelSize: 11
              font.bold: true
            }

            MouseArea {
              id: unlockAllArea
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.runAction(["unlock", "--all"])
            }
          }
        }

        Text {
          visible: root.staleCount === 0
          Layout.fillWidth: true
          text: root.currentHost
            ? ("All browser profiles clean on " + root.currentHost + ".")
            : "All browser profiles clean."
          color: Commons.Color.muted
          font.family: Commons.Style.fontFamily
          font.pixelSize: 11
          wrapMode: Text.WordWrap
        }

        Rectangle {
          Layout.fillWidth: true
          height: 1
          color: Commons.Style.normalBorderColor
          opacity: 0.6
        }

        RowLayout {
          Layout.fillWidth: true
          spacing: 8

          Text {
            text: "Watcher"
            color: Commons.Color.foreground
            font.family: Commons.Style.fontFamily
            font.pixelSize: 12
            Layout.fillWidth: true
          }

          Rectangle {
            radius: 6
            color: scanArea.containsMouse ? Commons.Color.accent : Commons.Color.popups.background
            border.width: 1
            border.color: Commons.Style.normalBorderColor
            implicitWidth: scanLabel.implicitWidth + 16
            implicitHeight: 26

            Text {
              id: scanLabel
              anchors.centerIn: parent
              text: "Scan"
              color: scanArea.containsMouse ? Commons.Color.background : Commons.Color.foreground
              font.family: Commons.Style.fontFamily
              font.pixelSize: 11
              font.bold: true
            }

            MouseArea {
              id: scanArea
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.runAction(["scan", "--notify"])
            }
          }

          Rectangle {
            radius: 6
            color: toggleArea.containsMouse ? Commons.Color.accent : Commons.Color.popups.background
            border.width: 1
            border.color: Commons.Style.normalBorderColor
            implicitWidth: toggleLabel.implicitWidth + 18
            implicitHeight: 26

            Text {
              id: toggleLabel
              anchors.centerIn: parent
              text: root.isRunning ? "Stop" : "Start"
              color: toggleArea.containsMouse ? Commons.Color.background : Commons.Color.foreground
              font.family: Commons.Style.fontFamily
              font.pixelSize: 11
              font.bold: true
            }

            MouseArea {
              id: toggleArea
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.runAction(["toggle"])
            }
          }
        }

        RowLayout {
          Layout.fillWidth: true
          spacing: 8

          Text {
            text: "Desktop notifications"
            color: Commons.Color.foreground
            font.family: Commons.Style.fontFamily
            font.pixelSize: 12
            Layout.fillWidth: true
          }

          Rectangle {
            radius: 6
            color: root.notifyEnabled ? Commons.Color.accent : Commons.Color.popups.background
            border.width: 1
            border.color: root.notifyEnabled ? Commons.Color.accent : Commons.Style.normalBorderColor
            implicitWidth: notifyLabel.implicitWidth + 18
            implicitHeight: 26

            Text {
              id: notifyLabel
              anchors.centerIn: parent
              text: root.notifyEnabled ? "On" : "Off"
              color: root.notifyEnabled ? Commons.Color.background : Commons.Color.muted
              font.family: Commons.Style.fontFamily
              font.pixelSize: 11
              font.bold: true
            }

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.runAction(["set-config", "notify", "toggle"])
            }
          }
        }

        RowLayout {
          Layout.fillWidth: true
          spacing: 8

          Text {
            text: "Include Flatpak profiles"
            color: Commons.Color.foreground
            font.family: Commons.Style.fontFamily
            font.pixelSize: 12
            Layout.fillWidth: true
          }

          Rectangle {
            radius: 6
            color: root.includeFlatpak ? Commons.Color.accent : Commons.Color.popups.background
            border.width: 1
            border.color: root.includeFlatpak ? Commons.Color.accent : Commons.Style.normalBorderColor
            implicitWidth: flatpakLabel.implicitWidth + 18
            implicitHeight: 26

            Text {
              id: flatpakLabel
              anchors.centerIn: parent
              text: root.includeFlatpak ? "On" : "Off"
              color: root.includeFlatpak ? Commons.Color.background : Commons.Color.muted
              font.family: Commons.Style.fontFamily
              font.pixelSize: 11
              font.bold: true
            }

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.runAction(["set-config", "include_flatpak", "toggle"])
            }
          }
        }

        RowLayout {
          Layout.fillWidth: true
          spacing: 8

          Text {
            text: "Auto-unlock local locks"
            color: Commons.Color.foreground
            font.family: Commons.Style.fontFamily
            font.pixelSize: 12
            Layout.fillWidth: true
          }

          Rectangle {
            radius: 6
            color: root.autoUnlock ? Commons.Color.accent : Commons.Color.popups.background
            border.width: 1
            border.color: root.autoUnlock ? Commons.Color.accent : Commons.Style.normalBorderColor
            implicitWidth: autoLabel.implicitWidth + 18
            implicitHeight: 26

            Text {
              id: autoLabel
              anchors.centerIn: parent
              text: root.autoUnlock ? "On" : "Off"
              color: root.autoUnlock ? Commons.Color.background : Commons.Color.muted
              font.family: Commons.Style.fontFamily
              font.pixelSize: 11
              font.bold: true
            }

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.runAction(["set-config", "auto_unlock", "toggle"])
            }
          }
        }

        RowLayout {
          Layout.fillWidth: true
          spacing: 8

          Text {
            text: "Profiles unlocked"
            color: Commons.Color.muted
            font.family: Commons.Style.fontFamily
            font.pixelSize: 12
            Layout.fillWidth: true
          }

          Text {
            text: String(root.unlockedCount)
            color: Commons.Color.foreground
            font.family: Commons.Style.fontFamily
            font.pixelSize: 12
            font.bold: true
          }
        }

        Rectangle {
          Layout.fillWidth: true
          height: 1
          color: Commons.Style.normalBorderColor
          opacity: 0.6
        }

        ColumnLayout {
          Layout.fillWidth: true
          spacing: 6

          RowLayout {
            Layout.fillWidth: true

            Text {
              text: "Systemd user service"
              color: Commons.Color.muted
              font.family: Commons.Style.fontFamily
              font.pixelSize: 11
              Layout.fillWidth: true
            }

            Rectangle {
              radius: 5
              color: serviceArea.containsMouse ? Commons.Color.accent : Commons.Color.popups.background
              border.width: 1
              border.color: Commons.Style.normalBorderColor
              implicitWidth: serviceBtnText.implicitWidth + 14
              implicitHeight: 22

              Text {
                id: serviceBtnText
                anchors.centerIn: parent
                text: root.serviceInstalled ? "Reinstall" : "Install"
                color: serviceArea.containsMouse ? Commons.Color.background : Commons.Color.foreground
                font.family: Commons.Style.fontFamily
                font.pixelSize: 10
                font.bold: true
              }

              MouseArea {
                id: serviceArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.runAction(["install-service", "--enable"])
              }
            }
          }

          Rectangle {
            Layout.fillWidth: true
            radius: 6
            color: Commons.Color.popups.background
            border.width: 1
            border.color: Commons.Style.normalBorderColor
            implicitHeight: cmdText.implicitHeight + 12

            Text {
              id: cmdText
              anchors.fill: parent
              anchors.margins: 6
              text: root.serviceCommand + " --enable"
              color: Commons.Color.muted
              font.family: Commons.Style.fontFamily || "monospace"
              font.pixelSize: 10
              elide: Text.ElideMiddle
            }
          }
        }
      }
    }
  }
}
