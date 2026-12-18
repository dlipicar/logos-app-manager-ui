import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

import Logos.Controls
import Logos.Icons
import Logos.Theme

import "AppActions.js" as AppActions
import "Downloads.js" as Downloads
import "Stages.js" as Stages
import "Types.js" as Types
import "Icons.js" as Icons

ItemDelegate {
    id: root

    // ─── Public API ───
    property var appData: ({})
    // Image resolver (`Host` from `Logos.View 1.0`, or a test stub; null outside Basecamp).
    property var sandboxImages: null
    onSandboxImagesChanged: d.updateIcon()
    Component.onDestruction: Icons.release(d.iconHost, d.iconUrl)
    property int tileSize: 80
    property int labelSize: Theme.typography.subtitleText
    property bool contextMenuEnabled: true
    signal appClicked(string name, string repositoryUrl)
    // The menu's Open: the app as it is, whatever its tile says.
    signal openRequested(string name)
    signal detailsRequested(string name, string repositoryUrl)
    signal installRequested(string name, string repositoryUrl)
    signal uninstallRequested(string name, string repositoryUrl)

    QtObject {
        id: d

        readonly property bool isInstalled: !!root.appData && (root.appData.installed === true || root.appData.isInstalled === true)
        readonly property int installStatus:
            root.appData && root.appData.installStatus !== undefined
                ? root.appData.installStatus
                : Types.InstallStatus.NotInstalled
        readonly property int installStage:
            root.appData && root.appData.planInstallStage !== undefined
                ? root.appData.planInstallStage
                : Types.InstallStage.None
        readonly property bool isInstalling: AppActions.busy(d.installStage)
        // An uninstall approved, waiting its turn or being removed.
        readonly property bool isRemoving: Stages.removing(d.installStage)
        // What the badge says (AppActions.badge()).
        readonly property string badge: AppActions.badge({
            available: d.isAvailable, installed: d.isInstalled,
            blocked: !!root.appData && root.appData.blocked === true,
            stage: d.installStage, status: d.installStatus,
            hasProgress: d.hasProgress, findingPeers: d.findingPeers, hovered: root.hovered,
            waiting: !!root.appData && (root.appData.requestState | 0) === 1 })
        function badgeText() {
            switch (d.badge) {
            case "unavailable": return Stages.actionWord(Types.RowAction.NotAvailable)
            case "blocked":     return Stages.blockedWord(d.statusAction)
            case "progress":    return Downloads.percent(d.dlReceived, d.dlTotal)
            case "peers":       return Stages.findingPeersWord()
            case "queued":      return Stages.stageWord(Types.InstallStage.Queued)
            case "removing":    return Stages.stageWord(d.installStage)
            // The stage's word, as the details say it.
            case "installing":  return Stages.stageWord(d.shownStage)
            case "waiting":     return qsTr("Waiting for approval")
            case "failed":      return Stages.stageWord(Types.InstallStage.Failed)
            case "action":      return Stages.actionWord(d.statusAction)
            }
            return ""
        }
        function badgeColor() {
            switch (d.badge) {
            case "unavailable":
            case "blocked":     return Theme.palette.textTertiary
            case "failed":      return Theme.palette.error
            case "action":      return d.statusAction === Types.RowAction.Install ? Theme.palette.accentOrange
                                                                             : Theme.palette.info
            case "":            return Theme.palette.accentOrange
            }
            return Theme.palette.warning
        }
        // What the badge offers for the app's status.
        readonly property int statusAction:
            d.installStatus === Types.InstallStatus.UpgradeAvailable   ? Types.RowAction.Upgrade
            : d.installStatus === Types.InstallStatus.DowngradeAvailable ? Types.RowAction.Downgrade
            : d.installStatus === Types.InstallStatus.DifferentHash      ? Types.RowAction.Reinstall
            : Types.RowAction.Install

        // Live download bytes — rendered as a percentage here rather than
        // two byte counts, because the tile badge is too narrow for them.
        readonly property real dlReceived:
            root.appData ? (root.appData.planDownloadReceived || 0) : 0
        readonly property real dlTotal:
            root.appData ? (root.appData.planDownloadTotal || 0) : 0
        readonly property bool downloadDone: d.dlTotal > 0 && d.dlReceived >= d.dlTotal
        // The stage it says (AppActions.shownStage()), and its source only
        // while that is Downloading.
        readonly property int shownStage: AppActions.shownStage(d.installStage, d.dlReceived, d.dlTotal)
        readonly property string transport: root.appData ? (root.appData.planDownloadTransport || "") : ""
        readonly property string transportCaption: d.shownStage === Types.InstallStage.Downloading
            ? Downloads.transportCaption(d.transport, root.appData && root.appData.planDownloadFellBack)
            : ""
        // The badge's tooltip while downloading: where the bytes come from.
        readonly property string downloadToolTip: d.findingPeers
            ? qsTr("Finding peers on Logos Storage that have this app")
            : d.transportCaption
        readonly property string badgeIconName: d.shownStage === Types.InstallStage.Downloading
            ? Downloads.transportIconName(d.transport) : ""
        readonly property url badgeIcon: d.badgeIconName ? LogosIcons[d.badgeIconName] : ""
        // The badge's icon: 12px, and 4px spacing.
        readonly property int badgeIconWidth: 16
        readonly property bool findingPeers: d.installStage === Types.InstallStage.Downloading
            && !d.downloadDone && Downloads.findingPeers(d.transport, d.dlReceived)
        // A determinate bar claims a FRACTION, so it needs a real sample.
        // dlTotal is seeded from the catalog when the plan is registered —
        // before any transfer — so gating on it alone parked the bar at 0%.
        readonly property bool hasProgress:
            d.installStage === Types.InstallStage.Downloading && d.dlTotal > 0
            && d.dlReceived > 0 && !d.downloadDone
        // Nothing measurable yet: no bytes, or no size from transport or
        // catalog. Sweep rather than sit still.
        readonly property bool indeterminateProgress:
            d.installStage === Types.InstallStage.Downloading && !d.downloadDone
            && (d.dlReceived <= 0 || d.dlTotal <= 0)

        readonly property string nameText:      root.appData ? (root.appData.name || "") : ""
        readonly property string displayName:   root.appData ? (root.appData.displayName || root.appData.name || "") : ""
        readonly property string rawIconUrl: root.appData ? (root.appData.iconUrl || "") : ""
        property string iconUrl: ""
        property var iconHost: null
        function updateIcon() {
            const prev = iconUrl
            const prevHost = iconHost
            const nextHost = root.sandboxImages
            const next = Icons.shown(nextHost, rawIconUrl)
            iconUrl = next
            iconHost = nextHost
            if (prev && (prev !== next || prevHost !== nextHost))
                Icons.release(prevHost, prev)
        }
        onRawIconUrlChanged: updateIcon()
        Component.onCompleted: updateIcon()
        // 0.4.0+ guarantees a validated 256x256 icon, so it can fill the
        // tile. Older packages ship a small glyph that must stay inset.
        readonly property bool fullBleedIcon:
            !!root.appData && root.appData.supportsFullBleedIcon === true
        readonly property string repositoryUrl: root.appData ? (root.appData.repositoryUrl || "") : ""
        readonly property string installType:   root.appData ? (root.appData.installType || "") : ""
        readonly property bool isAvailable:
            !root.appData
            || root.appData.hasInstallableVersion !== false
            || d.isInstalled

        readonly property real tileOpacity:
            !d.isAvailable            ? 0.35
            : (d.isInstalled || root.hovered) ? 1.0 : 0.55

        readonly property int tileSize: root.tileSize

        // Plain-object copy of the row for the context menu. `model` itself is
        // owned by the delegate and would dangle if the row recycled while the
        // menu is up, so snapshot the fields the menu reads.
        function snapshot() {
            return {
                name:          d.nameText,
                displayName:   d.displayName,
                repositoryUrl: d.repositoryUrl,
                isInstalled:   d.isInstalled,
                installStage:  d.installStage,
                installStatus: d.installStatus,
                installType:   d.installType,
                rowAction:     root.appData ? root.appData.rowAction : undefined,
                blocked:       !!root.appData && root.appData.blocked === true,
            };
        }
        // An open menu, sliding in included, takes a new copy as its app
        // changes, while this delegate still shows that app. It kept the one
        // it opened with: Open stayed enabled once the uninstall it waited
        // for began.
        readonly property var menuRow: d.snapshot()
        onMenuRowChanged: {
            const shown = contextMenu.appData
            if (contextMenu.visible && shown.name === d.menuRow.name
                    && shown.repositoryUrl === d.menuRow.repositoryUrl)
                contextMenu.appData = d.menuRow
        }
    }

    function openDetails() {
        root.detailsRequested(d.nameText, d.repositoryUrl)
    }

    background: Item {}
    padding: 0
    hoverEnabled: true
    onClicked: if (d.isAvailable) root.appClicked(d.nameText, d.repositoryUrl)

    AppContextMenu {
        id: contextMenu
        contextFor: root.contextMenuEnabled ? root : null
        onAboutToShow: appData = d.menuRow
        onOpenRequested:      (name, repo) => root.openRequested(name)
        onDetailsRequested:   (name, repo) => root.detailsRequested(name, repo)
        onInstallRequested:   (name, repo) => root.installRequested(name, repo)
        onUninstallRequested: (name, repo) => root.uninstallRequested(name, repo)
    }

    contentItem: Item {
        ColumnLayout {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: Theme.spacing.small
            anchors.rightMargin: Theme.spacing.small
            spacing: Theme.spacing.medium

            Item {
                id: tile
                Layout.preferredWidth: d.tileSize
                Layout.preferredHeight: d.tileSize
                Layout.alignment: Qt.AlignHCenter

                LogosTile {
                    anchors.fill: parent
                    label: d.nameText
                    objectName: "appManager.tileIcon"
                    source: d.iconUrl
                    // No colour of its own, as Basecamp's sidebar shows it.
                    fallbackColor: Theme.palette.surfaceRaised
                    tileSize: d.tileSize
                    radius: Theme.spacing.radiusXlarge
                    dimOpacity: d.tileOpacity
                    insetArtwork: !d.fullBleedIcon
                    interactive: false
                }

                LogosBadge {
                    id: stateBadge
                    objectName: "appGridStateBadge"
                    anchors.bottom: parent.bottom
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottomMargin: Theme.spacing.tiny
                    width: (d.hasProgress || d.indeterminateProgress) && !d.findingPeers
                           ? 64 + (d.badgeIcon.toString().length > 0 ? d.badgeIconWidth : 0)
                           : implicitWidth
                    iconSource: d.badgeIcon
                    visible: d.badge !== ""
                    text: d.badgeText()
                    color: d.badgeColor()

                    backgroundColor: Theme.palette.surfaceRaised
                    radius: Theme.spacing.radiusXlarge

                    // Control's own hover, not a HoverHandler: one on the badge
                    // made it take the press, so clicking the label did nothing.
                    hoverEnabled: true
                    LogosToolTip {
                        objectName: "appGridStateBadge.toolTip"
                        text: d.installStage === Types.InstallStage.Downloading ? d.downloadToolTip : ""
                        placement: LogosToolTip.Top
                        visible: stateBadge.hovered && text.length > 0
                    }

                    Component.onCompleted: if (labelItem) labelItem.font.pixelSize = Theme.typography.badgeText

                    LogosProgressBar {
                        parent: stateBadge.backgroundItem
                        visible: d.hasProgress || d.indeterminateProgress
                        anchors.left: parent ? parent.left : undefined
                        anchors.right: parent ? parent.right : undefined
                        anchors.bottom: parent ? parent.bottom : undefined
                        anchors.margins: stateBadge.borderWidth + 1
                        height: 3

                        from: 0
                        to: d.dlTotal > 0 ? d.dlTotal : 1
                        value: d.dlReceived
                        indeterminate: d.indeterminateProgress

                        trackColor: "transparent"
                        fillColor: Theme.colors.getColor(Theme.palette.warning, 0.95)

                        Behavior on value {
                            NumberAnimation { duration: 180; easing.type: Easing.OutQuad }
                        }
                    }
                }
            }

            LogosText {
                id: label

                objectName: "appGridDelegate.label"
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                maximumLineCount: 2
                text: d.displayName
                font.pixelSize: root.labelSize
                color: d.isInstalled ? Theme.palette.text : Theme.palette.textSubtle
                elide: Text.ElideRight
                LogosToolTip {
                    text: d.displayName
                    placement: LogosToolTip.Bottom
                    visible: root.hovered && label.truncated
                }
            }
        }
    }
}
