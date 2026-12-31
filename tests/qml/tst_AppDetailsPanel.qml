import QtQuick
import QtTest

import Logos.Controls
import Logos.Icons
import Logos.Theme

import "../../qml"
import "../../qml/Types.js" as Types
import "Rows.js" as Rows

// An app's details, from what the backend answers to `show_details`: what it says of the app, what it offers to do in each state,
// and what it asks for. Installing is Basecamp's to approve, so the panel only asks.
TestCase {
    id: testCase
    name: "AppDetailsPanel"
    width: 900
    height: 700
    visible: true
    when: windowShown

    Component { id: pageComp; AppDetailsPanel {} }
    SignalSpy { id: openSpy; signalName: "openRequested" }
    SignalSpy { id: installSpy; signalName: "installRequested" }
    SignalSpy { id: uninstallSpy; signalName: "uninstallRequested" }
    SignalSpy { id: backSpy; signalName: "closeRequested" }

    function makePage(row, extra, images) {
        const page = createTemporaryObject(pageComp, testCase, {
            width: testCase.width, height: testCase.height, details: Rows.details(row, extra),
            hostVariant: "linux-x86_64", sandboxImages: images || null,
        })
        verify(page)
        for (const spy of [openSpy, installSpy, uninstallSpy, backSpy]) {
            spy.target = page
            spy.clear()
        }
        waitForRendering(page)
        return page
    }

    function find(page, name) {
        const item = findChild(page, name)
        verify(item, name)
        return item
    }

    // Which of the panel's buttons are there, a disabled one in brackets.
    function offers(page) {
        const shown = []
        for (const name of ["uninstall", "open", "action"]) {
            const button = find(page, "appManager.details." + name)
            if (button.visible) shown.push(button.enabled ? button.text : "(" + button.text + ")")
        }
        return shown.join(", ")
    }

    // Every text that the panel shows.
    function texts(item) {
        if (!item.visible) return ""
        return (item.text || "") + "\n" + Array.from(item.children).map(texts).join("")
    }

    // An icon shows through Basecamp's SandboxImages: its sandbox loads no
    // data: URL, which is what the backend sends.
    function test_the_icon_shows_through_the_sandbox() {
        const dataUrl = "data:image/png;base64,iVBORw0KGgo="
        const images = Qt.createQmlObject(
            'import QtQml; QtObject { function sourceFor(url) {'
            + ' return url === "' + dataUrl + '" ? "image://sandbox-media/0123456789abcdef01234567" : "" } }',
            testCase)
        const page = makePage(Rows.app("wallet_ui", { iconUrl: dataUrl }), {}, images)
        compare(String(find(page, "appManager.details.icon").source),
                "image://sandbox-media/0123456789abcdef01234567")
        images.destroy()
    }

    // An app without an icon has no colour of its own, installed or not.
    function test_an_icon_less_app_has_no_colour_of_its_own() {
        for (const row of [Rows.app("wallet_ui"), Rows.installed("wallet_ui")]) {
            const icon = find(makePage(row), "appManager.details.icon")
            verify(Qt.colorEqual(icon.fallbackColor, Theme.palette.background), icon.fallbackColor)
        }
    }

    // ── What it offers ───────────────────────────────────────────────────────

    function test_what_it_offers_data() {
        const stage = Types.InstallStage, action = Types.RowAction
        return [
            { tag: "not installed", row: Rows.app("a"), offers: "Install" },
            { tag: "of the offline catalogue", row: Rows.app("a", Rows.offline()), offers: "Install" },
            { tag: "asked for", row: Rows.app("a", { requestState: 1 }), offers: "(Waiting for Basecamp)" },
            { tag: "asked for and denied", row: Rows.app("a", { requestState: 3 }), offers: "Install" },
            { tag: "installed", row: Rows.installed("a"), offers: "Uninstall, Open" },
            { tag: "installed, in no catalogue", row: Rows.installed("a", Rows.offline()), offers: "Uninstall, Open" },
            { tag: "its removal asked for", row: Rows.installed("a", { requestState: 1 }), offers: "Open, (Waiting for Basecamp)" },
            // What the person did not put there, and the shell itself, stay.
            { tag: "came with Basecamp", row: Rows.installed("a", { canUninstall: false }), offers: "Open" },
            { tag: "the shell", row: Rows.installed("main_ui"), offers: "Open" },
            // The owner, 2026-12-10: an installed app is offered no other version yet.
            { tag: "a newer one is there", row: Rows.installed("a", { rowAction: action.Upgrade, version: "2.0.0" }),
              offers: "Uninstall, Open, (Upgrades come in a later release)" },
            { tag: "another build of its version is there", offers: "Uninstall, Open",
              row: Rows.installed("a", { rowAction: action.Reinstall, installStatus: Types.InstallStatus.DifferentHash }) },
            { tag: "nothing for this machine", row: Rows.app("a", { rowAction: action.NotAvailable }), offers: "(Not available)" },
            // Nobody fills `install_stage` yet (AppActions.js).
            { tag: "downloading", row: Rows.app("a", { installStage: stage.Downloading, rowAction: action.NoOp }),
              offers: "(Downloading…)" },
            { tag: "its bytes in", offers: "(Installing…)",
              row: Rows.app("a", { installStage: stage.Downloading, downloadReceived: "4096", downloadTotal: "4096" }) },
            { tag: "queued", row: Rows.app("a", { installStage: stage.Queued }), offers: "(Queued)" },
            { tag: "failed", row: Rows.app("a", { installStage: stage.Failed, rowAction: action.Retry }), offers: "Retry" },
            { tag: "its removal queued", row: Rows.installed("a", { installStage: stage.UninstallQueued }), offers: "Open" },
            { tag: "being removed", row: Rows.installed("a", { installStage: stage.Uninstalling }), offers: "(Open)" },
        ]
    }
    function test_what_it_offers(data) {
        compare(offers(makePage(data.row)), data.offers)
    }

    // Nobody can click it yet, and "Upgrades come in a later release" did not say what helps today.
    function test_another_build_of_its_version_says_how_to_get_it_data() {
        const other = Types.RowAction.Reinstall, stage = Types.InstallStage
        return [
            { tag: "there", row: { rowAction: other }, shown: true },
            { tag: "not there", row: {}, shown: false },
            { tag: "a newer version", row: { rowAction: Types.RowAction.Upgrade, version: "2.0.0" }, shown: false },
            // What came with Basecamp cannot be removed.
            { tag: "of an app that stays", row: { rowAction: other, canUninstall: false }, shown: false },
            { tag: "while it is being removed", row: { rowAction: other, installStage: stage.Uninstalling }, shown: false },
        ]
    }
    function test_another_build_of_its_version_says_how_to_get_it(data) {
        const page = makePage(Rows.installed("a", data.row))
        const line = find(page, "appManager.details.otherBuild")
        compare(line.visible, data.shown)
        compare(line.text, "Another build of this version is available. To get it, uninstall the app and install it again. "
                           + "It then starts without its present data.")
        verify(line.contentWidth <= line.width, "it is cut off")
    }

    function test_it_asks_for_what_was_clicked() {
        let page = makePage(Rows.app("wallet_ui"))
        mouseClick(find(page, "appManager.details.action"))
        compare(installSpy.count, 1)
        compare(Array.from(installSpy.signalArguments[0]), ["wallet_ui", Rows.repo])

        page = makePage(Rows.app("notes_ui", Rows.offline()))
        mouseClick(find(page, "appManager.details.action"))
        compare(Array.from(installSpy.signalArguments[0]), ["notes_ui", ""])

        page = makePage(Rows.installed("wallet_ui"))
        mouseClick(find(page, "appManager.details.open"))
        compare(Array.from(openSpy.signalArguments[0]), ["wallet_ui"])
        mouseClick(find(page, "appManager.details.uninstall"))
        compare(Array.from(uninstallSpy.signalArguments[0]), ["wallet_ui", Rows.repo])
    }

    // ── What it says ─────────────────────────────────────────────────────────

    function test_it_says_what_the_app_is() {
        const page = makePage(Rows.app("wallet_ui", { displayName: "Wallet", description: "Send and receive." }),
                              { dependencies: ["liblogos_wallet_module >=0.4.0", "delivery_module"] })
        compare(find(page, "appManager.details.name").text, "Wallet")
        compare(find(page, "appManager.details.description").text, "Send and receive.")
        compare(find(page, "appManager.details.dependencies").text, "liblogos_wallet_module >=0.4.0\ndelivery_module")
        compare(find(makePage(Rows.app("wallet_ui")), "appManager.details.dependencies").visible, false)
    }

    // As the Add Application dialog had it.
    function test_the_version_its_date_and_size_are_one_line() {
        const page = makePage(Rows.app("wallet_ui", { version: "2.0.0", releaseDate: "2026-11-01", sizeBytes: "2097152" }))
        const middle = (item) => item.mapToItem(page, 0, item.height / 2).y
        const version = find(page, "appManager.details.version")
        compare(version.text, "Version 2.0.0")
        compare(find(page, "appManager.details.size").text, "2.0 MB")
        for (const name of ["appManager.details.released", "appManager.details.size"]) {
            const item = find(page, name)
            verify(item.text.length > 0, name)
            verify(!item.truncated, name + " fits")
            fuzzyCompare(middle(item), middle(version), 1)
        }
        // The offline catalogue has neither: nothing stands there, not "0 B".
        const bare = makePage(Rows.app("wallet_ui"))
        compare(find(bare, "appManager.details.size").text, "")
        compare(find(bare, "appManager.details.released").text, "")
    }

    // The version that is there, whatever a catalogue has.
    function test_an_installed_app_says_its_own_version() {
        const page = makePage(Rows.installed("wallet_ui", { version: "2.0.0", installedVersion: "1.0.0" }))
        compare(find(page, "appManager.details.version").text, "Version 1.0.0")
    }

    // Whose key signed it, as Basecamp's install dialog says it. The backend knows no keyring, so its `trust_status` is "untrusted"
    // for every app, one with an anchored key too: no word of that.
    function test_the_signers_key_is_said_and_no_verdict() {
        const key = "3f9a1c0be2d44786a5b0c1d2e3f405162738495a6b7c8d9eafb0c1d2e3f40516"
        for (const status of ["untrusted", "unknown", "trusted", "unsigned"])
            for (const make of [Rows.app, Rows.installed]) {
                const page = makePage(make("wallet_ui", { signerFingerprint: key, signerKid: "kid-1", trustStatus: status,
                                                          claimedSignerName: "Logos" }))
                const signer = find(page, "appManager.details.signer")
                compare(signer.text, "Verified signer key: " + key)
                verify(!signer.truncated && signer.width <= page.width, "all of it")
                const all = texts(page)
                verify(all.indexOf(key) >= 0, "the panel's texts were read")
                verify(!/trust|unsigned|unknown|Logos/i.test(all), all)
            }
        compare(find(makePage(Rows.app("wallet_ui")), "appManager.details.signer").visible, false)
    }

    // Why it can't be installed comes first, above the description.
    function test_why_it_cannot_be_installed_is_said() {
        const page = makePage(Rows.app("wallet_ui", { description: "Send and receive.", rowAction: Types.RowAction.NotAvailable,
                                                      notAvailableReason: Types.NotAvailableReason.PlatformMismatch }))
        const why = find(page, "appManager.details.notAvailable")
        verify(why.shown)
        compare(why.message, "Not available for this platform.")
        verify(why.mapToItem(page, 0, 0).y < find(page, "appManager.details.description").mapToItem(page, 0, 0).y)
        for (const row of [Rows.app("wallet_ui"), Rows.installed("wallet_ui")])
            compare(find(makePage(row), "appManager.details.notAvailable").shown, false)
    }

    // Nobody fills `error_message` yet (AppActions.js).
    function test_a_failed_install_says_why() {
        const failed = { installStage: Types.InstallStage.Failed, rowAction: Types.RowAction.Retry }
        let error = find(makePage(Rows.app("wallet_ui", Object.assign({ errorMessage: "the download stopped" }, failed))),
                         "appManager.details.error")
        verify(error.visible)
        compare(error.text, "Install failed: the download stopped")
        error = find(makePage(Rows.app("wallet_ui", failed)), "appManager.details.error")
        compare(error.text, "Install failed. Please try again.")
    }

    // A phone's width: the key wraps, and nothing is cut at the side.
    function test_it_fits_a_phone() {
        const page = createTemporaryObject(pageComp, testCase, {
            width: 360, height: 640, hostVariant: "linux-x86_64",
            details: Rows.details(Rows.installed("wallet_ui", { displayName: "Wallet", signerFingerprint: "ab".repeat(32) })),
        })
        waitForRendering(page)
        const signer = find(page, "appManager.details.signer")
        verify(signer.lineCount > 1)
        verify(signer.contentWidth <= signer.width + 1, signer.contentWidth + " in " + signer.width)
    }

    function test_its_close_button_closes_it() {
        const page = makePage(Rows.app("wallet_ui"))
        const close = find(page, "appManager.details.close")
        compare(close.Accessible.name, "Close")
        mouseClick(close)
        compare(backSpy.count, 1)
    }

    // Before an answer there is no app: no button without one.
    function test_without_an_app_it_offers_nothing() {
        const page = createTemporaryObject(pageComp, testCase, { width: testCase.width, height: testCase.height })
        waitForRendering(page)
        compare(offers(page), "")
    }
}
