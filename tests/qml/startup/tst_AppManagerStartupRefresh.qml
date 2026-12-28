import QtQuick
import QtTest

import "../../../qml"

// [VR-C2] Verifies `AppManagerView` automatically triggers `backend.refresh()` once per
// ready transition when the backend has not loaded yet, without duplicate calls across
// `onBackendChanged`, `onBackendReadyChanged`, and `Component.onCompleted`, while manual
// Reload clicks continue to call `refresh()`. And what the page says where there is no app to install.
TestCase {
    id: testCase
    name: "AppManagerStartupRefresh"
    width: 1280
    height: 800
    visible: true
    when: windowShown

    Component {
        id: fakeBackendComp
        QtObject {
            property bool ready: false
            property bool loading: false
            property bool loaded: false
            property string loadError: ""
            property bool online: true
            property string downloadSource: ""
            property string storageState: ""
            property string hostVariant: "linux-x86_64"
            property int repositoriesTotal: 0
            property int enabledRepositories: 0
            property var unreachableRepositories: []
            property var categories: ["All"]
            property int visibleApps: 0
            property int totalApps: 0
            property int availableApps: 0
            property string searchText: ""
            property string category: "All"
            property int installState: 0
            property bool showUnavailable: false
            property string selectedAppName: ""
            property int waitingRequests: 0
            property bool requestsAvailable: true
            property int catalogState: 0
            property string catalogError: ""

            property int refreshCalls: 0
            property int filterCalls: 0

            function refresh() {
                refreshCalls += 1
            }
            function setFilter(opts) {
                filterCalls += 1
            }
            function showDetails(opts) {}
            function closeDetails() {}
        }
    }

    Component { id: modelComp; ListModel {} }
    Component { id: viewComp; AppManagerView {} }

    function makeView(backend) {
        const model = createTemporaryObject(modelComp, testCase)
        const view = createTemporaryObject(viewComp, testCase, {
            width: testCase.width,
            height: testCase.height,
            backend: backend,
            apps: model
        })
        verify(view !== null)
        waitForRendering(view)
        return view
    }

    function test_refreshes_once_on_ready_transition() {
        const backend = createTemporaryObject(fakeBackendComp, testCase, { ready: false, loaded: false })
        makeView(backend)
        compare(backend.refreshCalls, 0)

        backend.ready = true
        tryCompare(backend, "refreshCalls", 1)
        // Must stay single-shot even before async `loading`/`loaded` updates arrive.
        wait(50)
        compare(backend.refreshCalls, 1)
    }

    function test_refreshes_once_when_already_ready() {
        const backend = createTemporaryObject(fakeBackendComp, testCase, { ready: true, loaded: false })
        makeView(backend)
        compare(backend.refreshCalls, 1)
        wait(50)
        compare(backend.refreshCalls, 1)
    }

    function test_skips_auto_refresh_when_already_loaded() {
        const backend = createTemporaryObject(fakeBackendComp, testCase, { ready: true, loaded: true })
        makeView(backend)
        wait(50)
        compare(backend.refreshCalls, 0)
    }

    function test_manual_reload_bypasses_latch() {
        const backend = createTemporaryObject(fakeBackendComp, testCase, { ready: true, loaded: false })
        const view = makeView(backend)
        compare(backend.refreshCalls, 1)

        const reloadBtn = findChild(view, "appManager.reloadButton")
        verify(reloadBtn !== null)
        mouseClick(reloadBtn)
        compare(backend.refreshCalls, 2)
    }

    function test_reconnect_refreshes_again_if_unloaded() {
        const backend = createTemporaryObject(fakeBackendComp, testCase, { ready: true, loaded: false })
        makeView(backend)
        compare(backend.refreshCalls, 1)

        backend.ready = false
        backend.ready = true
        tryCompare(backend, "refreshCalls", 2)
    }

    // Basecamp comes without apps, so an empty list and none at all are where everybody begins, and no failure.
    function test_no_apps_to_install_yet_data() {
        return [{ tag: "an empty list", loaded: true, loadError: "" },
                { tag: "no list", loaded: false, loadError: "package-unavailable: no catalog is in use" }]
    }
    function test_no_apps_to_install_yet(data) {
        const backend = createTemporaryObject(fakeBackendComp, testCase,
                                              { ready: true, loaded: data.loaded, loadError: data.loadError })
        const view = makeView(backend)
        const none = findChild(view, "appManager.noReposView")
        verify(none.visible)
        compare(none.title, "No apps to install yet")
        compare(none.message, "Add the offline catalogue in Basecamp's settings.")
        compare(findChild(view, "appManager.loadErrorView").visible, false)
        compare(findChild(view, "appManager.scroll").visible, false)
    }

    function test_another_failure_is_still_one() {
        const backend = createTemporaryObject(fakeBackendComp, testCase,
                                              { ready: true, loadError: "package-unavailable: the Package Manager is stopping" })
        const view = makeView(backend)
        const failed = findChild(view, "appManager.loadErrorView")
        verify(failed.visible)
        compare(failed.title, "Couldn't load the apps")
        compare(findChild(view, "appManager.noReposView").visible, false)
        compare(findChild(view, "appManager.scroll").visible, false)
    }
}
