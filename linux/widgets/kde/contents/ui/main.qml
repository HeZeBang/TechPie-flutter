import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as Controls
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PlasmaComponents
import org.kde.kirigami as Kirigami
import "backend" as Backend

PlasmoidItem {
    id: root
    Backend.DeadlineModel { id: deadlines }
    preferredRepresentation: Plasmoid.formFactor === PlasmaCore.Types.Horizontal ||
        Plasmoid.formFactor === PlasmaCore.Types.Vertical ? compactRepresentation : fullRepresentation
    switchWidth: Kirigami.Units.gridUnit * 12
    switchHeight: Kirigami.Units.gridUnit * 8

    readonly property bool isDark: {
        const bg = Kirigami.Theme.backgroundColor
        return (bg.r * 0.299 + bg.g * 0.587 + bg.b * 0.114) < 0.5
    }
    readonly property color brandRed: isDark ? "#ff453a" : "#a30b19"
    readonly property color urgentColor: isDark ? "#ff453a" : "#ff3b30"
    readonly property color soonColor: isDark ? "#ff9f0a" : "#ff9500"
    readonly property color examColor: isDark ? "#ff9f0a" : "#e67600"
    readonly property color assignmentColor: isDark ? "#0a84ff" : "#007aff"
    readonly property color separatorColor: isDark ? Qt.rgba(1, 1, 1, 0.09) : Qt.rgba(0, 0, 0, 0.07)
    readonly property color defaultTextColor: Kirigami.Theme.textColor

    compactRepresentation: PlasmaComponents.ToolButton {
        icon.name: "view-calendar-tasks"
        text: deadlines.items.length ? root.remaining(deadlines.items[0].dueAt) : "TechPie"
        display: Controls.AbstractButton.TextBesideIcon
        Kirigami.Theme.textColor: deadlines.items.length
            ? root.compactColor(deadlines.items[0].dueAt) : root.defaultTextColor
        onClicked: root.expanded = !root.expanded
    }

    function urgency(dueAt) {
        const seconds = dueAt - deadlines.now
        if (seconds > 0 && seconds <= 12 * 3600) return "urgent"
        if (seconds > 12 * 3600 && seconds <= 36 * 3600) return "soon"
        return "normal"
    }

    function remaining(dueAt) {
        const hours = Math.floor((dueAt - deadlines.now) / 3600)
        return hours < 1 ? "<1h" : hours < 24 ? hours + "h" :
            Math.floor(hours / 24) + "d " + hours % 24 + "h"
    }

    function remainingColor(dueAt) {
        const level = urgency(dueAt)
        if (level === "urgent") return root.urgentColor
        if (level === "soon") return root.soonColor
        return Kirigami.Theme.disabledTextColor
    }

    function compactColor(dueAt) {
        const level = urgency(dueAt)
        if (level === "urgent") return root.urgentColor
        if (level === "soon") return root.soonColor
        return root.defaultTextColor
    }

    function barColor(item) {
        const level = urgency(item.dueAt)
        if (level === "urgent") return root.urgentColor
        if (level === "soon") return root.soonColor
        return item.kind === "exam" ? root.examColor : root.assignmentColor
    }

    function pillFill(dueAt) {
        const level = urgency(dueAt)
        if (level === "urgent") return Qt.rgba(root.urgentColor.r, root.urgentColor.g, root.urgentColor.b, isDark ? 0.22 : 0.12)
        if (level === "soon") return Qt.rgba(root.soonColor.r, root.soonColor.g, root.soonColor.b, isDark ? 0.20 : 0.12)
        return "transparent"
    }

    function rowFill(dueAt, hovered) {
        const level = urgency(dueAt)
        if (level === "urgent") {
            return Qt.rgba(root.urgentColor.r, root.urgentColor.g, root.urgentColor.b,
                (isDark ? 0.14 : 0.08) + (hovered ? 0.05 : 0.0))
        }
        if (hovered) return isDark ? Qt.rgba(1, 1, 1, 0.06) : Qt.rgba(0, 0, 0, 0.04)
        return "transparent"
    }

    fullRepresentation: ColumnLayout {
        implicitWidth: Math.min(Kirigami.Units.gridUnit * 28,
            Math.max(Kirigami.Units.gridUnit * 18, list.contentWidth + Kirigami.Units.gridUnit * 2))
        Layout.minimumWidth: Kirigami.Units.gridUnit * 14
        Layout.minimumHeight: Kirigami.Units.gridUnit * 9
        Layout.preferredWidth: implicitWidth
        Layout.preferredHeight: Kirigami.Units.gridUnit * 17
        spacing: Kirigami.Units.smallSpacing * 1.5

        RowLayout {
            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing

            PlasmaComponents.Label {
                text: "Deadlines"
                font.bold: true
                font.pointSize: Kirigami.Theme.defaultFont.pointSize + 1
                color: root.brandRed
                Layout.fillWidth: true
            }

            PlasmaComponents.Label {
                visible: deadlines.items.length > 0
                text: deadlines.items.length
                font.bold: true
                font.pointSize: Kirigami.Theme.defaultFont.pointSize + 4
            }

            PlasmaComponents.ToolButton {
                icon.name: "document-open"
                Accessible.name: "Open TechPie Deadlines"
                onClicked: deadlines.openApp()
            }
        }

        ColumnLayout {
            visible: deadlines.state !== "ready" || deadlines.items.length === 0
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: Kirigami.Units.smallSpacing

            Item { Layout.fillHeight: true }
            Kirigami.Icon {
                source: deadlines.state === "unavailable" ? "dialog-warning" :
                    deadlines.state === "notSynced" ? "view-refresh" : "checkmark"
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: Kirigami.Units.iconSizes.medium
                Layout.preferredHeight: Kirigami.Units.iconSizes.medium
                opacity: 0.6
            }
            PlasmaComponents.Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                opacity: 0.65
                text: deadlines.state === "unavailable" ? "Deadline data is unavailable" :
                    deadlines.state === "notSynced" ? "Enable Deadline widgets in TechPie Settings" :
                    "No upcoming deadlines"
            }
            Item { Layout.fillHeight: true }
        }

        ListView {
            id: list
            visible: deadlines.state === "ready" && deadlines.items.length > 0
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: 2
            model: deadlines.items.slice(0, height < Kirigami.Units.gridUnit * 8 ? 2 :
                height < Kirigami.Units.gridUnit * 14 ? 4 : 8)
            delegate: ColumnLayout {
                id: delegateColumn
                required property var modelData
                required property int index
                readonly property string level: root.urgency(modelData.dueAt)
                readonly property bool isUrgent: level === "urgent"
                readonly property bool prevUrgent: index > 0 && list.model[index - 1]
                    ? root.urgency(list.model[index - 1].dueAt) === "urgent" : false
                width: list.width
                spacing: 2

                Rectangle {
                    visible: delegateColumn.index > 0 && !delegateColumn.isUrgent && !delegateColumn.prevUrgent
                    Layout.fillWidth: true
                    Layout.leftMargin: 13
                    Layout.preferredHeight: 1
                    color: root.separatorColor
                }

                PlasmaComponents.ItemDelegate {
                    id: itemDelegate
                    Layout.fillWidth: true
                    leftPadding: delegateColumn.isUrgent ? 9 : 4
                    rightPadding: delegateColumn.isUrgent ? 9 : 4
                    topPadding: delegateColumn.isUrgent ? 8 : 6
                    bottomPadding: delegateColumn.isUrgent ? 8 : 6
                    background: Rectangle {
                        radius: 11
                        color: root.rowFill(delegateColumn.modelData.dueAt, itemDelegate.hovered)
                    }
                    Accessible.name: (delegateColumn.modelData.course
                        ? delegateColumn.modelData.title + ", " + delegateColumn.modelData.course
                        : delegateColumn.modelData.title) + ", " +
                        new Date(delegateColumn.modelData.dueAt * 1000).toLocaleString()
                    onClicked: deadlines.openApp()
                    contentItem: RowLayout {
                        spacing: 9

                        Rectangle {
                            width: 3
                            Layout.fillHeight: true
                            Layout.topMargin: 2
                            Layout.bottomMargin: 2
                            radius: 1.5
                            color: root.barColor(delegateColumn.modelData)
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6

                                PlasmaComponents.Label {
                                    text: delegateColumn.modelData.title
                                    font.bold: true
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                }

                                Rectangle {
                                    radius: 999
                                    color: root.pillFill(delegateColumn.modelData.dueAt)
                                    implicitWidth: remLabel.implicitWidth + (delegateColumn.level === "normal" ? 2 : 14)
                                    implicitHeight: remLabel.implicitHeight + 4
                                    PlasmaComponents.Label {
                                        id: remLabel
                                        anchors.centerIn: parent
                                        text: root.remaining(delegateColumn.modelData.dueAt)
                                        font.bold: delegateColumn.level !== "normal"
                                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                                        color: root.remainingColor(delegateColumn.modelData.dueAt)
                                    }
                                }
                            }

                            PlasmaComponents.Label {
                                text: (delegateColumn.modelData.kind === "exam" ? "考试 · " : "作业 · ") +
                                    (delegateColumn.modelData.course
                                        ? delegateColumn.modelData.course + " · "
                                        : "") +
                                    new Date(delegateColumn.modelData.dueAt * 1000).toLocaleString()
                                font.pointSize: Kirigami.Theme.smallFont.pointSize
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                                opacity: 0.62
                            }
                        }
                    }
                }
            }
        }

        PlasmaComponents.Label {
            visible: deadlines.state === "ready"
            text: "Updated " + new Date(deadlines.writtenAt * 1000).toLocaleString()
            font.pointSize: Kirigami.Theme.smallFont.pointSize
            elide: Text.ElideRight
            Layout.fillWidth: true
            opacity: 0.48
        }
    }
}
