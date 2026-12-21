import QtQuick
import QtQuick.Layouts

Rectangle {
    id: root

    implicitWidth: Theme.metrics.menuWidth
    implicitHeight: Theme.metrics.mediaControlHeight
    radius: Theme.shape.large
    color: ShellPalette.surface
    border.width: Theme.metrics.stroke
    border.color: ShellPalette.indicator

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: Theme.space.medium
        anchors.rightMargin: Theme.space.medium
        spacing: Theme.space.medium

        Text {
            text: LevelService.icon
            color: ShellPalette.foreground
            font.family: Theme.font.symbols
            font.pixelSize: Theme.icon.large
        }

        LevelSlider {
            Layout.fillWidth: true
            enabled: false
            value: LevelService.level
        }

        Text {
            Layout.preferredWidth: Theme.metrics.percentageLabelWidth
            text: `${Math.round(LevelService.level * 100)}%`
            color: ShellPalette.foreground
            horizontalAlignment: Text.AlignRight
            font.family: Theme.font.mono
            font.pixelSize: Theme.font.bodyMediumSize
        }
    }
}
