.pragma library
.import "../../qml/Types.js" as Types
.import "Contract.js" as Contract

// Rows as the backend's `apps` model has them: a section's, then its apps'. Each has every field of the contract's
// `app_ui.app_row` and no other: a test that names one the contract does not have fails at that name.

var repo = "https://example.test/logos-repo.json"

function known(fields, names, what) {
    for (var k in fields)
        if (names.indexOf(k) < 0) throw new Error(what + " has no `" + k + "` in the contract")
}

function row(fields) {
    known(fields, Object.keys(Contract.appRow), "app_row")
    for (var k in fields)
        if (typeof fields[k] !== typeof Contract.appRow[k]) throw new Error("app_row's `" + k + "` is a " + typeof Contract.appRow[k])
    return Object.assign({}, Contract.appRow, fields)
}

// Not installed, in a catalogue's list: Install is its action.
function app(name, extra) {
    return row(Object.assign({
        sectionKey: repo, sourceKey: repo, repositoryUrl: repo,
        name: name, moduleName: name, displayName: name,
        version: "1.0.0", category: "General", trustStatus: "untrusted",
        installStatus: Types.InstallStatus.NotInstalled,
        rowAction: Types.RowAction.Install
    }, extra))
}

function installed(name, extra) {
    return app(name, Object.assign({
        installed: true, installedVersion: "1.0.0", canUninstall: true,
        installStatus: Types.InstallStatus.Installed,
        rowAction: Types.RowAction.NoOp
    }, extra))
}

// Of the offline catalogue, which has no repository's address.
function offline(extra) {
    return Object.assign({ sectionKey: "local", sourceKey: "local", repositoryUrl: "" }, extra)
}

function section(key, title) {
    return row({ sectionHeader: true, sectionKey: key, sourceKey: key, sectionLabel: title, repositoryLabel: title })
}

// What `show_details` answers about a row.
function details(row, extra) {
    known(extra, Object.keys(Contract.details), "show_details_response")
    return Object.assign({}, Contract.details, { row: row, availableVersions: [row.version] }, extra)
}

// A model of `rows`, to hand a view as the backend's `apps`.
function fill(model, rows) {
    model.clear()
    for (var i = 0; i < rows.length; ++i) model.append(rows[i])
}
