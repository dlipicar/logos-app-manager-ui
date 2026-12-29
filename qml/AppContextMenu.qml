import QtQuick
import QtQuick.Controls
import Logos.Controls
import Logos.Theme

import "AppActions.js" as AppActions
import "Stages.js" as Stages
import "Types.js" as Types

LogosMenu {
    id: root

    objectName: "appContextMenu"
    popupType: Popup.Item

    // Plain object snapshot of the row: name, displayName, repositoryUrl,
    // installed, installStage, canUninstall, rowAction, requestState.
    // Set by openFor(), or by the delegate as its contextFor opens it and as
    // its app changes while open — never bound to a delegate's `model`, which
    // would dangle once the row scrolls out from under an open menu.
    property var appData: ({})

    signal openRequested(string name, string repositoryUrl)
    signal detailsRequested(string name, string repositoryUrl)
    signal installRequested(string name, string repositoryUrl)
    signal uninstallRequested(string name, string repositoryUrl)

    function openFor(appData_) {
        root.appData = appData_ || ({});
        root.popup();
    }


    QtObject {
        id: d

        readonly property string rowName:
            (root.appData && root.appData.name) ? root.appData.name : ""
        readonly property string rowRepositoryUrl:
            (root.appData && root.appData.repositoryUrl) ? root.appData.repositoryUrl : ""
        readonly property bool rowInstalled:
            !!root.appData && root.appData.installed === true
        readonly property int rowStage:
            (root.appData && root.appData.installStage !== undefined)
                ? root.appData.installStage
                : Types.InstallStage.None
        // An uninstall waits out whatever is under way, and is asked for once.
        // Disabled rather than hidden, so the item doesn't jump around.
        readonly property bool rowBusy: AppActions.busy(d.rowStage) || Stages.removing(d.rowStage)
                                        || AppActions.waiting(root.appData)
        readonly property bool canUninstall: AppActions.canUninstall(root.appData)
    }

    LogosMenuItem {
        objectName: "appContextMenu.open"
        text: qsTr("Open")
        visible: d.rowInstalled
        height: visible ? implicitHeight : 0
        // Not while it is being removed.
        enabled: AppActions.canOpen(d.rowInstalled, d.rowStage)
        onTriggered: root.openRequested(d.rowName, d.rowRepositoryUrl)
    }

    // Installed or not: what it is, and the version to install.
    LogosMenuItem {
        objectName: "appContextMenu.details"
        text: qsTr("Details")
        onTriggered: root.detailsRequested(d.rowName, d.rowRepositoryUrl)
    }

    LogosMenuItem {
        objectName: "appContextMenu.install"
        text: qsTr("Install…")
        visible: AppActions.offersInstall(root.appData)
        height: visible ? implicitHeight : 0
        onTriggered: root.installRequested(d.rowName, d.rowRepositoryUrl)
    }

    LogosMenuSeparator {
        visible: d.canUninstall
        height: visible ? implicitHeight : 0
    }

    LogosMenuItem {
        id: uninstallItem
        objectName: "appContextMenu.uninstall"
        text: qsTr("Uninstall")
        visible: d.canUninstall
        height: visible ? implicitHeight : 0
        enabled: !d.rowBusy
        onTriggered: root.uninstallRequested(d.rowName, d.rowRepositoryUrl)

        contentItem: LogosText {
            leftPadding: Theme.spacing.medium
            rightPadding: Theme.spacing.medium
            verticalAlignment: Text.AlignVCenter
            text: uninstallItem.text
            color: uninstallItem.enabled ? Theme.palette.error
                                         : Theme.palette.textMuted
        }
    }
}
