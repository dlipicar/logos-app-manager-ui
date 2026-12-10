import QtQuick

import Logos.Controls
import Logos.Theme

// The App Manager: the apps page, an app's details beside it. The backend
// reads the catalog and makes every change, each approved by Basecamp first;
// this view asks it, and asks the shell to open an app or Settings →
// Repositories.
Rectangle {
    id: root
    objectName: "appManager"

    readonly property string moduleName: "app_manager_ui_backend"
    property var backend: logos.module(moduleName)
    // prefetch: the replica caches the roles before it reports rows, so a
    // tile never renders empty.
    property var apps: logos.model(moduleName, "apps", true)

    // The welcome page's search, handed over with the result that led here.
    function applySearch(query) { view.applySearch(query) }

    color: Theme.palette.background

    QtObject {
        id: d

        // `failedTitle` heads the toast when the shell couldn't do it; a
        // cancel was the person's own.
        function request(intent, params, failedTitle) {
            if (typeof logos === "undefined" || typeof logos.request !== "function") {
                console.warn("App Manager: no logos.request on this host:", intent)
                return
            }
            logos.request(intent, params, function (result) {
                if (result && result.ok) return
                const error = result ? result.error || "" : ""
                console.warn("App Manager:", intent, "failed:", error || "no result")
                if (error !== "cancelled") toast.show(failedTitle, why(error))
            })
        }

        // The intent error codes, in words.
        function why(error) {
            switch (error) {
            case "unavailable":  return qsTr("Nothing in Basecamp can do that right now.")
            case "timeout":      return qsTr("Basecamp didn't answer in time.")
            case "not_declared": return qsTr("App Manager isn't allowed to ask for that.")
            case "bad_request":  return qsTr("Basecamp didn't understand the request.")
            default:             return ""
            }
        }

        function open(name) {
            if (root.backend && typeof root.backend.launchApp === "function") {
                root.backend.launchApp({ name: name })
                return
            }
            request("basecamp.apps.launch", { app: name }, qsTr("Couldn't open %1").arg(name))
        }
    }

    AppManagerView {
        id: view
        anchors.fill: parent
        backend: root.backend
        apps: root.apps
        onOpenRequested: (name) => d.open(name)
        onRepositoriesRequested: d.request("basecamp.repositories.manage", {},
                                           qsTr("Couldn't open the repository settings"))
    }

    // Why a change failed; the tile says that it did.
    LogosToast {
        id: toast
        objectName: "appManager.toast"
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.spacing.large
        width: Math.min(parent.width - 2 * Theme.spacing.large, 480)
        severity: LogosNotice.Error
        duration: 8000
    }

    Connections {
        target: root.backend
        ignoreUnknownSignals: true
        // A request settled (kind 0 install, 1 upgrade, 2 uninstall, 3 launch). An approval is the
        // shell's to carry out; the list follows what it installs. Anything else is said here.
        function onRequestSettled(ev) {
            if (!ev || ev.approved) return
            const name = ev.name || ""
            const error = ev.error || ""
            if (ev.resolution === "denied")
                toast.show(qsTr("%1 was not approved").arg(name), error)
            else if (ev.resolution === "cancelled")
                toast.show(qsTr("The request for %1 was cancelled").arg(name), error)
            else if (ev.resolution === "expired")
                toast.show(qsTr("Basecamp didn't answer in time about %1").arg(name), error)
            else if (ev.resolution === "unknown")
                toast.show(ev.kind === 3 ? qsTr("Basecamp can't say whether %1 was opened").arg(name)
                                         : qsTr("Basecamp can't say what happened to the request for %1; the list shows what is installed").arg(name),
                           error)
            else
                toast.show(ev.kind === 3 ? qsTr("Couldn't open %1").arg(name)
                                         : qsTr("Something went wrong with %1").arg(name), error)
        }
        // A reload that failed keeps the list it had; the first load's
        // failure is the page's to say.
        function onLoadFailed(ev) {
            const error = ev && ev.error ? ev.error : ""
            if (root.backend && root.backend.loaded)
                toast.show(qsTr("Couldn't reload the apps"),
                           qsTr("Couldn't read %1. The list is the one from before.").arg(error))
        }
    }
}
