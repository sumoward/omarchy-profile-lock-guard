import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "sumoward.profile-lock-guard"

  // Financial Times-inspired panel palette: salmon paper, ink text,
  // claret and teal accents, clean rules, Georgia display headings.
  // The bar widget itself stays with the Omarchy theme; theme status
  // colours are kept only for urgent semantics (see stale-lock cards).
  readonly property color ftPaper: "#fff1e5"
  readonly property color ftCard: "#fff7ef"
  readonly property color ftInk: "#33302e"
  readonly property color ftMuted: "#66605c"
  readonly property color ftClaret: "#990f3d"
  readonly property color ftTeal: "#0d7680"
  readonly property color ftRule: "#ccc1b7"
  readonly property string ftSerif: "Georgia"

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
      radius: Math.min(Commons.Style.cornerRadius || 2, 3)
      color: root.ftPaper
      border.width: 1
      border.color: root.ftRule

      ColumnLayout {
        id: panelContent
        anchors.fill: parent
        anchors.margins: 14
        spacing: 10

        Rectangle {
          Layout.fillWidth: true
          height: 3
          color: root.ftClaret
        }

        RowLayout {
          Layout.fillWidth: true
          spacing: 8

          Text {
            text: "Profile Lock Guard"
            color: root.ftInk
            font.family: root.ftSerif
            font.pixelSize: 16
            font.bold: true
            Layout.fillWidth: true
          }

          Rectangle {
            radius: 2
            color: root.isAlert ? root.ftClaret : (root.isActive ? root.ftTeal : root.ftCard)
            border.width: 1
            border.color: root.isAlert ? Commons.Color.urgent : root.ftRule
            implicitWidth: badgeText.implicitWidth + 14
            implicitHeight: 22

            Text {
              id: badgeText
              anchors.centerIn: parent
              text: root.state ? root.state.label : "Stopped"
              color: (root.isAlert || root.isActive) ? root.ftPaper : root.ftMuted
              font.family: Commons.Style.fontFamily
              font.pixelSize: 11
              font.bold: true
            }
          }
        }

        Rectangle {
          Layout.fillWidth: true
          height: 1
          color: root.ftRule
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
              radius: 2
              color: root.ftCard
              border.width: 1
              border.color: Commons.Color.urgent
              implicitHeight: lockRow.implicitHeight + 14

              ColumnLayout {
                id: lockRow
                anchors.fill: parent
                anchors.margins: 7
                spacing: 4

                Text {
                  text: modelData.app_name || "Browser profile"
                  color: root.ftInk
                  font.family: root.ftSerif
                  font.pixelSize: 13
                  font.bold: true
                  elide: Text.ElideRight
                  Layout.fillWidth: true
                }

                Text {
                  text: "Locked by " + modelData.lock_host + " (PID " + modelData.lock_pid + ")" + (modelData.shared_fs ? " · Network FS" : "")
                  color: root.ftMuted
                  font.family: Commons.Style.fontFamily
                  font.pixelSize: 10
                  elide: Text.ElideMiddle
                  Layout.fillWidth: true
                }

                Text {
                  visible: Boolean(modelData.manual_command)
                  text: modelData.manual_command || ""
                  color: root.ftInk
                  font.family: Commons.Style.fontFamily || "monospace"
                  font.pixelSize: 10
                  wrapMode: Text.WrapAnywhere
                  Layout.fillWidth: true
                }
              }
            }
          }

          Text {
            Layout.fillWidth: true
            text: "Report-only: close the browser first, then run the command above or use Chromium's Unlock Profile prompt."
            color: root.ftMuted
            font.family: Commons.Style.fontFamily
            font.pixelSize: 10
            wrapMode: Text.WordWrap
          }
        }

        Text {
          visible: root.staleCount === 0
          Layout.fillWidth: true
          text: root.currentHost
            ? ("All browser profiles clean on " + root.currentHost + ".")
            : "All browser profiles clean."
          color: root.ftMuted
          font.family: root.ftSerif
          font.pixelSize: 12
          font.italic: true
          wrapMode: Text.WordWrap
        }

        Rectangle {
          Layout.fillWidth: true
          height: 1
          color: root.ftRule
        }

        RowLayout {
          Layout.fillWidth: true
          spacing: 8

          Text {
            text: "Watcher"
            color: root.ftInk
            font.family: Commons.Style.fontFamily
            font.pixelSize: 12
            Layout.fillWidth: true
          }

          Rectangle {
            radius: 2
            color: scanArea.containsMouse ? root.ftTeal : root.ftCard
            border.width: 1
            border.color: scanArea.containsMouse ? root.ftTeal : root.ftRule
            implicitWidth: scanLabel.implicitWidth + 16
            implicitHeight: 26

            Text {
              id: scanLabel
              anchors.centerIn: parent
              text: "Scan"
              color: scanArea.containsMouse ? root.ftPaper : root.ftTeal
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
            radius: 2
            color: toggleArea.containsMouse ? (root.isRunning ? root.ftClaret : root.ftTeal) : root.ftCard
            border.width: 1
            border.color: toggleArea.containsMouse ? (root.isRunning ? root.ftClaret : root.ftTeal) : root.ftRule
            implicitWidth: toggleLabel.implicitWidth + 18
            implicitHeight: 26

            Text {
              id: toggleLabel
              anchors.centerIn: parent
              text: root.isRunning ? "Stop" : "Start"
              color: toggleArea.containsMouse ? root.ftPaper : root.ftInk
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
            color: root.ftInk
            font.family: Commons.Style.fontFamily
            font.pixelSize: 12
            Layout.fillWidth: true
          }

          Rectangle {
            radius: 2
            color: root.notifyEnabled ? root.ftTeal : root.ftCard
            border.width: 1
            border.color: root.notifyEnabled ? root.ftTeal : root.ftRule
            implicitWidth: notifyLabel.implicitWidth + 18
            implicitHeight: 26

            Text {
              id: notifyLabel
              anchors.centerIn: parent
              text: root.notifyEnabled ? "On" : "Off"
              color: root.notifyEnabled ? root.ftPaper : root.ftMuted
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
            color: root.ftInk
            font.family: Commons.Style.fontFamily
            font.pixelSize: 12
            Layout.fillWidth: true
          }

          Rectangle {
            radius: 2
            color: root.includeFlatpak ? root.ftTeal : root.ftCard
            border.width: 1
            border.color: root.includeFlatpak ? root.ftTeal : root.ftRule
            implicitWidth: flatpakLabel.implicitWidth + 18
            implicitHeight: 26

            Text {
              id: flatpakLabel
              anchors.centerIn: parent
              text: root.includeFlatpak ? "On" : "Off"
              color: root.includeFlatpak ? root.ftPaper : root.ftMuted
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
            text: "Mode"
            color: root.ftMuted
            font.family: Commons.Style.fontFamily
            font.pixelSize: 12
            Layout.fillWidth: true
          }

          Text {
            text: "Report-only"
            color: root.ftInk
            font.family: root.ftSerif
            font.pixelSize: 12
            font.bold: true
          }
        }

        Rectangle {
          Layout.fillWidth: true
          height: 1
          color: root.ftRule
        }

        ColumnLayout {
          Layout.fillWidth: true
          spacing: 6

          RowLayout {
            Layout.fillWidth: true

            Text {
              text: "Systemd user service"
              color: root.ftMuted
              font.family: Commons.Style.fontFamily
              font.pixelSize: 11
              Layout.fillWidth: true
            }

            Rectangle {
              radius: 2
              color: serviceArea.containsMouse ? root.ftTeal : root.ftCard
              border.width: 1
              border.color: serviceArea.containsMouse ? root.ftTeal : root.ftRule
              implicitWidth: serviceBtnText.implicitWidth + 14
              implicitHeight: 22

              Text {
                id: serviceBtnText
                anchors.centerIn: parent
                text: root.serviceInstalled ? "Reinstall" : "Install"
                color: serviceArea.containsMouse ? root.ftPaper : root.ftTeal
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
            radius: 2
            color: root.ftCard
            border.width: 1
            border.color: root.ftRule
            implicitHeight: cmdText.implicitHeight + 12

            Text {
              id: cmdText
              anchors.fill: parent
              anchors.margins: 6
              text: root.serviceCommand + " --enable"
              color: root.ftMuted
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
