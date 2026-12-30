import QtQuick
import QtTest

import Logos.Theme

import "../../qml"
import "../../qml/Types.js" as Types
import "Rows.js" as Rows

// The App Manager's page on a stand-in backend: the filters it pushes, what a
// tile and its menu ask for, and its empty states.
TestCase {
    id: testCase
    name: "AppManagerView"
    width: 1280
    height: 800
    // Input can't reach anything in an invisible TestCase, the default.
    visible: true
    when: windowShown

    property var backend: null

    Component { id: fakeComp; FakeBackend {} }
    Component { id: modelComp; ListModel {} }
    Component { id: viewComp; AppManagerView {} }
    SignalSpy { id: openSpy; signalName: "openRequested" }
    SignalSpy { id: reposSpy; signalName: "repositoriesRequested" }
    SignalSpy { id: refusedSpy; signalName: "refused" }
    // The apps as the view host's model of the backend's rows: it says when the backend sent others.
    Component {
        id: revisedComp
        ListModel {
            signal revisionChanged()
        }
    }

    function init() {
        failOnWarning(/Binding loop/)
        backend = fakeComp.createObject(testCase)
    }

    function cleanup() {
        // A test that hid the window and failed before showing it again.
        if (!testCase.Window.window.visible) testCase.Window.window.show()
        backend.destroy()
        backend = null
    }

    function makeView(rows) {
        const model = createTemporaryObject(revisedComp, testCase)
        Rows.fill(model, rows || [])
        let apps = 0
        for (const r of rows || []) if (!r.sectionHeader) ++apps
        backend.visibleApps = apps
        backend.rows = rows || []
        const view = createTemporaryObject(viewComp, testCase, {
            width: testCase.width, height: testCase.height, backend: backend, apps: model,
        })
        verify(view)
        openSpy.target = view
        openSpy.clear()
        reposSpy.target = view
        reposSpy.clear()
        refusedSpy.target = view
        refusedSpy.clear()
        waitForRendering(view)
        return view
    }

    // The backend sends other rows, as after an install.
    function send(view, rows) {
        backend.rows = rows
        Rows.fill(view.apps, rows)
        view.apps.revisionChanged()
    }

    function openMenu(view, name) {
        const tile = find(view, "appManager.app." + name)
        mouseClick(tile, tile.width / 2, tile.height / 2, Qt.RightButton)
        const menu = menuOf(tile)
        tryVerify(() => menu.opened)
        return menu
    }

    function find(view, name) {
        const item = findChild(view, name)
        verify(item, name)
        return item
    }

    function twoSections() {
        return [Rows.section(Rows.repo, "Logos"),
                Rows.app("wallet_ui", { displayName: "Wallet" }),
                Rows.installed("chat_ui", { displayName: "Chat" }),
                Rows.section("local", "Offline catalogue"),
                Rows.installed("scratch_ui", Rows.offline())]
    }

    // ── The list ─────────────────────────────────────────────────────────────

    function test_sections_and_their_apps_are_shown() {
        const view = makeView(twoSections())
        find(view, "appManager.section." + Rows.repo)
        find(view, "appManager.section.local")
        find(view, "appManager.app.wallet_ui")
        find(view, "appManager.app.scratch_ui")
        compare(find(view, "appManager.noReposView").visible, false)
        compare(find(view, "appManager.emptyView").visible, false)
        compare(find(view, "appManager.noneForPlatformView").visible, false)
    }

    // ── The filters live in the backend ──────────────────────────────────────

    function test_the_filters_are_pushed_to_the_backend() {
        const view = makeView(twoSections())
        view.applySearch("wal")
        tryCompare(backend, "searchText", "wal")

        mouseClick(find(view, "appManager.category.Chat"))
        compare(backend.category, "Chat")

        find(view, "appManager.stateTabs").currentIndex = 1
        compare(backend.installState, 1)

        find(view, "appManager.panelHeader").showUnavailableRequested(true)
        compare(backend.showUnavailable, true)

        mouseClick(find(view, "appManager.reloadButton"))
        compare(backend.called("refresh").length, 1)
    }

    // Another app's apps.search lands in the field, and so in the backend.
    function test_a_search_asked_for_is_typed_in() {
        const view = makeView(twoSections())
        backend.searchRequested({ query: "chat" })
        compare(find(view, "appManager.searchField").text, "chat")
        tryCompare(backend, "searchText", "chat")
    }

    function test_a_category_the_catalog_lost_is_no_filter() {
        const view = makeView(twoSections())
        mouseClick(find(view, "appManager.category.Wallet"))
        compare(backend.category, "Wallet")
        backend.categories = ["All", "Chat"]
        compare(backend.category, "All")
    }

    // ── What a tile asks for ─────────────────────────────────────────────────

    // As the Add Application dialog did: what installing it brings, first.
    function test_clicking_an_app_not_installed_shows_its_details() {
        const view = makeView(twoSections())
        mouseClick(find(view, "appManager.app.wallet_ui"))
        compare(backend.called("details"), ["details wallet_ui " + Rows.repo])
        compare(backend.called("install").length, 0)
        compare(openSpy.count, 0)
    }

    function test_details_open_beside_the_apps_and_close() {
        const view = makeView(twoSections())
        const panel = find(view, "appManager.detailsPanel")
        compare(panel.panelOpen, false)
        mouseClick(find(view, "appManager.app.wallet_ui"))
        verify(panel.panelOpen)
        waitForRendering(view)
        verify(panel.beside, "beside the apps on a desktop")
        verify(find(view, "appManager.list").visible, "the apps stay")
        compare(find(view, "appManager.details.name").text, "Wallet")
        mouseClick(find(view, "appManager.details.action"))
        compare(backend.called("install"), ["install wallet_ui " + Rows.repo])
        mouseClick(find(view, "appManager.details.close"))
        compare(backend.called("closeDetails").length, 1)
        compare(panel.panelOpen, false)
    }

    // An app of the offline catalogue has no repository's address. Its details had no button, and its menu no Install.
    function test_an_app_of_the_offline_catalogue_is_installed() {
        const view = makeView([Rows.section("local", "Offline catalogue"), Rows.app("notes_ui", Rows.offline())])
        mouseClick(find(view, "appManager.app.notes_ui"))
        waitForRendering(view)
        const action = find(view, "appManager.details.action")
        verify(action.visible)
        compare(action.text, "Install")
        mouseClick(action)
        compare(backend.called("install"), ["install notes_ui "])
        menuItem(openMenu(view, "notes_ui"), "appContextMenu.install").triggered()
        compare(backend.called("install").length, 2)
    }

    // From the click on Install to the click on Uninstall with the details open all the while. They kept the row they were opened
    // with, so an installed app still said "Install".
    function test_open_details_follow_the_app() {
        const section = Rows.section("local", "Offline catalogue")
        const view = makeView([section, Rows.app("notes_ui", Rows.offline())])
        mouseClick(find(view, "appManager.app.notes_ui"))
        waitForRendering(view)
        const action = find(view, "appManager.details.action")

        send(view, [section, Rows.app("notes_ui", Rows.offline({ requestState: 1 }))])
        compare(action.text, "Waiting for Basecamp")
        compare(action.enabled, false)

        send(view, [section, Rows.installed("notes_ui", Rows.offline())])
        compare(action.visible, false)
        waitForRendering(view)
        mouseClick(find(view, "appManager.details.open"))
        compare(openSpy.count, 1)
        mouseClick(find(view, "appManager.details.uninstall"))
        compare(backend.called("uninstall"), ["uninstall notes_ui "])

        send(view, [section, Rows.app("notes_ui", Rows.offline())])
        compare(action.text, "Install")
        verify(action.enabled)
        compare(find(view, "appManager.details.uninstall").visible, false)
    }

    // The filters may take the app from the list: the details still follow it.
    function test_open_details_follow_an_app_that_the_filters_hide() {
        const view = makeView(twoSections())
        mouseClick(find(view, "appManager.app.wallet_ui"))
        backend.rows = [Rows.installed("wallet_ui")]
        Rows.fill(view.apps, [])
        view.apps.revisionChanged()
        compare(find(view, "appManager.details.action").visible, false)
        verify(find(view, "appManager.details.uninstall").visible)
    }

    // Installed from a file and removed, an app is in no list any more.
    function test_the_details_of_an_app_that_is_gone_close() {
        const view = makeView([Rows.section("local", "Installed, not in a catalogue"),
                               Rows.installed("scratch_ui", Rows.offline())])
        menuItem(openMenu(view, "scratch_ui"), "appContextMenu.details").triggered()
        verify(find(view, "appManager.detailsPanel").panelOpen)
        send(view, [])
        compare(find(view, "appManager.detailsPanel").panelOpen, false)
        compare(refusedSpy.count, 0, "nobody asked for them")
    }

    // Two apps clicked one after the other, the first one's answer last.
    function test_a_late_answer_does_not_replace_the_details_asked_for_since() {
        const view = makeView(twoSections())
        backend.held = []
        mouseClick(find(view, "appManager.app.wallet_ui"))
        menuItem(openMenu(view, "chat_ui"), "appContextMenu.details").triggered()
        const [wallet, chat] = backend.held
        chat()
        wallet()
        compare(find(view, "appManager.details.name").text, "Chat")
        // Nor does one open what was closed meanwhile.
        backend.held = []
        view.apps.revisionChanged()
        mouseClick(find(view, "appManager.details.close"))
        backend.held[0]()
        compare(find(view, "appManager.detailsPanel").panelOpen, false)
    }

    // What the backend refuses is said. It was not: the click did nothing.
    function test_a_refusal_is_said_data() {
        return [{ tag: "install", app: "wallet_ui", item: "appContextMenu.install", title: "Couldn't install wallet_ui" },
                { tag: "uninstall", app: "chat_ui", item: "appContextMenu.uninstall", title: "Couldn't uninstall chat_ui" },
                { tag: "details", app: "wallet_ui", item: "appContextMenu.details", title: "Couldn't show wallet_ui" }]
    }
    function test_a_refusal_is_said(data) {
        const view = makeView(twoSections())
        backend.refusal = { code: "not-connected", message: "no Package Manager" }
        menuItem(openMenu(view, data.app), data.item).triggered()
        compare(refusedSpy.count, 1)
        compare(refusedSpy.signalArguments[0][0], data.title)
        compare(refusedSpy.signalArguments[0][1].message, "no Package Manager")
        compare(find(view, "appManager.detailsPanel").panelOpen, false)
    }

    // Beside the apps on a desktop, the details have room for a long version,
    // its date and size on one line, as the Add Application dialog had them.
    function test_the_details_beside_the_apps_fit_a_long_version_on_one_line() {
        const view = makeView([Rows.section(Rows.repo, "Logos"),
                               Rows.app("wallet_ui", { version: "0.3.0-features", releaseDate: "2026-11-25T15:07:03Z",
                                                       sizeBytes: "145434415" })])
        mouseClick(find(view, "appManager.app.wallet_ui"))
        waitForRendering(view)
        verify(find(view, "appManager.detailsPanel").beside)
        const middle = (item) => item.mapToItem(view, 0, item.height / 2).y
        const version = find(view, "appManager.details.version")
        compare(version.text, "Version 0.3.0-features")
        for (const name of ["appManager.details.released", "appManager.details.size"]) {
            const item = find(view, name)
            verify(item.text.length > 0, name)
            verify(!item.truncated, name + " fits")
            fuzzyCompare(middle(item), middle(version), 1)
        }
    }

    // Left for another section or app, it starts afresh: the details closed,
    // their picks forgotten, the search empty.
    function test_leaving_closes_the_details_and_clears_the_search() {
        const view = makeView(twoSections())
        mouseClick(find(view, "appManager.app.wallet_ui"))
        const panel = find(view, "appManager.detailsPanel")
        verify(panel.panelOpen)
        view.applySearch("wal")
        compare(backend.searchText, "wal")
        view.active = false
        compare(backend.called("closeDetails").length, 1)
        compare(panel.panelOpen, false)
        compare(backend.searchText, "")
        compare(find(view, "appManager.searchField").text, "")
        view.active = true
        waitForRendering(view)
        compare(panel.panelOpen, false)
    }

    // On Linux the view has a process of its own, and there a window that is never shown. The host's word is what counts.
    function test_leaving_is_the_hosts_word_and_not_the_windows() {
        const view = makeView(twoSections())
        const win = view.Window.window
        win.hide()
        view.applySearch("wal")
        compare(backend.searchText, "wal")
        view.active = false
        compare(backend.searchText, "", "left")
        win.show()
    }

    // On a phone the details are the page, under the page's own header: a ‹
    // before the title, which moves right for it but never up or down; no
    // bar of the side panel's, nor its hairline, and the details where the
    // apps were.
    function test_on_a_phone_the_page_header_is_the_way_back() {
        const model = createTemporaryObject(modelComp, testCase)
        Rows.fill(model, twoSections())
        backend.rows = twoSections()
        const view = createTemporaryObject(viewComp, testCase, {
            width: 390, height: testCase.height, backend: backend, apps: model,
        })
        waitForRendering(view)
        const header = find(view, "appManager.header")
        const at = (item) => { const p = item.mapToItem(view, 0, 0); return [p.x, p.y] }
        const title = at(header.titleItem)
        const height = header.height
        view.applySearch("wal")
        mouseClick(find(view, "appManager.app.wallet_ui"))
        waitForRendering(view)
        const panel = find(view, "appManager.detailsPanel")
        verify(panel.showingPanel)
        compare(panel.headerItem.visible, false, "no bar of the side panel's own")
        compare(at(header.titleItem)[1], title[1], "not up or down")
        verify(at(header.titleItem)[0] > title[0], "after the ‹")
        compare(header.titleItem.text, "Applications")
        compare(header.height, height)
        compare(header.searchItem.visible, false)
        verify(header.backIconItem.visible)
        verify(at(header.backIconItem)[0] < at(header.titleItem)[0], "before the title")
        compare(header.searchItem.text, "wal", "the query kept for the list")
        fuzzyCompare(panel.panelPaneItem.mapToItem(view, 0, 0).y,
                     panel.contentPaneItem.mapToItem(view, 0, 0).y, 0.5, "where the apps were")
        mouseClick(header.backButtonItem)
        compare(panel.panelOpen, false)
        compare(backend.called("closeDetails").length, 1)
        verify(header.searchItem.visible)
        compare(backend.searchText, "wal", "the list searched again")
        compare(header.backIconItem.visible, false)
        waitForRendering(view)
        compare(at(header.titleItem), title)
    }

    // Its tile says Reinstall: a click shows that, as the Add Application
    // dialog did, rather than opening the app as it is.
    function test_clicking_an_installed_app_with_a_change_pending_shows_its_details() {
        const view = makeView([Rows.section(Rows.repo, "Logos"),
                               Rows.installed("storage_ui", {
                                   installStatus: Types.InstallStatus.DifferentHash,
                                   rowAction: Types.RowAction.Reinstall })])
        const tile = find(view, "appManager.app.storage_ui")
        mouseClick(tile)
        compare(backend.called("details"), ["details storage_ui " + Rows.repo])
        compare(openSpy.count, 0)

        // Its menu's Open still opens it as it is.
        mouseClick(tile, tile.width / 2, tile.height / 2, Qt.RightButton)
        const menu = menuOf(tile)
        tryVerify(() => menu.opened)
        menuItem(menu, "appContextMenu.open").triggered()
        compare(openSpy.count, 1)
        compare(openSpy.signalArguments[0][0], "storage_ui")
    }

    function test_clicking_an_installed_app_opens_it() {
        const view = makeView(twoSections())
        mouseClick(find(view, "appManager.app.chat_ui"))
        compare(openSpy.count, 1)
        compare(openSpy.signalArguments[0][0], "chat_ui")
        compare(backend.called("install").length, 0)
    }

    function menuOf(tile) {
        for (let i = 0; i < tile.data.length; ++i)
            if (typeof tile.data[i].openFor === "function") return tile.data[i]
        return null
    }

    function menuItem(menu, name) {
        for (let i = 0; i < menu.count; ++i)
            if (menu.itemAt(i).objectName === name) return menu.itemAt(i)
        return null
    }

    function test_the_menu_shows_details_and_uninstalls() {
        const view = makeView(twoSections())
        const tile = find(view, "appManager.app.chat_ui")
        mouseClick(tile, tile.width / 2, tile.height / 2, Qt.RightButton)
        const menu = menuOf(tile)
        tryVerify(() => menu.opened)
        menuItem(menu, "appContextMenu.details").triggered()
        compare(backend.called("details"), ["details chat_ui " + Rows.repo])

        mouseClick(tile, tile.width / 2, tile.height / 2, Qt.RightButton)
        tryVerify(() => menu.opened)
        menuItem(menu, "appContextMenu.uninstall").triggered()
        compare(backend.called("uninstall"), ["uninstall chat_ui " + Rows.repo])
    }

    function test_an_app_not_installed_has_details_and_install() {
        const view = makeView(twoSections())
        const tile = find(view, "appManager.app.wallet_ui")
        mouseClick(tile, tile.width / 2, tile.height / 2, Qt.RightButton)
        const menu = menuOf(tile)
        tryVerify(() => menu.opened)
        verify(menuItem(menu, "appContextMenu.details").visible, "details before it is installed")
        compare(menuItem(menu, "appContextMenu.open").visible, false)
        menuItem(menu, "appContextMenu.install").triggered()
        compare(backend.called("install"), ["install wallet_ui " + Rows.repo])
    }

    // The menu offers what the backend does: no Install with nothing for this
    // platform, nor while an install of it runs.
    function test_the_menu_offers_no_install_the_backend_would_refuse() {
        const view = makeView([Rows.section(Rows.repo, "Logos"),
                               Rows.app("mac_ui", { rowAction: Types.RowAction.NotAvailable }),
                               Rows.app("wallet_ui", { installStatus: Types.InstallStatus.Installing,
                                                       installStage: Types.InstallStage.Downloading,
                                                       rowAction: Types.RowAction.NoOp })])
        for (const name of ["mac_ui", "wallet_ui"]) {
            const tile = find(view, "appManager.app." + name)
            mouseClick(tile, tile.width / 2, tile.height / 2, Qt.RightButton)
            const menu = menuOf(tile)
            tryVerify(() => menu.opened)
            compare(menuItem(menu, "appContextMenu.install").visible, false, name)
            verify(menuItem(menu, "appContextMenu.details").visible, name)
            menu.close()
            tryVerify(() => !menu.visible)
        }
    }

    // Asked for once: neither again nor the other way round while Basecamp has a request about it.
    function test_the_menu_asks_nothing_more_while_a_request_is_with_basecamp() {
        const view = makeView([Rows.section(Rows.repo, "Logos"), Rows.app("wallet_ui", { requestState: 1 }),
                               Rows.installed("chat_ui", { requestState: 1 })])
        const menu = openMenu(view, "wallet_ui")
        compare(menuItem(menu, "appContextMenu.install").visible, false)
        menu.close()
        tryVerify(() => !menu.visible)
        const other = openMenu(view, "chat_ui")
        compare(menuItem(other, "appContextMenu.uninstall").enabled, false)
        verify(menuItem(other, "appContextMenu.open").enabled)
    }

    // Being removed, it doesn't open: not from the menu, nor by a click,
    // which shows its details instead. Waiting its turn, it still opens.
    function test_an_app_being_removed_does_not_open() {
        const view = makeView([Rows.section(Rows.repo, "Logos"),
            Rows.installed("chat_ui", { installStage: Types.InstallStage.Uninstalling }),
            Rows.installed("notes_ui", { installStage: Types.InstallStage.UninstallQueued })])
        const removing = find(view, "appManager.app.chat_ui")
        mouseClick(removing, removing.width / 2, removing.height / 2, Qt.RightButton)
        let menu = menuOf(removing)
        tryVerify(() => menu.opened)
        compare(menuItem(menu, "appContextMenu.open").enabled, false)
        menu.close()
        tryVerify(() => !menu.visible)
        mouseClick(removing, removing.width / 2, removing.height / 2)
        compare(openSpy.count, 0)
        compare(backend.called("details"), ["details chat_ui " + Rows.repo])
        const waiting = find(view, "appManager.app.notes_ui")
        mouseClick(waiting, waiting.width / 2, waiting.height / 2, Qt.RightButton)
        menu = menuOf(waiting)
        tryVerify(() => menu.opened)
        verify(menuItem(menu, "appContextMenu.open").enabled)
    }

    // Downloaded is still the install: Uninstall waits it out, as the
    // backend does.
    function test_uninstall_waits_out_a_downloaded_install() {
        const view = makeView([Rows.section(Rows.repo, "Logos"),
                               Rows.installed("chat_ui", { installStage: Types.InstallStage.Downloaded })])
        const tile = find(view, "appManager.app.chat_ui")
        mouseClick(tile, tile.width / 2, tile.height / 2, Qt.RightButton)
        const menu = menuOf(tile)
        tryVerify(() => menu.opened)
        const uninstall = menuItem(menu, "appContextMenu.uninstall")
        verify(uninstall.visible)
        compare(uninstall.enabled, false)
    }

    // An uninstall approved for its turn (basecamp#593): asked for once, and
    // the app still opens till then.
    function test_an_uninstall_waiting_its_turn_is_asked_for_once() {
        const queued = Types.InstallStage.UninstallQueued
        const view = makeView([Rows.section(Rows.repo, "Logos"),
                               Rows.installed("chat_ui", { installStage: queued })])
        const tile = find(view, "appManager.app.chat_ui")
        mouseClick(tile, tile.width / 2, tile.height / 2, Qt.RightButton)
        const menu = menuOf(tile)
        tryVerify(() => menu.opened)
        compare(menuItem(menu, "appContextMenu.uninstall").enabled, false)
        verify(menuItem(menu, "appContextMenu.open").visible)
        verify(menuItem(menu, "appContextMenu.open").enabled)
    }

    // On disk but missing a package it needs, it isn't installed: Install
    // brings what it lacks, and it can still be removed.
    function test_an_app_missing_a_package_offers_install_and_uninstall() {
        const view = makeView([Rows.section(Rows.repo, "Logos"),
                               Rows.app("wallet_ui", { canUninstall: true, installedVersion: "1.0.0" })])
        const tile = find(view, "appManager.app.wallet_ui")
        mouseClick(tile, tile.width / 2, tile.height / 2, Qt.RightButton)
        const menu = menuOf(tile)
        tryVerify(() => menu.opened)
        compare(menuItem(menu, "appContextMenu.open").visible, false)
        verify(menuItem(menu, "appContextMenu.install").visible)
        const uninstall = menuItem(menu, "appContextMenu.uninstall")
        verify(uninstall.visible)
        verify(uninstall.enabled)
        uninstall.triggered()
        compare(backend.called("uninstall"), ["uninstall wallet_ui " + Rows.repo])
    }

    // Its uninstall approved, an app on disk that lacks a package isn't
    // offered Install either: the backend would refuse it, so the click did
    // nothing.
    function test_an_app_being_removed_is_not_offered_install() {
        const queued = Types.InstallStage.UninstallQueued
        const view = makeView([Rows.section(Rows.repo, "Logos"),
                               Rows.app("wallet_ui", { canUninstall: true, installedVersion: "1.0.0",
                                                       installStage: queued })])
        const tile = find(view, "appManager.app.wallet_ui")
        mouseClick(tile, tile.width / 2, tile.height / 2, Qt.RightButton)
        const menu = menuOf(tile)
        tryVerify(() => menu.opened)
        compare(menuItem(menu, "appContextMenu.install").visible, false)
        compare(menuItem(menu, "appContextMenu.uninstall").enabled, false)
    }

    // An open menu follows its app: opened while its uninstall waited, it
    // doesn't open the app once that begins, and offers Uninstall again if
    // it's called off. It kept what it read when it opened.
    function test_an_open_menu_follows_its_app_data() {
        return [{ tag: "grid", mode: "grid" }, { tag: "list", mode: "list" }]
    }
    function test_an_open_menu_follows_its_app(data) {
        const queued = Types.InstallStage.UninstallQueued
        const view = makeView([Rows.section(Rows.repo, "Logos"),
                               Rows.installed("chat_ui", { installStage: queued })])
        if (data.mode === "list") {
            find(view, "appManager.panelHeader").viewModeChangeRequested("list")
            waitForRendering(view)
        }
        const tile = find(view, "appManager.app.chat_ui")
        mouseClick(tile, tile.width / 2, tile.height / 2, Qt.RightButton)
        const menu = menuOf(tile)
        tryVerify(() => menu.opened)
        const open = menuItem(menu, "appContextMenu.open")
        const uninstall = menuItem(menu, "appContextMenu.uninstall")
        verify(open.enabled)
        compare(uninstall.enabled, false)
        view.apps.setProperty(1, "installStage", Types.InstallStage.Uninstalling)
        compare(open.enabled, false)
        view.apps.setProperty(1, "installStage", Types.InstallStage.None)
        verify(open.enabled)
        verify(uninstall.enabled)
    }

    // The menu opens the app as it is while an install of it runs; the
    // details hide their Open meanwhile, and a click shows them.
    function test_the_menu_opens_an_app_while_it_installs() {
        const view = makeView([Rows.section(Rows.repo, "Logos"),
                               Rows.installed("chat_ui", { installStatus: Types.InstallStatus.Installing,
                                                           installStage: Types.InstallStage.Downloading })])
        const tile = find(view, "appManager.app.chat_ui")
        mouseClick(tile, tile.width / 2, tile.height / 2, Qt.RightButton)
        const menu = menuOf(tile)
        tryVerify(() => menu.opened)
        const open = menuItem(menu, "appContextMenu.open")
        verify(open.visible)
        verify(open.enabled)
        open.triggered()
        compare(openSpy.count, 1)
    }

    // A list row's trash follows the menu's rule, and says what it removes.
    function test_a_list_rows_uninstall_follows_the_menu() {
        const view = makeView([Rows.section(Rows.repo, "Logos"),
                               Rows.installed("chat_ui", { displayName: "Chat" }),
                               Rows.app("wallet_ui", { displayName: "Wallet", canUninstall: true,
                                                       installedVersion: "1.0.0" })])
        find(view, "appManager.panelHeader").viewModeChangeRequested("list")
        waitForRendering(view)
        const chat = findChild(find(view, "appManager.app.chat_ui"), "appListDelegate.uninstall")
        verify(chat.visible)
        compare(chat.Accessible.name, "Uninstall Chat")
        verify(findChild(find(view, "appManager.app.wallet_ui"), "appListDelegate.uninstall").visible)
    }

    // ── Empty states ─────────────────────────────────────────────────────────

    function test_no_repositories_offers_to_add_one() {
        backend.repositoriesTotal = 0
        backend.totalApps = 0
        const view = makeView([])
        const empty = find(view, "appManager.noReposView")
        verify(empty.visible)
        mouseClick(find(view, "appManager.noReposView.manage"))
        compare(reposSpy.count, 1)
    }

    function test_apps_installed_from_a_file_show_with_no_repository() {
        backend.repositoriesTotal = 0
        const view = makeView([Rows.section("local", "Installed, not in a catalogue"),
                               Rows.installed("scratch_ui", Rows.offline())])
        compare(find(view, "appManager.noReposView").visible, false)
        find(view, "appManager.app.scratch_ui")
    }

    function test_a_search_that_matches_nothing_says_so() {
        const view = makeView([])
        view.applySearch("zzz")
        tryVerify(() => find(view, "appManager.emptyView").visible)
        compare(find(view, "appManager.noneForPlatformView").visible, false)
    }

    function test_nothing_for_this_platform_names_it() {
        backend.availableApps = 0
        const view = makeView([])
        const none = find(view, "appManager.noneForPlatformView")
        verify(none.visible)
        verify(none.message.indexOf("linux-x86_64") >= 0, none.message)
    }

    // Not "nothing for this platform" when it is the Installed tab that is
    // empty: the filters are, and they can be cleared.
    function test_an_empty_install_state_tab_is_not_the_platform() {
        const view = makeView([])
        find(view, "appManager.stateTabs").currentIndex = 1
        compare(find(view, "appManager.noneForPlatformView").visible, false)
        verify(find(view, "appManager.noMatchView").visible)
        mouseClick(find(view, "appManager.noMatchView.clear"))
        compare(find(view, "appManager.stateTabs").currentIndex, 0)
        compare(backend.installState, 0)
    }

    function test_a_category_with_nothing_offers_to_clear_it() {
        const view = makeView([])
        mouseClick(find(view, "appManager.category.Wallet"))
        compare(backend.category, "Wallet")
        verify(find(view, "appManager.noMatchView").visible)
        compare(find(view, "appManager.noneForPlatformView").visible, false)
        mouseClick(find(view, "appManager.noMatchView.clear"))
        compare(backend.category, "All")
    }

    // A first load that failed knows nothing: not "no repositories".
    function test_a_first_load_that_failed_says_so_and_retries() {
        backend.repositoriesTotal = 0
        backend.totalApps = 0
        backend.loaded = false
        backend.loadError = "the catalog"
        const view = makeView([])
        const failed = find(view, "appManager.loadErrorView")
        verify(failed.visible)
        compare(failed.message, "Couldn't read the catalog.")
        compare(find(view, "appManager.noReposView").visible, false)
        mouseClick(find(view, "appManager.loadErrorView.retry"))
        compare(backend.called("refresh").length, 1)
        backend.loaded = true
        backend.loadError = ""
        compare(failed.visible, false)
        verify(find(view, "appManager.noReposView").visible)
    }

    // "Nothing available for this platform" was all the page said with every
    // repository turned off, or none answering.
    function test_every_repository_turned_off_says_so() {
        backend.repositoriesTotal = 2
        backend.enabledRepositories = 0
        backend.totalApps = 0
        const view = makeView([])
        verify(find(view, "appManager.repositoriesOffView").visible)
        compare(find(view, "appManager.noneForPlatformView").visible, false)
        mouseClick(find(view, "appManager.repositoriesOffView.manage"))
        compare(reposSpy.count, 1)
    }

    function test_a_repository_out_of_reach_says_so_and_retries() {
        backend.unreachableRepositories = ["Logos"]
        backend.totalApps = 0
        const view = makeView([])
        const unreachable = find(view, "appManager.unreachableView")
        verify(unreachable.visible)
        compare(unreachable.message, "Couldn't read Logos. Check your connection, then try again.")
        compare(find(view, "appManager.noneForPlatformView").visible, false)
        mouseClick(find(view, "appManager.unreachableView.retry"))
        compare(backend.called("refresh").length, 1)
    }

    function test_repositories_with_no_apps_say_so() {
        backend.totalApps = 0
        const view = makeView([])
        verify(find(view, "appManager.noAppsView").visible)
        compare(find(view, "appManager.noneForPlatformView").visible, false)
    }

    // Showing the apps this platform can't run, with no app at all, left the
    // panel blank.
    function test_showing_unavailable_apps_with_none_says_so() {
        backend.totalApps = 0
        const view = makeView([])
        find(view, "appManager.panelHeader").showUnavailableRequested(true)
        compare(backend.showUnavailable, true)
        verify(find(view, "appManager.noAppsView").visible)
    }

    // With no repository, the apps from a file are searched: a search that
    // misses says so, not "no repositories".
    function test_a_search_over_apps_from_a_file_that_misses_says_so() {
        backend.repositoriesTotal = 0
        const view = makeView([])
        view.applySearch("zzz")
        tryVerify(() => find(view, "appManager.emptyView").visible)
        compare(find(view, "appManager.noReposView").visible, false)
    }

    // The list area hidden with tiles still in it, a count come before its
    // rows: they were laid out below 0 wide, and the view hung.
    function test_a_hidden_list_with_tiles_in_it_does_not_hang() {
        backend.totalApps = 0
        const view = makeView([Rows.section(Rows.repo, "Logos"), Rows.app("wallet_ui"),
                               Rows.installed("chat_ui")])
        verify(find(view, "appManager.noAppsView").visible)
        compare(find(view, "appManager.scroll").visible, false)
        backend.totalApps = 2
        waitForRendering(view)
        verify(find(view, "appManager.scroll").visible)
        find(view, "appManager.app.wallet_ui")
    }

    // Until the catalog is read, nothing is said of what it lacks.
    function test_nothing_is_said_before_the_catalog_is_read() {
        backend.loaded = false
        backend.repositoriesTotal = 0
        backend.totalApps = 0
        const view = makeView([])
        for (const name of ["appManager.noReposView", "appManager.repositoriesOffView",
                            "appManager.unreachableView", "appManager.noAppsView",
                            "appManager.loadErrorView"])
            compare(find(view, name).visible, false, name)
        backend.loaded = true
        verify(find(view, "appManager.noReposView").visible)
    }

    // ── Notices ──────────────────────────────────────────────────────────────

    function test_downloads_that_cannot_work_say_so() {
        const view = makeView(twoSections())
        const notice = find(view, "appManager.downloadNotice")
        compare(notice.shown, false)
        backend.downloadSource = "logos"
        backend.storageState = "failed"
        compare(notice.shown, true)
        compare(notice.title, "Logos Storage isn't running")
        // Offline is not the storage's fault.
        backend.online = false
        compare(notice.shown, false)
    }

    // logos-basecamp#328: published packages are portable, so a dev build
    // lists them all as unavailable. It says it's the build, not the package.
    function test_a_dev_build_says_so() {
        backend.hostVariant = "linux-x86_64-dev"
        const view = makeView(twoSections())
        const notice = find(view, "appManager.devBuildNotice")
        verify(notice.visible)
        verify(notice.message.indexOf("#portable-builds") >= 0, notice.message)
        mouseClick(notice.closeButtonItem)
        verify(!notice.visible, "dismissed")
    }

    function test_a_portable_build_has_no_dev_build_notice() {
        const view = makeView(twoSections())
        verify(!find(view, "appManager.devBuildNotice").visible)
    }

    function test_a_dev_build_with_nothing_shown_names_the_build() {
        backend.hostVariant = "linux-x86_64-dev"
        backend.availableApps = 0
        const view = makeView([])
        const none = find(view, "appManager.noneForPlatformView")
        verify(none.visible)
        compare(none.title, "Nothing installable on a dev build")
        verify(none.message.indexOf("x86_64") < 0, none.message)
    }

    // Nothing to show yet: a spinner over the page. It takes no click, as the page under it can be used.
    function test_the_first_read_shows_a_spinner() {
        backend.totalApps = 0
        backend.repositoriesTotal = 0
        const view = makeView([])
        const overlay = find(view, "appManager.loadingOverlay")
        compare(overlay.visible, false)
        backend.loading = true
        compare(overlay.visible, true)
        mouseClick(find(view, "appManager.repositoriesButton"))
        compare(reposSpy.count, 1)
    }

    // The backend reads the list again by itself: once when an install is there, and once more when Basecamp's answer to the request
    // is. A click in that time was lost, without a word.
    function test_a_click_while_the_list_is_read_again() {
        const view = makeView([Rows.section("local", "Offline catalogue"), Rows.installed("notes_ui", Rows.offline())])
        menuItem(openMenu(view, "notes_ui"), "appContextMenu.details").triggered()
        const uninstall = find(view, "appManager.details.uninstall")
        tryVerify(() => uninstall.visible)
        waitForRendering(view)
        backend.loading = true
        verify(!find(view, "appManager.loadingOverlay").visible)
        mouseClick(uninstall)
        compare(backend.called("uninstall"), ["uninstall notes_ui "])
        mouseClick(find(view, "appManager.app.notes_ui"))
        compare(openSpy.count, 1)
    }

    // The backend sends the rows again where they are, as after an install: a press that is under way becomes a click, and an open
    // menu stays.
    function test_a_press_and_a_menu_outlast_a_new_list() {
        const rows = [Rows.section("local", "Offline catalogue"), Rows.installed("notes_ui", Rows.offline())]
        const view = makeView(rows)
        const again = () => {
            rows.forEach((row, i) => view.apps.set(i, row))
            view.apps.revisionChanged()
            wait(0)
        }
        const tile = find(view, "appManager.app.notes_ui")
        const at = tile.mapToItem(view, tile.width / 2, tile.height / 2)
        mousePress(view, at.x, at.y)
        again()
        mouseRelease(view, at.x, at.y)
        compare(openSpy.count, 1)
        const menu = openMenu(view, "notes_ui")
        again()
        verify(menu.opened)
        menuItem(menu, "appContextMenu.uninstall").triggered()
        compare(backend.called("uninstall"), ["uninstall notes_ui "])
    }
}
