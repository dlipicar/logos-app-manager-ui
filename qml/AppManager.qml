import QtQuick

import Logos.Controls
import Logos.Theme
import Logos.View 1.0

// The App Manager: the apps page, an app's details beside it. The backend
// reads the catalog and raises every change/launch/settings request through
// `intents_module`, each approved by Basecamp first; this view talks only to
// its paired `Backend` and `Host` (`qt-host.presentation.1` / `Logos.View 1.0`).
Rectangle {
    id: root
    objectName: "appManager"

    property var backend: Backend
    // Lazy list model from `Logos.View 1.0`: starts on first read.
    property var apps: Backend.apps

    // The welcome page's search, handed over with the result that led here.
    function applySearch(query) { view.applySearch(query) }

    color: Theme.palette.background

    QtObject {
        id: d

        // Error codes in words when a backend intent request fails immediately.
        function why(error) {
            switch (error) {
            case "not-connected":
            case "not-ready":
            case "NOT_READY":
            case "unavailable":  return qsTr("Nothing in Basecamp can do that right now.")
            case "timeout":      return qsTr("Basecamp didn't answer in time.")
            case "not_declared":
            case "not-declared": return qsTr("App Manager isn't allowed to ask for that.")
            case "bad_request":
            case "invalid-request":
                                 return qsTr("Basecamp didn't understand the request.")
            default:             return ""
            }
        }

        function sayRefused(failedTitle, err) {
            const code = err && err.code ? err.code : ""
            if (code === "cancelled") return
            toast.show(failedTitle, (err && err.message) ? err.message : why(code))
        }

        function watchIntentCall(call, failedTitle) {
            if (!call || typeof call.then !== "function") return
            call.then(() => {}, (err) => sayRefused(failedTitle, err))
        }

        function open(name) {
            const failedTitle = qsTr("Couldn't open %1").arg(name)
            if (!root.backend || typeof root.backend.launchApp !== "function") {
                toast.show(failedTitle, why("unavailable"))
                return
            }
            watchIntentCall(root.backend.launchApp({ name: name }), failedTitle)
        }

        function manageRepositories() {
            const failedTitle = qsTr("Couldn't open the repository settings")
            if (!root.backend || typeof root.backend.manageRepositories !== "function") {
                toast.show(failedTitle, why("unavailable"))
                return
            }
            watchIntentCall(root.backend.manageRepositories(), failedTitle)
        }
    }

    AppManagerView {
        id: view
        anchors.fill: parent
        active: Host.active
        sandboxImages: Host
        backend: root.backend
        apps: root.apps
        onOpenRequested: (name) => d.open(name)
        onRepositoriesRequested: d.manageRepositories()
        onRefused: (title, error) => d.sayRefused(title, error)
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
        // A request settled (kind 0 install, 1 upgrade, 2 uninstall, 3 intent/launch). An approval is
        // the shell's to carry out; the list follows what it installs. Anything else is said here.
        function onRequestSettled(ev) {
            if (!ev || ev.approved) return
            const name = ev.name || ""
            const error = ev.error || ""
            const isRepos = ev.kind === 3 && name === "basecamp.repositories.manage"
            if (ev.resolution === "denied")
                toast.show(isRepos ? qsTr("Couldn't open the repository settings")
                                   : qsTr("%1 was not approved").arg(name), error)
            else if (ev.resolution === "cancelled") {
                if (!isRepos)
                    toast.show(qsTr("The request for %1 was cancelled").arg(name), error)
            } else if (ev.resolution === "expired")
                toast.show(isRepos ? qsTr("Basecamp didn't answer in time about repository settings")
                                   : qsTr("Basecamp didn't answer in time about %1").arg(name), error)
            else if (ev.resolution === "unknown")
                toast.show(isRepos ? qsTr("Basecamp can't say whether repository settings were opened")
                                   : ev.kind === 3 ? qsTr("Basecamp can't say whether %1 was opened").arg(name)
                                                   : qsTr("Basecamp can't say what happened to the request for %1; the list shows what is installed").arg(name),
                           error)
            else
                toast.show(isRepos ? qsTr("Couldn't open the repository settings")
                                   : ev.kind === 3 ? qsTr("Couldn't open %1").arg(name)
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
