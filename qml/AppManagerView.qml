import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

import Logos.Controls
import Logos.Layouts
import Logos.Theme

import "Availability.js" as Availability
import "Downloads.js" as Downloads

// The App Manager's page: the apps of every repository, a section each, the
// ones installed from a file last; categories beside them; search, the
// install-state tabs and a grid or a list; an app's details beside the apps.
Rectangle {
    id: root
    // For UI tests: `loading` says when the catalog is in.
    objectName: "appManager.view"

    // ─── Public API ───
    // The backend (`Logos.View` Backend) and its `apps` model.
    property var backend: null
    property var apps: null
    // Host visibility (`Host.active`) and image resolver (`Host` in production, null/stub in tests).
    property bool active: true
    property var sandboxImages: null

    // Navigation the shell does: open an app, show Settings → Repositories.
    signal openRequested(string name)
    signal repositoriesRequested()
    // The backend refused what was asked of it: what that was, and its `{code, message}`.
    signal refused(string title, var error)

    // Applies a query from outside the view, into the field, so the field
    // and the backend stay in step.
    function applySearch(query) { header.openSearch(query) }

    readonly property bool loading: !!backend && backend.loading === true
    // The open app's details, as the backend answered them (`show_details`); null without one.
    property var details: null
    readonly property bool detailsOpen: details !== null
    onDetailsOpenChanged: detailsPanel.panelOpen = detailsOpen

    QtObject {
        id: d

        property string viewMode: "grid"
        property string category: "All"
        property bool showUnavailable: false
        readonly property int installState: panelHeader.installStateIndex
        readonly property string searchText: header.searchText

        readonly property var categories:
            root.backend && root.backend.categories && root.backend.categories.length > 0
                ? root.backend.categories : ["All"]
        readonly property int categoryIndex: Math.max(0, categories.indexOf(category))
        // A category the catalog no longer has is no filter.
        onCategoriesChanged: if (categories.indexOf(category) < 0) category = "All"

        readonly property int repositoryCount: root.backend ? root.backend.repositoriesTotal || 0 : 0
        readonly property int enabledRepositoryCount:
            root.backend ? root.backend.enabledRepositories || 0 : 0
        readonly property var unreachableRepositories:
            root.backend && root.backend.unreachableRepositories ? root.backend.unreachableRepositories : []
        readonly property int visibleCount: root.backend ? root.backend.visibleApps || 0 : 0
        readonly property int appCount: root.backend ? root.backend.totalApps || 0 : 0
        readonly property int availableCount: root.backend ? root.backend.availableApps || 0 : 0
        readonly property string hostVariant: root.backend ? root.backend.hostVariant || "" : ""
        // The catalog's first read failed: nothing is known, not "none".
        readonly property bool readFailed: !!root.backend && root.backend.loaded !== true
                                           && !!root.backend.loadError && !root.loading
        // The Package Manager's words where it has no list of apps at all. The contract carries no code for it, only
        // `load_error`'s text, so this reads core's own sentence (`pm/engine.nim`, "no catalog is in use"). If core words it
        // anew, the page says "Couldn't load the apps" with core's words instead.
        readonly property bool noCatalogue: readFailed && root.backend.loadError.indexOf("no catalog is in use") >= 0
        readonly property bool loadFailed: readFailed && !noCatalogue
        // Read, and not being read again: what the page says of it stands.
        readonly property bool settled: !!root.backend && root.backend.loaded === true && !root.loading
        // No app at all, whatever the filters, and why; "" with apps.
        readonly property string emptyCatalog: !settled || appCount > 0 ? ""
            : repositoryCount === 0 ? "noRepositories"
            : enabledRepositoryCount === 0 ? "repositoriesOff"
            : unreachableRepositories.length > 0 ? "unreachable"
            : "noApps"
        // Apps, none of them listed, and why; "" otherwise.
        readonly property string emptyList: !settled || appCount === 0 || visibleCount > 0 ? ""
            : searchText.length > 0 ? "search"
            : categoryIndex !== 0 || installState !== 0 ? "filters"
            : !showUnavailable && availableCount === 0 ? "platform"
            : ""

        // The filters live in the backend, which narrows `apps`.
        readonly property bool backendReady: !!root.backend && root.backend.ready !== false
        // [VR-C2] Single-shot per-backend latch so startup `refresh()` fires at most once per
        // ready transition across `onBackendChanged`, `onBackendReadyChanged`, and
        // `Component.onCompleted` (manual Reload clicks still call `root.backend.refresh()`).
        property var initialRefreshBackend: null
        function ensureInitialRefresh() {
            const b = root.backend
            if (!b || !backendReady || initialRefreshBackend === b) return
            if (b.loaded === true || b.loading === true || !!b.loadError) return
            if (typeof b.refresh !== "function") return
            initialRefreshBackend = b
            b.refresh()
        }
        onBackendReadyChanged: {
            if (backendReady) {
                push()
                ensureInitialRefresh()
            } else {
                initialRefreshBackend = null
            }
        }
        function push() {
            const b = root.backend
            if (!b || b.ready === false || typeof b.setFilter !== "function") return
            b.setFilter({
                searchText: searchText,
                category: category,
                installState: installState,
                showUnavailable: showUnavailable
            })
        }
        onSearchTextChanged: push()
        onCategoryChanged: push()
        onInstallStateChanged: push()
        onShowUnavailableChanged: push()

        // A current app opens; any other shows its details, what installing,
        // upgrading or reinstalling it brings, as the Add Application dialog did.
        function activate(name, repositoryUrl, current) {
            if (current) root.openRequested(name)
            else showDetails(name, repositoryUrl)
        }

        // Calls the backend, and says it if the backend refuses.
        function ask(method, request, failedTitle, done) {
            const call = root.backend && typeof root.backend[method] === "function"
                       ? root.backend[method](request) : null
            if (call && typeof call.then === "function")
                call.then(done || (() => {}), error => root.refused(failedTitle, error))
        }
        function install(name, repositoryUrl) {
            ask("requestInstall", { name: name, repositoryUrl: repositoryUrl || "" }, qsTr("Couldn't install %1").arg(name))
        }
        function uninstall(name, repositoryUrl) {
            ask("requestUninstall", { name: name, repositoryUrl: repositoryUrl || "" }, qsTr("Couldn't uninstall %1").arg(name))
        }

        // The details last asked for: an answer to an older question changes nothing.
        property int question: 0
        function showDetails(name, repositoryUrl) {
            const mine = ++question
            ask("showDetails", { name: name, repositoryUrl: repositoryUrl || "" }, qsTr("Couldn't show %1").arg(name),
                answer => { if (mine === d.question) root.details = answer })
        }
        // The list changed under the open details: installed, removed, asked for. Asked again rather than taken from the
        // list, where the filters may hide the app; one that is nowhere any more closes them.
        function readDetailsAgain() {
            if (!root.detailsOpen || !root.backend) return
            const mine = ++question
            const row = root.details.row
            const call = root.backend.showDetails({ name: row.name, repositoryUrl: row.repositoryUrl })
            if (call && typeof call.then === "function")
                call.then(answer => { if (mine === d.question) root.details = answer },
                          () => { if (mine === d.question) detailsPanel.panelOpen = false })
        }
        function closeDetails() {
            ++question
            if (!root.detailsOpen) return
            root.details = null
            if (root.backend) root.backend.closeDetails()
        }

        // Left for another section or app: the details close, and
        // the search empties.
        function leave() {
            detailsPanel.panelOpen = false
            header.searchItem.text = ""
            header.closeSearch()
        }
    }

    // Left for another section or app: the host's word alone says so. A view in a process of its own draws into a window
    // that is never shown.
    onActiveChanged: if (!active) d.leave()

    onBackendChanged: {
        if (d.initialRefreshBackend !== root.backend) d.initialRefreshBackend = null
        d.push()
        d.ensureInitialRefresh()
    }
    Component.onCompleted: {
        d.push()
        d.ensureInitialRefresh()
        detailsPanel.panelOpen = root.detailsOpen
    }

    // Another app's apps.search, in the field as if typed.
    Connections {
        target: root.backend
        ignoreUnknownSignals: true
        function onSearchRequested(ev) {
            const query = ev && ev.query !== undefined ? ev.query : (typeof ev === "string" ? ev : "")
            header.openSearch(query)
        }
    }

    Connections {
        target: root.apps
        ignoreUnknownSignals: true
        function onRevisionChanged() { d.readDetailsAgain() }
    }

    color: Theme.palette.background

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Theme.pageMargin(root.width)
        spacing: Theme.spacing.xlarge

        // ─── Title and subtitle, the search on their right; on a phone a 🔍
        // at the end of the title's line ───
        LogosPageHeader {
            id: header
            objectName: "appManager.header"
            // On a phone the details are the page, under this header: a ‹
            // before the title closes them.
            canGoBack: detailsPanel.showingPanel
            onBackRequested: detailsPanel.panelOpen = false
            Layout.fillWidth: true
            title: qsTr("Applications")
            subtitle: qsTr("Install and manage applications.")
            // On a phone it would only say the title again.
            subtitleOnPhone: false
            // Nothing to search over the details on a phone.
            searchEnabled: !detailsPanel.showingPanel
            searchPlaceholder: qsTr("Search apps…")
            searchShortcutHint: searchShortcut.nativeText
            searchWidth: 605
            searchItem.objectName: "appManager.searchField"
        }

        // ⌘K focuses + selects the search.
        Shortcut {
            id: searchShortcut
            objectName: "appManager.searchShortcut"
            sequence: "Ctrl+K"
            context: Qt.WindowShortcut
            enabled: root.visible
            onActivated: header.openSearch()
        }

        // The App Manager does not show where each download comes from, so
        // Logos Storage being down while GitHub covers for it is not news here.
        LogosNotice {
            id: downloadNotice
            objectName: "appManager.downloadNotice"
            readonly property var notice: root.backend
                ? Downloads.downloadNotice(root.backend.online !== false,
                                           root.backend.downloadSource || "",
                                           root.backend.storageState || "", false)
                : null
            Layout.fillWidth: true
            shown: notice !== null
            severity: !notice ? LogosNotice.Info
                    : notice.severity === "error" ? LogosNotice.Error
                    : notice.severity === "warning" ? LogosNotice.Warning
                    : LogosNotice.Info
            title: notice ? notice.title : ""
            message: notice ? notice.message : ""
        }

        // Published packages are portable, so a dev build lists them all as
        // unavailable; this says why, once.
        LogosNotice {
            id: devBuildNotice
            objectName: "appManager.devBuildNotice"
            readonly property var notice: Availability.devBuildNotice(d.hostVariant)
            Layout.fillWidth: true
            closable: true
            shown: notice !== null
            severity: LogosNotice.Info
            title: notice ? notice.title : ""
            message: notice ? notice.message : ""
        }

        LogosSidebarLayout {
            id: body
            objectName: "appManager.body"
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: Theme.spacing.medium

            side: LogosListView {
                id: categoriesList

                model: d.categories
                currentIndex: d.categoryIndex

                header: LogosText {
                    width: categoriesList.width
                    topPadding: Theme.spacing.tiny
                    bottomPadding: Theme.spacing.tiny
                    text: qsTr("Categories")
                    font.pixelSize: Theme.typography.subtitleText
                    font.weight: Theme.typography.weightRegular
                    color: Theme.palette.text
                }

                delegate: LogosItemDelegate {
                    id: cell
                    objectName: "appManager.category." + modelData
                    width: ListView.view.width
                    text: modelData
                    highlighted: ListView.isCurrentItem
                    radius: Theme.spacing.radiusLarge
                    highlightColor: Theme.palette.backgroundButton
                    hoverColor: "transparent"
                    textColor: (cell.highlighted || cell.hovered)
                                   ? Theme.palette.text
                                   : Theme.palette.textTertiary
                    onClicked: d.category = modelData
                }
            }

            // An app's details, a card beside the apps as Package Manager
            // shows a package's, closed by its ✕; on a phone the page, under
            // the side panel's "‹ Applications", the one way back.
            LogosSidePanel {
                id: detailsPanel
                objectName: "appManager.detailsPanel"
                anchors.fill: parent
                // Wide enough for the version, its date and size on one line.
                panelWidth: 400
                spacing: Theme.spacing.medium
                divider: false
                // The way back is the page header's: no bar of its own.
                backInHost: true
                onPanelOpenChanged: if (!panelOpen) d.closeDetails()

                panel: AppDetailsPanel {
                    showHeader: !detailsPanel.showingPanel
                    sandboxImages: root.sandboxImages
                    details: root.details || ({})
                    hostVariant: d.hostVariant
                    onCloseRequested: detailsPanel.panelOpen = false
                    onOpenRequested: (name) => root.openRequested(name)
                    onInstallRequested: (name, repositoryUrl) => d.install(name, repositoryUrl)
                    onUninstallRequested: (name, repositoryUrl) => d.uninstall(name, repositoryUrl)
                }

                // ─── Apps panel ───
                content: Rectangle {
                    color: Theme.palette.surfaceRaised
                    radius: Theme.spacing.radiusXlarge
                    clip: true

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.topMargin: Theme.spacing.medium
                        anchors.bottomMargin: Theme.spacing.medium
                        spacing: Theme.spacing.medium

                        AppManagerPanelHeader {
                            id: panelHeader
                            objectName: "appManager.panelHeader"
                            Layout.fillWidth: true
                            Layout.leftMargin: Theme.spacing.medium
                            Layout.rightMargin: Theme.spacing.medium

                            loading: root.loading
                            viewMode: d.viewMode
                            showUnavailable: d.showUnavailable
                            showCategoryPicker: !body.sideShown
                            categories: d.categories
                            categoryIndex: d.categoryIndex
                            onCategorySelected: (index) => d.category = d.categories[index] || "All"
                            onReloadClicked: if (root.backend) root.backend.refresh()
                            onRepositoriesClicked: root.repositoriesRequested()
                            onViewModeChangeRequested: (mode) => d.viewMode = mode
                            onShowUnavailableRequested: (show) => d.showUnavailable = show
                        }

                        LogosStateView {
                            objectName: "appManager.loadErrorView"
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            visible: d.loadFailed
                            title: qsTr("Couldn't load the apps")
                            message: d.loadFailed ? qsTr("Couldn't read %1.").arg(root.backend.loadError) : ""
                            rightActions: [
                                LogosButton {
                                    objectName: "appManager.loadErrorView.retry"
                                    text: qsTr("Try again")
                                    onClicked: if (root.backend) root.backend.refresh()
                                }
                            ]
                        }

                        // An empty list of apps or none, and nothing installed
                        // from a file to show instead.
                        LogosStateView {
                            objectName: "appManager.noReposView"
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            visible: d.noCatalogue || d.emptyCatalog === "noRepositories"
                            title: qsTr("No apps to install yet")
                            message: qsTr("Add the offline catalogue in Basecamp's settings.")
                            rightActions: [
                                LogosButton {
                                    objectName: "appManager.noReposView.manage"
                                    text: qsTr("Manage Repositories")
                                    onClicked: root.repositoriesRequested()
                                }
                            ]
                        }

                        LogosStateView {
                            objectName: "appManager.repositoriesOffView"
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            visible: d.emptyCatalog === "repositoriesOff"
                            title: qsTr("All repositories are turned off")
                            message: qsTr("Turn one on to browse and install apps.")
                            rightActions: [
                                LogosButton {
                                    objectName: "appManager.repositoriesOffView.manage"
                                    text: qsTr("Manage Repositories")
                                    onClicked: root.repositoriesRequested()
                                }
                            ]
                        }

                        // A repository whose own address couldn't be read has
                        // nothing in the catalog: not "nothing for this platform".
                        LogosStateView {
                            objectName: "appManager.unreachableView"
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            visible: d.emptyCatalog === "unreachable"
                            title: qsTr("Couldn't reach the repositories")
                            message: qsTr("Couldn't read %1. Check your connection, then try again.")
                                         .arg(d.unreachableRepositories.join(", "))
                            rightActions: [
                                LogosButton {
                                    objectName: "appManager.unreachableView.retry"
                                    text: qsTr("Try again")
                                    onClicked: if (root.backend) root.backend.refresh()
                                }
                            ]
                        }

                        LogosStateView {
                            objectName: "appManager.noAppsView"
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            visible: d.emptyCatalog === "noApps"
                            title: qsTr("No apps in your repositories")
                            message: qsTr("The repositories turned on publish no apps yet.")
                            rightActions: [
                                LogosButton {
                                    objectName: "appManager.noAppsView.manage"
                                    text: qsTr("Manage Repositories")
                                    onClicked: root.repositoriesRequested()
                                }
                            ]
                        }

                        Flickable {
                            id: gridScroll
                            objectName: "appManager.scroll"
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            visible: !d.readFailed && d.emptyCatalog === ""
                            clip: true
                            contentWidth: width
                            contentHeight: listColumn.implicitHeight
                            boundsBehavior: Flickable.StopAtBounds

                            ScrollBar.vertical: LogosScrollBar {
                                policy: ScrollBar.AsNeeded
                                rightPadding: Theme.spacing.tiny
                            }

                            ColumnLayout {
                                id: listColumn
                                x: Theme.spacing.medium
                                // Hidden, the area is 0 wide: tiles laid out below
                                // 0 never settle, and the view hangs.
                                width: Math.max(0, gridScroll.width - 2 * Theme.spacing.medium)
                                spacing: 0

                                AppTiles {
                                    id: tiles
                                    objectName: "appManager.list"
                                    Layout.fillWidth: true
                                    model: root.apps
                                    sandboxImages: root.sandboxImages
                                    viewMode: d.viewMode
                                    onAppClicked: (name, repositoryUrl, current) =>
                                        d.activate(name, repositoryUrl, current)
                                    onOpenRequested: (name) => root.openRequested(name)
                                    onDetailsRequested: (name, repositoryUrl) => d.showDetails(name, repositoryUrl)
                                    onInstallRequested: (name, repositoryUrl) => d.install(name, repositoryUrl)
                                    onUninstallRequested: (name, repositoryUrl) => d.uninstall(name, repositoryUrl)
                                }

                                // Every section hides itself when the search
                                // matches nothing: say so instead of a blank panel.
                                LogosStateView {
                                    objectName: "appManager.emptyView"
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: gridScroll.height
                                    visible: d.emptyList === "search"
                                    title: qsTr("No apps match your search.")
                                    message: qsTr("Try a different search term.")
                                }

                                // A category or install state that leaves nothing.
                                LogosStateView {
                                    objectName: "appManager.noMatchView"
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: gridScroll.height
                                    visible: d.emptyList === "filters"
                                    title: qsTr("No apps match these filters.")
                                    rightActions: [
                                        LogosButton {
                                            objectName: "appManager.noMatchView.clear"
                                            text: qsTr("Clear filters")
                                            onClicked: {
                                                d.category = "All"
                                                panelHeader.installStateIndex = 0
                                            }
                                        }
                                    ]
                                }

                                LogosStateView {
                                    objectName: "appManager.noneForPlatformView"
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: gridScroll.height
                                    visible: d.emptyList === "platform"

                                    readonly property var words: Availability.nothingForThisPlatform(
                                        d.hostVariant.startsWith("unknown") ? "" : d.hostVariant)
                                    title: words.title
                                    message: words.subtitle
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // While there is no app to show yet. With a list the page stays as it is: the backend reads it again by itself, after every
    // install and every removal. This never takes a click, as what it would do with one is nothing, without a word.
    Control {
        objectName: "appManager.loadingOverlay"
        anchors.fill: parent
        visible: root.loading && d.appCount === 0
        z: 1
        padding: 0
        background: Rectangle { color: Theme.colors.getColor(Theme.palette.background, 0.65) }
        contentItem: Item {
            LogosSpinner {
                anchors.centerIn: parent
                implicitWidth: 36
                implicitHeight: 36
                running: parent.visible
            }
        }
    }
}
