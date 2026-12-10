.pragma library
.import "Types.js" as Types

// What can be done with an app's row, as the backend allows it
// (AppManager::install() and uninstall()): the tiles, their menu, the list
// rows and the details ask here, so none offers what it would refuse.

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

// What a tile's or a list row's badge says: what is happening first (an
// uninstall; an install, by its bytes or its stage), then a failure, then
// whether it can be installed (or moved to its newest) at all, then what
// installing it would do. A prospect never hides what is under way. `s`:
// {available, installed, blocked, stage, status, hasProgress, findingPeers,
// hovered, waiting}; "" for none.
function badge(s) {
    // A request for it waits for the person's answer in Basecamp.
    if (s.waiting) return "waiting"
    if (removing(s.stage)) return "removing"
    if (busy(s.stage)) {
        if (s.hasProgress) return "progress"
        if (s.findingPeers) return "peers"
        // Waiting its turn: Basecamp asks about it once the install before it ends.
        return s.stage === Types.InstallStage.Queued ? "queued" : "installing"
    }
    if (s.stage === Types.InstallStage.Failed) return "failed"
    // Its newest release can't be planned (basecamp#595): not installed, it
    // isn't available; on disk, it can't move to it.
    if (!s.available || (s.blocked && !s.installed)) return "unavailable"
    if (s.blocked && s.status !== Types.InstallStatus.Installed) return "blocked"
    // [Owner 2026-12-10] An installed app is not offered another version: upgrades come in a later
    // release.
    if (s.installed) return ""
    if (s.status !== Types.InstallStatus.Installed && s.hovered) return "action"
    return ""
}

// On disk, put there by the person, and not the shell.
function canUninstall(row) {
    return !!row && row.installType === "user" && row.name !== "main_ui"
}

// Its row offers to install it, from a repository: not with nothing for this
// platform, nor while an install of it runs, nor once its uninstall is
// approved, nor when its newest release can't be planned (`blocked`: its
// details say why, and take an older one).
function offersInstall(row) {
    return !!row && (row.repositoryUrl || "").length > 0 && row.blocked !== true
        && !removing(row.installStage)
        && (row.rowAction === Types.RowAction.Install || row.rowAction === Types.RowAction.Retry)
}
