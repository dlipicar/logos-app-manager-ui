.pragma library
.import "Types.js" as Types

// What can be done with an app's row (`app_ui.app_row` of the contract), as the
// backend says it: the tiles, their menu, the list rows and the details ask
// here, so none offers what it would refuse.
//
// `installStage`, `errorMessage` and the `download…` fields are in the contract,
// and nobody fills them yet: the Package Manager tells its progress only to who
// asked for the install, which is Basecamp. Until that reaches the backend every
// row has stage None, and what is said here of the other stages is never seen.

// A request about it is with Basecamp: the person has not answered, or Basecamp
// does what they approved. Which of the two, nobody tells the backend.
function waiting(row) {
    return !!row && row.requestState === 1
}

// An install of the app is under way, its downloads included.
function busy(stage) {
    return stage === Types.InstallStage.Queued || stage === Types.InstallStage.Downloading
        || stage === Types.InstallStage.Downloaded || stage === Types.InstallStage.Installing
}

// An uninstall of it approved: waiting its turn, or under way.
function removing(stage) {
    return stage === Types.InstallStage.UninstallQueued || stage === Types.InstallStage.Uninstalling
}

// It opens: on disk, and not being removed right now. An uninstall waiting its
// turn leaves it usable till then.
function canOpen(installed, stage) {
    return installed === true && stage !== Types.InstallStage.Uninstalling
}

// The stage an install shows. Its bytes all in, it is being checked and
// installed, not downloaded: an app's plan reads Downloading until a package
// installs, and the badge said "Downloading…" with no bar, as if stuck.
function shownStage(stage, received, total) {
    return stage === Types.InstallStage.Downloading && total > 0 && received >= total
        ? Types.InstallStage.Installing : stage
}

// What a tile's or a list row's badge says: what is happening first (a request
// with Basecamp, an uninstall, an install by its bytes or its stage), then a
// failure, then whether it can be installed at all, then what installing it
// would do. A prospect never hides what is under way. `s`: {available, installed,
// stage, status, hasProgress, findingPeers, hovered, waiting}; "" for none.
function badge(s) {
    if (s.waiting) return "waiting"
    if (removing(s.stage)) return "removing"
    if (busy(s.stage)) {
        if (s.hasProgress) return "progress"
        if (s.findingPeers) return "peers"
        // Waiting its turn: Basecamp asks about it once the install before it ends.
        return s.stage === Types.InstallStage.Queued ? "queued" : "installing"
    }
    if (s.stage === Types.InstallStage.Failed) return "failed"
    if (!s.available) return "unavailable"
    // [Owner 2026-12-10] An installed app is not offered another version: upgrades come in a later
    // release.
    if (s.installed) return ""
    if (s.status !== Types.InstallStatus.Installed && s.hovered) return "action"
    return ""
}

// Installed, or there is something here to install.
function available(row) {
    return !row || row.installed === true || row.rowAction !== Types.RowAction.NotAvailable
}

// The person put it there, and it is not the shell.
function canUninstall(row) {
    return !!row && row.canUninstall === true && row.name !== "main_ui"
}

// Its row's action is to install it, and nothing about it is under way. Where it comes from does not matter: a row of the offline
// catalogue has no repository's address, and an app that no catalogue has offers nothing to install.
function offersInstall(row) {
    return !!row && !waiting(row) && !removing(row.installStage)
        && (row.rowAction === Types.RowAction.Install || row.rowAction === Types.RowAction.Retry)
}
