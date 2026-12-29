import QtQuick
import QtQuick.Layouts

import Logos.Controls
import Logos.Theme

// A section of the list, by where its apps come from: its title over a rule.
// The first section has no gap above it.
ColumnLayout {
    id: root

    property string title: ""
    property bool first: false

    spacing: 0

    LogosText {
        id: titleLabel
        objectName: "appSection.title"
        text: root.title
        font.pixelSize: Theme.typography.subtitleText
        font.weight: Theme.typography.weightMedium
        color: Theme.palette.textSecondary
        elide: Text.ElideRight
        Layout.fillWidth: true
        Layout.topMargin: root.first ? 0 : Theme.spacing.large

        HoverHandler { id: titleHover }
        LogosToolTip {
            text: root.title
            placement: LogosToolTip.Top
            visible: titleHover.hovered && titleLabel.truncated
        }
    }

    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: Theme.size.borderWidth
        Layout.topMargin: Theme.spacing.medium
        Layout.bottomMargin: Theme.spacing.medium
        color: Theme.palette.borderSubtle
        opacity: 0.5
    }
}
