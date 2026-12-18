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
        // The SESSION's stage, not this package's. A tile represents the
        // whole install: its own package downloads last, so binding to the
        // package's stage left the tile idle while its dependencies were
        // being fetched. planInstallStage is derived across the plan.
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
            hasProgress: d.hasProgress, findingPeers: d.findingPeers, hovered: root.hovered || Theme.touch,
            waiting: !!root.appData && (root.appData.requestState | 0) === 1 })
        function badgeText() {
            switch (d.badge) {
            case "unavailable": return Stages.actionWord(Types.RowAction.NotAvailable)
            case "blocked":     return Stages.blockedWord(d.statusAction)
            case "progress":    return Downloads.progressLabel(d.dlReceived, d.dlTotal)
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

        // Live download bytes. Only meaningful during Downloading; the
        // stages either side of it have no byte count, so the badge falls
        // back to the stage's word there rather than freezing on a number.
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
        readonly property string description:   root.appData ? (root.appData.description || "") : ""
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
            !d.isAvailable                  ? 0.35
            : (d.isInstalled || root.hovered) ? 1.0 : 0.55

        readonly property int tileSize: 40

        // The menu's Uninstall, shown before any right-click.
        readonly property bool canUninstall: AppActions.canUninstall(root.appData) && !d.isInstalling
                                             && !d.isRemoving

        // See AppGridDelegate — snapshot rather than hand `model` to the menu.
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

    padding: 0
    hoverEnabled: true

    // Inert when unavailable: opening it leads to an install that cannot run.
    onClicked: if (d.isAvailable) root.appClicked(d.nameText, d.repositoryUrl)

    AppContextMenu {
        id: contextMenu
        contextFor: root
        onAboutToShow: appData = d.menuRow
        onOpenRequested:      (name, repo) => root.openRequested(name)
        onDetailsRequested:   (name, repo) => root.detailsRequested(name, repo)
        onInstallRequested:   (name, repo) => root.installRequested(name, repo)
        onUninstallRequested: (name, repo) => root.uninstallRequested(name, repo)
    }

    background: Rectangle {
        anchors.fill: parent
        anchors.margins: Theme.spacing.tiny
        radius: Theme.spacing.radiusLarge
        color: root.hovered ? Theme.palette.surfaceRaised : "transparent"
    }

    contentItem: RowLayout {
        anchors.leftMargin: Theme.spacing.medium
        anchors.rightMargin: Theme.spacing.medium
        spacing: Theme.spacing.medium

        LogosTile {
            Layout.preferredWidth: d.tileSize
            Layout.preferredHeight: d.tileSize
            Layout.alignment: Qt.AlignVCenter
            label: d.nameText
            objectName: "appManager.tileIcon"
            source: d.iconUrl
            // No colour of its own, as Basecamp's sidebar shows it.
            fallbackColor: Theme.palette.surfaceRaised
            tileSize: d.tileSize
            dimOpacity: d.tileOpacity
            insetArtwork: !d.fullBleedIcon
            interactive: false
        }

        // Name + (optional) description.
        ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            spacing: 0

            LogosText {
                id: nameLabel
                Layout.fillWidth: true
                text: d.displayName
                font.pixelSize: Theme.typography.primaryText
                font.weight: Theme.typography.weightMedium
                color: d.isInstalled ? Theme.palette.text : Theme.palette.textSubtle
                elide: Text.ElideRight

                HoverHandler { id: nameHover }
                LogosToolTip {
                    text: d.displayName
                    placement: LogosToolTip.Top
                    visible: nameHover.hovered && nameLabel.truncated
                }
            }

            LogosText {
                id: descLabel
                Layout.fillWidth: true
                objectName: "appListDescription"
                text: d.description
                font.pixelSize: Theme.typography.secondaryText
                color: Theme.palette.textTertiary
                elide: Text.ElideRight
                visible: text.length > 0

                HoverHandler { id: descHover }
                LogosToolTip {
                    text: descLabel.text
                    placement: LogosToolTip.Top
                    visible: descHover.hovered && descLabel.truncated
                }
            }
        }

        LogosBadge {
            id: stateBadge
            objectName: "appListStateBadge"
            TextMetrics {
                id: widestInstallLabel
                font: stateBadge.labelItem.font
                text: Downloads.widestProgressLabel
            }
            property int pillWidth: (d.isInstalling)
                ? Math.ceil(widestInstallLabel.width) + leftPadding + rightPadding
                  + (d.badgeIcon.toString().length > 0 ? d.badgeIconWidth : 0)
                : implicitWidth
            iconSource: d.badgeIcon

            // Control's own hover: see AppGridDelegate's badge.
            hoverEnabled: true
            LogosToolTip {
                objectName: "appListStateBadge.toolTip"
                text: d.installStage === Types.InstallStage.Downloading ? d.downloadToolTip : ""
                placement: LogosToolTip.Top
                visible: stateBadge.hovered && text.length > 0
            }
            Behavior on pillWidth {
                NumberAnimation { duration: 120; easing.type: Easing.OutQuad }
            }
            Layout.preferredWidth: pillWidth
            Layout.alignment: Qt.AlignVCenter
            // Installed-but-stale states stay visible; NotInstalled only on
            // hover, or always where nothing hovers.
            visible: d.badge !== ""
            text: d.badgeText()
            color: d.badgeColor()
            backgroundColor: Theme.palette.surfaceRaised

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

        // Per-row Uninstall — trash icon in the trailing cell; on touch the
        // ⋯ holds it.
        LogosIconButton {
            Layout.alignment: Qt.AlignVCenter
            Layout.preferredWidth: Theme.size.controlSmall
            Layout.preferredHeight: Theme.size.controlSmall
            visible: d.canUninstall && !Theme.touch
            size: Theme.size.controlSmall
            iconSize: 18
            iconSource: LogosIcons.trash
            background: Item {}
            objectName: "appListDelegate.uninstall"
            Accessible.name: qsTr("Uninstall %1").arg(d.displayName)
            onClicked: root.uninstallRequested(d.nameText, d.repositoryUrl)
            LogosToolTip {
                text: qsTr("Uninstall")
                placement: LogosToolTip.Top
                visible: parent.hovered
            }
        }

        LogosIconButton {
            id: moreButton
            objectName: "appListDelegate.more"
            visible: Theme.touch
            Layout.alignment: Qt.AlignVCenter
            size: Theme.size.touchTarget
            flat: true
            iconSource: LogosIcons.more
            Accessible.name: qsTr("Actions for %1").arg(d.displayName)
            onClicked: contextMenu.popupUnder(moreButton)
        }
    }
}
