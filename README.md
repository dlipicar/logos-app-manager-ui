# logos-app-manager-ui

App Manager, the Logos app for finding, installing, upgrading and removing
apps. It ships with Basecamp, which shows it in its Applications section.

It lists the apps (`ui_qml` packages) of every repository Basecamp knows, a
section each, with the apps installed from a file last; filters them by
category, install state and search. An installed app's tile opens it; any
other shows its details beside the list, as Package Manager shows a package:
what it is and who signed it, the download, what can be done with it, and, as
Basecamp's Add Application dialog had them, the packages installing it
brings, the app first, each with its state, who signed it and a picker for
its version, then the optional packages any of them offers, ticked to come,
each with what it brings under it. An app missing a package it needs is not
installed, as for Basecamp, which won't open it: its Install brings what it
lacks (`package_manager`'s `resolveFlatDependencies`, read for each installed
app on every load).

## How it installs

The view never installs anything, and never sees an approval. Neither does the backend
(`app_manager_ui_backend`): it writes nothing to the package store.

1. The view asks the backend: "install wallet_ui", "uninstall notes_ui", "open chat_ui".
2. The backend asks Basecamp through intents_module (`confirm_install`, `confirm_uninstall`, or
   `invoke_intent` of `basecamp.apps.launch`) and answers the request's handle at once. The app's
   tile says "Waiting for approval".
3. Basecamp shows its dialog and, if the person agrees, carries the change out itself.
4. `request_settled_event` carries the outcome, which the backend pulls with `get_intent_result` and
   the receipt only it holds; a refusal or a failure is said in a toast. The list follows the
   Package Manager's `installed_packages_changed_event`, through a `watch_installed_packages` call
   the backend keeps pending.

A source is an `lgx` address only, never a file on this machine. `request_upgrade` asks
`confirm_upgrade`, never `update_package`, and no view offers it yet: upgrades come in a later
release. With no intents_module route nothing is asked: consent never fails open.

Where each route goes comes from the backend's configuration (G1048, `contracts/app_ui_config.cddl`), protected
input a deployment writes, and from nothing else: the intents_module instance its requests go to (required),
and the catalog binding's provider and locator (without them no catalog metadata is read). The routes to
intents_module and to the Package Manager name no provider: the Runtime takes the one that the deployment's
rules allow, so those rules name the instance. A read that is not ready
is "catalog not available yet"; any other failure (an unlisted host, say) is shown as the provider gave it
and not retried. Each route asks only for the methods and events it uses.

`intent_resolved_event` is not used: it is a broadcast no rule lets a backend receive. The backend asks
`get_intent_result` about each request it raised and that is not settled, 1 s after it, 2 s later, then
every 4 s, until intents_module answers about it; while asks get no answer, less often, up to every 30 s.
If intents_module no longer knows a request (a restart, or a result kept too long), the outcome is not
known: the row says so (`request_state` 7, never "failed") and the list is read again.

Who signed what, in the details, is Basecamp's install dialog's judgement and
words (the library's `Trust.h` and `Trust.js`), on the keyring package_manager
holds: the release picked for what installs, the copy on disk for what stays.
Until the keyring answers nothing is said, and a keyring that can't be read
trusts nobody. It only informs: Basecamp's dialog judges again, with rules of
its own, and decides.

All of this is [basecamp-installer-common](https://github.com/logos-co/basecamp-installer-common)'s,
the library App Manager shares with Package Manager and Basecamp: the package
rows and their rules, the filters, the catalog client, the route clients
and who signed what, and the JavaScript for their words. The rest of this README still describes
the plugin before v2.

## Layout

| | |
|---|---|
| `src/qml/` | The view. `AppManager.qml` is the entry: the apps page (`AppManagerView`), an app's details beside it (`AppDetailsPanel`), and what the shell couldn't do, in a toast. `AppActions.js`: what a row offers, as the backend allows it, for the tiles, their menu and the details |
| `src/qml/Installer/` | The library's JavaScript, a copy: `scripts/sync-installer-common.sh` refreshes it, and the `shared-installer-words` check keeps it the pinned revision |
| `src/app_manager_ui.rep` | What the view reads and asks of the backend |
| `src/AppManagerBackend.*` | The backend, run as the core module `app_manager_ui_backend`: hands `AppManager` the package modules and Basecamp's consent, forwards the modules' events, mirrors its state into the `.rep` |
| `src/AppManager.*` | Everything the page shows and does, on the library; no module calls of its own |
| `src/AppSections.*` | The `apps` model: a row per section, then its apps |
| `src/ModuleCalls.*` | `package_manager` and `package_downloader`, through the generated wrappers |

A sandboxed view can't make filters of its own, and gets the backend's models
once, at start. So the sections are rows of one model, and the view lays them
out in a `Flow`: a section's row spans the width, so its apps start a line of
their own under it.

## Intents

| | |
|---|---|
| Asks Basecamp | `basecamp.packages.confirm_install`, `_upgrade`, `_uninstall` (from the backend); `basecamp.apps.launch` to open an app, `basecamp.repositories.manage` (from the view) |
| Provides | Delivered to the backend through `intents_module`. `apps.install`: an app is asked for by name, and optionally `repositoryUrl`, the repository it was picked from. App Manager shows it from that repository when it lists it as an app, else from the first enabled repository that does. For Basecamp's own request (the person's click there, e.g. the Welcome page) it also installs it, Basecamp's approval first; for another app's, the person's own click on Install is what asks Basecamp. It answers once the app is shown, not when an install is done. `apps.search`: the page searches for the query. `packages.install` is Package Manager's |

## Build and test

```bash
nix build                                           # the module
nix build .#checks.aarch64-linux.unit-tests         # the backend's logic, on fakes
nix build .#checks.aarch64-linux.shared-installer-words
nix build .#checks.aarch64-linux.theme-literals
nix run .#qml-tests                                 # the views, on Basecamp's design system
```

To try a basecamp-installer-common change, add
`--override-input basecamp-installer-common path:../basecamp-installer-common --no-write-lock-file`.

- **unit-tests** (`tests/cpp`): `AppManager` and `AppSections` with fake
  package modules and a fake Basecamp. Basecamp's consent through
  `intents_module` is the library's `IntentConsent`, tested there.
- **qml-tests** (`tests/qml`): the views on a stand-in backend
  (`FakeBackend.qml`) and a stand-in `logos`, offscreen, on the design system
  Basecamp's master pins. `LOGOS_DESIGN_SYSTEM=<checkout>` runs them on
  another.
- **shared-installer-words**: `src/qml/Installer` is the pinned library's,
  and no screen writes out a phrase the library says. A word that only looks
  shared goes in `tests/shared-words-allow.txt`, with why.
- **theme-literals**: the views take colours and sizes from the design
  system's `Theme`. A literal no token fits goes in
  `tests/theme-literals-allow.txt`, with why.

## Windows

The app's package for x86_64 Windows is built on x86_64 Linux: `nix build .#app-lgx-windows`, and `.#app-lgx-verify-windows`
verifies it. The backend's tests are in `nix build .#tests-windows`: copy the folder to a Windows machine and run
`run-tests.ps1` there. A repository that gives a compiler of its own, as Basecamp does, takes
`lib.x86_64-linux.windowsFor { windowsPkgs = …; }`.

## License

Licensed under either of [Apache License, Version 2.0](LICENSE-APACHE-v2) or
[MIT license](LICENSE-MIT) at your option.
