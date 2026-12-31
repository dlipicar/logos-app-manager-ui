import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

import Logos.Controls
import Logos.Icons
import Logos.Layouts
import Logos.Theme

import "AppActions.js" as AppActions
import "Availability.js" as Availability
import "Downloads.js" as Downloads
import "Stages.js" as Stages
import "Types.js" as Types
import "Icons.js" as Icons

// One app, beside the list as Package Manager shows a package: what it is,
// whose key signed it, its version, what it needs, and what can be done with
// it: open it, install or remove it. Basecamp approves each change; this panel
// only asks.
Rectangle {
    id: root
    objectName: "appManager.details"

    // What the backend answers to `show_details`: `row`, the app's row of the
    // list, and `dependencies`, what it needs, a line each. {} without an app.
    property var details: ({})
    // This machine's variant ("linux-x86_64", …), for why an app can't be installed.
    property string hostVariant: ""
    // Beside the list it has its own title and ✕; as the page (a phone) the
    // side panel's bar is the way back.
    property bool showHeader: true
    // Image resolver (`Host` from `Logos.View 1.0`, or a test stub; null outside Basecamp).
    property var sandboxImages: null
    onSandboxImagesChanged: d.updateIcon()
    Component.onDestruction: Icons.release(d.iconHost, d.iconUrl)

    signal closeRequested()
    signal openRequested(string name)
    signal installRequested(string name, string repositoryUrl)
    signal uninstallRequested(string name, string repositoryUrl)
    color: Theme.palette.surfaceRaised
    radius: Theme.spacing.radiusXlarge
    clip: true

    QtObject {
        id: d

        readonly property var app: root.details && root.details.row ? root.details.row : ({})
        readonly property string rawIconUrl: app.iconUrl || ""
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

        readonly property string name: app.name || ""
        readonly property string displayName: app.displayName || name
        readonly property string repositoryUrl: app.repositoryUrl || ""
        readonly property bool installed: app.installed === true
        readonly property int stage: app.installStage | 0
        readonly property bool installing: AppActions.busy(stage)
        // An uninstall approved, waiting its turn or being removed: it stays
        // open-able till then.
        readonly property bool removing: Stages.removing(stage)
        readonly property bool failed: stage === Types.InstallStage.Failed
        readonly property bool waiting: AppActions.waiting(app)
        readonly property int action: app.rowAction !== undefined ? app.rowAction : Types.RowAction.NoOp
        // [Owner 2026-12-10] Upgrades, downgrades and reinstalls come in a later release.
        readonly property bool later: action === Types.RowAction.Upgrade
                                      || action === Types.RowAction.Downgrade
        // The same version with other content. There is no button for it yet, and a line says what the person can do.
        readonly property bool otherBuild: action === Types.RowAction.Reinstall
        readonly property bool canUninstall: AppActions.canUninstall(app) && !installing && !removing && !waiting

        // The one it has, else the one that Install brings.
        readonly property string versionText: (installed ? app.installedVersion : "") || app.version || ""
        readonly property var dependencies: root.details && root.details.dependencies ? root.details.dependencies : []

        function released(iso) {
            if (!iso) return ""
            const dt = new Date(iso)
            if (isNaN(dt.getTime())) return ""
            return dt.toLocaleDateString(Qt.locale(), Locale.ShortFormat)
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Theme.spacing.medium
        spacing: Theme.spacing.small

        // ─── Header: title and ✕ ───
        RowLayout {
            visible: root.showHeader
            Layout.fillWidth: true
            spacing: Theme.spacing.small

            LogosText {
                Layout.fillWidth: true
                text: qsTr("Details")
                font.pixelSize: Theme.typography.panelTitleText
                font.weight: Theme.typography.weightMedium
                color: Theme.palette.text
            }

            LogosIconButton {
                objectName: "appManager.details.close"
                Accessible.name: qsTr("Close")
                iconSource: LogosIcons.close
                size: 28
                iconSize: 14
                iconColor: Theme.palette.textTertiary
                onClicked: root.closeRequested()
            }
        }

        LogosScrollView {
            id: scroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentWidth: availableWidth

            ColumnLayout {
                width: scroll.availableWidth
                spacing: Theme.spacing.large

                // ─── Showcase ───
                ColumnLayout {
                    objectName: "appManager.details.showcase"
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.spacing.small
                    spacing: Theme.spacing.small

                    LogosTile {
                        objectName: "appManager.details.icon"
                        Layout.alignment: Qt.AlignHCenter
                        label: d.displayName
                        source: d.iconUrl
                        // No colour of its own; the panel is surfaceRaised.
                        fallbackColor: Theme.palette.background
                        tileSize: 64
                        interactive: false
                    }

                    LogosText {
                        objectName: "appManager.details.name"
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        text: d.displayName
                        font.pixelSize: Theme.typography.primaryText
                        font.weight: Theme.typography.weightMedium
                        color: Theme.palette.text
                    }

                    // Whose key signed it, in the words of Basecamp's install
                    // dialog, and no verdict: the backend knows no keyring, so its
                    // `trust_status` says "untrusted" of every key.
                    LogosText {
                        objectName: "appManager.details.signer"
                        Layout.fillWidth: true
                        visible: (d.app.signerFingerprint || "").length > 0
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WrapAnywhere
                        text: qsTr("Verified signer key: %1").arg(d.app.signerFingerprint || "")
                        font.pixelSize: Theme.typography.secondaryText
                        color: Theme.palette.textSecondary
                    }
                }

                // ─── Why it can't be installed: first, not under what it needs ───
                LogosNotice {
                    objectName: "appManager.details.notAvailable"
                    Layout.fillWidth: true
                    shown: !AppActions.available(d.app)
                    severity: LogosNotice.Warning
                    message: Availability.notAvailableText(d.app.notAvailableReason, root.hostVariant)
                }

                // ─── Description ───
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spacing.tiny
                    visible: (d.app.description || "").length > 0

                    LogosText {
                        Layout.fillWidth: true
                        text: qsTr("Description")
                        font.pixelSize: Theme.typography.secondaryText
                        color: Theme.palette.textTertiary
                    }
                    LogosText {
                        objectName: "appManager.details.description"
                        Layout.fillWidth: true
                        text: d.app.description || ""
                        wrapMode: Text.WordWrap
                        font.pixelSize: Theme.typography.primaryText
                        color: Theme.palette.text
                    }
                }

                // ─── The version: released, its size ───
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: versionRow.implicitHeight + 2 * Theme.spacing.medium
                    color: Theme.palette.background
                    radius: Theme.spacing.radiusMedium
                    visible: d.versionText.length > 0

                    RowLayout {
                        id: versionRow
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Theme.spacing.medium
                        anchors.rightMargin: Theme.spacing.medium
                        spacing: Theme.spacing.large

                        LogosText {
                            objectName: "appManager.details.version"
                            text: qsTr("Version %1").arg(d.versionText)
                            color: Theme.palette.text
                            font.pixelSize: Theme.typography.secondaryText
                            font.weight: Theme.typography.weightMedium
                        }
                        // When short of room these give up theirs first.
                        LogosText {
                            objectName: "appManager.details.released"
                            Layout.minimumWidth: 0
                            text: d.released(d.app.releaseDate)
                            color: Theme.palette.textTertiary
                            font.pixelSize: Theme.typography.secondaryText
                            elide: Text.ElideRight
                        }
                        LogosText {
                            objectName: "appManager.details.size"
                            Layout.minimumWidth: 0
                            text: Number(d.app.sizeBytes) > 0 ? Downloads.bytes(Number(d.app.sizeBytes)) : ""
                            color: Theme.palette.textTertiary
                            font.pixelSize: Theme.typography.secondaryText
                            elide: Text.ElideRight
                        }
                        Item { Layout.fillWidth: true }
                    }
                }

                // ─── What it needs: installing it brings what is missing ───
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spacing.tiny
                    visible: d.dependencies.length > 0

                    LogosText {
                        Layout.fillWidth: true
                        text: qsTr("Required Packages")
                        font.pixelSize: Theme.typography.secondaryText
                        color: Theme.palette.textTertiary
                    }
                    LogosText {
                        objectName: "appManager.details.dependencies"
                        Layout.fillWidth: true
                        text: d.dependencies.join("\n")
                        wrapMode: Text.Wrap
                        font.pixelSize: Theme.typography.primaryText
                        color: Theme.palette.text
                    }
                }

                // The app may run well as it is, so this says what a new install costs and advises nothing.
                LogosText {
                    objectName: "appManager.details.otherBuild"
                    Layout.fillWidth: true
                    visible: d.otherBuild && d.canUninstall
                    wrapMode: Text.WordWrap
                    font.pixelSize: Theme.typography.secondaryText
                    color: Theme.palette.textTertiary
                    text: qsTr("Another build of this version is available. To get it, uninstall the app and install it again. "
                               + "It then starts without its present data.")
                }

                LogosText {
                    objectName: "appManager.details.error"
                    Layout.fillWidth: true
                    visible: d.failed
                    wrapMode: Text.WordWrap
                    font.pixelSize: Theme.typography.secondaryText
                    color: Theme.palette.error
                    text: (d.app.errorMessage || "").length > 0
                          ? qsTr("Install failed: %1").arg(d.app.errorMessage)
                          : qsTr("Install failed. Please try again.")
                }
            }
        }

        // ─── What can be done ───
        LogosButtonRow {
            objectName: "appManager.details.actions"
            Layout.fillWidth: true

            leftActions: [
                LogosButton {
                    id: uninstallButton
                    objectName: "appManager.details.uninstall"
                    visible: d.canUninstall
                    text: qsTr("Uninstall")
                    onClicked: root.uninstallRequested(d.name, d.repositoryUrl)
                    contentItem: LogosText {
                        text: uninstallButton.text
                        color: Theme.palette.error
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }
                    background: Item {}
                }
            ]

            rightActions: [
                LogosButton {
                    objectName: "appManager.details.open"
                    visible: d.installed && !d.installing
                    // Not while it is being removed.
                    enabled: AppActions.canOpen(d.installed, d.stage)
                    text: qsTr("Open")
                    variant: actionButton.visible ? LogosButton.Variant.Secondary
                                                  : LogosButton.Variant.Primary
                    onClicked: root.openRequested(d.name)
                },
                LogosButton {
                    id: actionButton
                    objectName: "appManager.details.action"
                    // Nothing to change: Open is the only thing to do.
                    visible: d.name.length > 0
                             && (d.installing || d.waiting || (d.action !== Types.RowAction.NoOp && !d.otherBuild))
                    enabled: !d.installing && AppActions.offersInstall(d.app)
                    text: d.waiting ? Stages.waitingWord()
                        : d.later ? qsTr("Upgrades come in a later release")
                        : d.installing ? Stages.stageWord(AppActions.shownStage(d.stage, Number(d.app.downloadReceived) || 0,
                                                                                Number(d.app.downloadTotal) || 0))
                        : Stages.actionWord(d.action)
                    variant: LogosButton.Variant.Primary
                    onClicked: root.installRequested(d.name, d.repositoryUrl)
                }
            ]
        }
    }
}
