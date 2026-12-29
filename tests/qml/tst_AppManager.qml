import QtQuick
import QtTest

import "../../qml"
import "Rows.js" as Rows

// The App Manager as the host loads it: what it asks the shell, and the
// details page. The host's module, Logos.View, is a stand-in: tests/qml/stand-in.
TestCase {
    id: testCase
    name: "AppManager"
    width: 1280
    height: 800
    visible: true
    when: windowShown

    property var backend: null
    property var appsModel: null

    Component { id: fakeComp; FakeBackend {} }
    Component { id: modelComp; ListModel {} }
    Component { id: appComp; AppManager {} }

    function init() {
        failOnWarning(/Binding loop/)
        backend = fakeComp.createObject(testCase)
        appsModel = modelComp.createObject(testCase)
        backend.rows = [Rows.section(Rows.repo, "Logos"),
                        Rows.app("wallet_ui", { displayName: "Wallet" }), Rows.installed("chat_ui")]
        Rows.fill(appsModel, backend.rows)
        backend.visibleApps = 2
    }

    function cleanup() {
        backend.destroy()
        backend = null
        appsModel.destroy()
        appsModel = null
    }

    function makeApp() {
        const app = createTemporaryObject(appComp, testCase, {
            width: testCase.width, height: testCase.height, backend: backend, apps: appsModel,
        })
        verify(app)
        waitForRendering(app)
        return app
    }

    function find(item, name) {
        const found = findChild(item, name)
        verify(found, name)
        return found
    }

    function test_an_installed_app_is_opened_by_the_shell() {
        const app = makeApp()
        mouseClick(find(app, "appManager.app.chat_ui"))
        compare(backend.called("launch"), ["launch chat_ui"])
    }

    function test_manage_repositories_asks_the_shell() {
        const app = makeApp()
        mouseClick(find(app, "appManager.repositoriesButton"))
        compare(backend.called("manageRepositories").length, 1)
    }

    function test_details_open_beside_the_apps() {
        const app = makeApp()
        const view = find(app, "appManager.view")
        const panel = find(app, "appManager.detailsPanel")
        compare(panel.panelOpen, false)

        mouseClick(find(app, "appManager.app.wallet_ui"))
        verify(panel.panelOpen)
        waitForRendering(app)
        verify(view.visible)
        compare(find(app, "appManager.details.name").text, "Wallet")

        mouseClick(find(app, "appManager.details.action"))
        compare(backend.called("install"), ["install wallet_ui " + Rows.repo])

        mouseClick(find(app, "appManager.details.close"))
        compare(backend.called("closeDetails").length, 1)
    }

    function test_a_failure_says_why() {
        const app = makeApp()
        const toast = find(app, "appManager.toast")
        backend.requestSettled({ kind: 0, name: "wallet_ui", approved: true, resolution: "approved" })
        compare(toast.visible, false, "the shell carries an approved one out, and says how it went")
        backend.requestSettled({ kind: 0, name: "wallet_ui", approved: false, resolution: "denied",
                                 error: "the person said no" })
        tryVerify(() => toast.visible)
        compare(toast.title, "wallet_ui was not approved")
        compare(toast.message, "the person said no")
    }

    // The backend refused the install itself: its words, or the code's.
    function test_an_install_the_backend_refused_says_so() {
        const app = makeApp()
        const toast = find(app, "appManager.toast")
        mouseClick(find(app, "appManager.app.wallet_ui"))
        waitForRendering(app)
        backend.refusal = { code: "not-connected" }
        mouseClick(find(app, "appManager.details.action"))
        tryVerify(() => toast.visible)
        compare(toast.title, "Couldn't install wallet_ui")
        compare(toast.message, "Nothing in Basecamp can do that right now.")
    }

    // The shell couldn't open the app: say so; a cancel was the person's own.
    function test_an_app_the_shell_couldnt_open_says_so() {
        const app = makeApp()
        const toast = find(app, "appManager.toast")
        backend.refusal = { code: "cancelled" }
        mouseClick(find(app, "appManager.app.chat_ui"))
        compare(toast.visible, false, "a cancel needs no message")
        backend.refusal = { code: "unavailable" }
        mouseClick(find(app, "appManager.app.chat_ui"))
        tryVerify(() => toast.visible)
        compare(toast.title, "Couldn't open chat_ui")
        compare(toast.message, "Nothing in Basecamp can do that right now.")
    }

    function test_repository_settings_the_shell_couldnt_open_say_so() {
        const app = makeApp()
        const toast = find(app, "appManager.toast")
        backend.refusal = { code: "timeout" }
        mouseClick(find(app, "appManager.repositoriesButton"))
        tryVerify(() => toast.visible)
        compare(toast.title, "Couldn't open the repository settings")
    }

    // A reload that failed keeps the list and says so, each time; a first
    // load's failure is the page's to say.
    function test_a_reload_that_failed_says_so() {
        const app = makeApp()
        const toast = find(app, "appManager.toast")
        backend.loaded = false
        backend.loadFailed({ error: "the catalog" })
        compare(toast.visible, false)
        backend.loaded = true
        backend.loadFailed({ error: "the catalog" })
        tryVerify(() => toast.visible)
        compare(toast.title, "Couldn't reload the apps")
        compare(toast.message, "Couldn't read the catalog. The list is the one from before.")
    }
}
