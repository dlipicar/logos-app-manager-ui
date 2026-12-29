import QtQuick

import "Contract.js" as Contract
import "Rows.js" as Rows

// Stands in for app_manager_ui's backend in the view tests: the state of the contract's `get_view_state`, the filters echoed back,
// and the calls the views make, recorded. A request with a field that the contract does not have throws.
QtObject {
    id: fake

    // As `Logos.View` hands them on: each event is one map.
    signal requestSettled(var ev)
    signal searchRequested(var ev)
    signal loadFailed(var ev)
    signal detailsChanged(var ev)

    property bool loading: false
    property bool loaded: true
    property string loadError: ""
    property bool online: true
    property string downloadSource: "any"
    property string storageState: "running"
    property string hostVariant: "linux-x86_64"
    property int repositoriesTotal: 1
    property int enabledRepositories: 1
    property var unreachableRepositories: []
    property var categories: ["All", "Chat", "Wallet"]
    property int visibleApps: 0
    // A catalog with apps, whatever the filters list.
    property int totalApps: 1
    property int availableApps: 1
    property string searchText: ""
    property string category: "All"
    property int installState: 0
    property bool showUnavailable: false
    property string selectedAppName: ""
    property int waitingRequests: 0
    property bool requestsAvailable: true
    property int catalogState: 0
    property string catalogError: ""

    // The rows whose details it can show.
    property var rows: []
    // What it answers instead of doing what it was asked: null, or `{ code, message }`.
    property var refusal: null
    // Answers wait here instead of coming at once, for the tests that care when they come.
    property var held: null

    property var calls: []

    function record(call) { calls = calls.concat([call]) }
    function called(prefix) { return calls.filter(c => c.indexOf(prefix) === 0) }

    function answer(method, request, value) {
        for (const event of ["requestSettled", "searchRequested", "loadFailed", "detailsChanged"])
            if (!(event in Contract.events)) throw new Error("no event `" + event + "` in the contract")
        if (!(method in Contract.methods)) throw new Error("no method `" + method + "` in the contract")
        Rows.known(request || {}, Contract.methods[method], method)
        const no = refusal
        return { then: (done, refused) => {
            const now = () => no ? refused(no) : value === undefined ? refused({ code: "not-found" }) : done(value)
            if (held) held.push(now)
            else now()
        } }
    }

    // Recorded is what changed, as the page pushes all four at once.
    function setFilter(f) {
        if (f.searchText !== searchText) { record("search " + f.searchText); searchText = f.searchText }
        if (f.category !== category) { record("category " + f.category); category = f.category }
        if (f.installState !== installState) { record("installState " + f.installState); installState = f.installState }
        if (f.showUnavailable !== showUnavailable) {
            record("showUnavailable " + f.showUnavailable)
            showUnavailable = f.showUnavailable
        }
        return answer("setFilter", f, {})
    }
    function refresh() { record("refresh"); return answer("refresh", {}, {}) }
    function requestInstall(r) { record("install " + r.name + " " + r.repositoryUrl); return answer("requestInstall", r, {}) }
    function requestUninstall(r) { record("uninstall " + r.name + " " + r.repositoryUrl); return answer("requestUninstall", r, {}) }
    function showDetails(r) {
        record("details " + r.name + " " + r.repositoryUrl)
        const row = rows.find(row => row.name === r.name && row.repositoryUrl === r.repositoryUrl)
        // The real one says so to every view as well.
        if (row) detailsChanged({ name: row.name, displayName: row.displayName, version: row.version, category: row.category,
                                  trustStatus: row.trustStatus, signerFingerprint: row.signerFingerprint })
        return answer("showDetails", r, row ? Rows.details(row) : undefined)
    }
    function closeDetails() { record("closeDetails"); detailsChanged({ name: "" }); return answer("closeDetails", {}, {}) }
    function launchApp(r) { record("launch " + r.name); return answer("launchApp", r, {}) }
    function manageRepositories() { record("manageRepositories"); return answer("manageRepositories", {}, {}) }
}
