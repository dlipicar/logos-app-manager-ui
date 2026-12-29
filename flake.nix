{
  description = "logos-app-manager-ui v2 — Sandboxed Qt-free C++20 app_manager_ui_backend + pure QML views packaged as signed LGX v1";

  inputs = {
    # logos-sdk-cpp: generated clients carry their contract root and schema response
    # (`route_request()`), 128-bit request keys (G339), each method's and event's declaration root for a
    # route's `access` (step12/access-roots af8508c, merged), and the route lease (`RouteLease`, on
    # logos-sdk-common 3686c61: docs/ROUTE-LEASE.md). logos-sdk-common follows it.
    logos-sdk-cpp.url = "github:logos-co/logos-sdk-cpp/2d1eb1b5a0df1290ebb4b924bd6d7fa43adf5928";
    logos-sdk-common.follows = "logos-sdk-cpp/logos-sdk-common";
    nixpkgs.follows = "logos-sdk-cpp/nixpkgs";
    logos-core-nim = {
      url = "github:logos-co/logos-core-nim/4143bb915e04681dd69cf81dd92decb85e589928";
      inputs.logos-sdk-common.follows = "logos-sdk-common";
    };
    logos-view-module = {
      url = "github:logos-co/logos-view-module/logos-core-nim";
      inputs.logos-sdk-cpp.follows = "logos-sdk-cpp";
    };
    logos-view-module-runtime = {
      url = "github:logos-co/logos-view-module-runtime/logos-core-nim";
      inputs.logos-sdk-cpp.follows = "logos-sdk-cpp";
    };
    logos-module-builder = {
      url = "github:logos-co/logos-module-builder/87f8ac1dfc06168d225a6e1821dfd0720fd7a4a3";
      inputs.logos-sdk-cpp.follows = "logos-sdk-cpp";
      inputs.logos-sdk-common.follows = "logos-sdk-common";
      inputs.logos-core-nim.follows = "logos-core-nim";
      inputs.logos-view-module-v2.follows = "logos-view-module";
      inputs.logos-view-module-runtime-v2.follows = "logos-view-module-runtime";
    };
    basecamp-installer-common = {
      url = "github:logos-co/basecamp-installer-common/logos-core-nim";
      inputs.logos-sdk-cpp.follows = "logos-sdk-cpp";
      inputs.logos-view-module.follows = "logos-view-module";
    };
    # Pure QML source for `qmltestrunner` startup-refresh check (`VR-C2`); not linked into shipped artifacts.
    logos-design-system = {
      url = "github:logos-co/logos-design-system/3154821d5eba598004b3e89208688183474e9c37";
      flake = false;
    };
  };

  outputs = { self, nixpkgs, logos-sdk-cpp, logos-sdk-common, logos-core-nim, logos-view-module, logos-view-module-runtime, logos-module-builder, basecamp-installer-common, logos-design-system }:
    let
      inherit (nixpkgs) lib;
      systems = [ "aarch64-darwin" "x86_64-linux" "aarch64-linux" ];

      perSystem = system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          isDarwin = pkgs.stdenv.hostPlatform.isDarwin;
          ext = if isDarwin then "dylib" else "so";
          stdenv = if isDarwin then pkgs.llvmPackages_21.stdenv else pkgs.gcc15Stdenv;

          logosSdkCpp = logos-sdk-cpp.packages.${system}.logos-sdk-cpp;
          logosViewModule = logos-view-module.packages.${system}.logos-view-module;
          installerCoreStatic = basecamp-installer-common.packages.${system}.core-static-icu;
          installerClientHeaders = basecamp-installer-common.packages.${system}.clientHeaders;
          icuStaticPic = installerCoreStatic.icuStaticPic;
          mkLogosUiLgxPackage = logos-module-builder.lib.mkLogosUiLgxPackageFor system;
          mkLogosAppLgxPackage = logos-module-builder.lib.mkLogosAppLgxPackageFor system;

          # [B2-C4] Contract roots generated from `basecamp-installer-common`'s `clientHeaders`
          # (`lcn-common describe` over mirrored spec text; never hand-typed) and verified byte-for-byte
          # against `installerClientHeaders` in `checks.app-lgx-verify`.
          pmContractRoot = lib.trim (builtins.readFile ./contracts/generated/logos_package_manager.root);
          storageFetchContractRoot = lib.trim (builtins.readFile ./contracts/generated/lcn_storage_fetch.root);
          intentsContractRoot = lib.trim (builtins.readFile ./contracts/generated/intents_module.root);

          srcBackend = lib.fileset.toSource {
            root = ./.;
            fileset = lib.fileset.unions [
              ./CMakeLists.txt
              ./src
            ];
          };

          # Signed `.lgx` v1 UI app package (runs `lcn-common describe`, `logos-cpp-gen`,
          # `logos-module-check`, `lcn-conform`, `logos-qt-gen`, and `lcn-pkg pack` + `verify`).
          uiLgx = mkLogosUiLgxPackage {
            packageName = "logos-app-manager-ui";
            version = "2.0.0";
            src = srcBackend;
            moduleName = "app_manager_ui_backend";
            contractFile = ./contracts/app_manager_ui_backend.cddl;
            # [G1048] Where the routes go: the intents_module instance, the catalog, the Package Manager.
            configurationFile = ./contracts/app_ui_config.cddl;
            # lcn-conform's init: a value for this check only; a deployment writes its own.
            conformConfiguration = { intents = "conform_intents"; };
            supportFiles = [
              "${logosViewModule}/share/logos-view-module/contracts/lcn_ui_model.cddl"
            ];
            qmlDir = ./qml;
            iconsDir = ./icons;
            appMeta = {
              display_name = "App Manager";
              description = "Browse, install, upgrade, and launch Basecamp UI applications (Logos Core Team)";
              category = "system";
              main_qml = "Main.qml";
              icon = "app-icon.png";
              intent_actions = [ "apps.search" "apps.launch" ];
            };
            extraNativeBuildInputs = [ installerCoreStatic ];
            cmakeFlags = [
              "-DBasecampInstallerCommon_DIR=${installerCoreStatic}/lib/cmake/BasecampInstallerCommon"
            ];
            devSign = true;
            runConform = true;
          };

          # [G1280, G1281, G1285, B2-C1, B2-C4, B2-C5] Qt6-free multi-module `qt-host.presentation.1`
          # `.lgx` package (`app_manager_ui_backend` + `app_manager_ui_view`), declaring explicit
          # `backendRequires` on `logos_package_manager` (read-only), `lcn.storage_fetch` (catalog-only),
          # and `intents_module` (user-confirmed install/upgrade/uninstall/launch/settings intents).
          appLgxArgs = {
            packageName = "logos-app-manager-ui";
            version = "2.0.0";
            src = srcBackend;
            moduleName = "app_manager_ui_backend";
            contractFile = ./contracts/app_manager_ui_backend.cddl;
            configurationFile = ./contracts/app_ui_config.cddl;
            conformConfiguration = { intents = "conform_intents"; };
            supportFiles = [
              "${logosViewModule}/share/logos-view-module/contracts/lcn_ui_model.cddl"
            ];
            backendRequires = [
              {
                schemaRootHex = pmContractRoot;
                cardinality = "single";
              }
              {
                schemaRootHex = storageFetchContractRoot;
                cardinality = "single";
              }
              {
                schemaRootHex = intentsContractRoot;
                cardinality = "single";
              }
            ];
            viewModuleName = "app_manager_ui_view";
            qmlDir = ./qml;
            iconsDir = ./icons;
            entry = "Main.qml";
            title = "App Manager";
            icon = "app-icon.png";
            extraNativeBuildInputs = [ installerCoreStatic ];
            cmakeFlags = [
              "-DBasecampInstallerCommon_DIR=${installerCoreStatic}/lib/cmake/BasecampInstallerCommon"
            ];
            devSign = true;
            runConform = true;
          };
          appLgx = mkLogosAppLgxPackage appLgxArgs;

          # Unit + C ABI dlopen contract tests + zero-Qt verification
          unitAndContractTests = stdenv.mkDerivation {
            pname = "app-manager-ui-backend-tests";
            version = "2.0.0";
            dontUnpack = true;
            nativeBuildInputs = if isDarwin then [ pkgs.darwin.cctools ] else [ pkgs.binutils ];
            buildPhase = ''
              set -euo pipefail
              $CXX -std=c++20 -O2 -fvisibility=hidden -Wall -Wextra -Wpedantic -Werror -Wno-missing-field-initializers -pthread \
                -I${./src} \
                -I${uiLgx.generated} \
                -I${logosSdkCpp}/include \
                -I${logosViewModule}/include \
                -I${installerCoreStatic}/include \
                -isystem ${icuStaticPic}/include \
                -o tst_app_manager_ui_backend \
                ${./tests/cpp/tst_app_manager_ui_backend.cpp} \
                ${./src/AppManagerBackend.cpp} \
                ${installerCoreStatic}/lib/libbasecamp_installer_core.a \
                ${icuStaticPic}/lib/libicui18n.a \
                ${icuStaticPic}/lib/libicuuc.a \
                ${icuStaticPic}/lib/libicudata.a \
                ${lib.optionalString (!isDarwin) "-ldl"}
              ./tst_app_manager_ui_backend "${uiLgx}/lib/libapp_manager_ui_backend.${ext}" | tee report.txt
              grep -q '^APP_UI_BACKEND_TESTS_OK' report.txt
              # Double-check zero Qt linkage on built module shared library
              ${if isDarwin then ''
                if otool -L "${uiLgx}/lib/libapp_manager_ui_backend.${ext}" | grep -qiE 'Qt|qt6'; then
                  echo "FAIL: app_manager_ui_backend linked Qt!" >&2
                  exit 1
                fi
              '' else ''
                if readelf -dW "${uiLgx}/lib/libapp_manager_ui_backend.${ext}" | grep -qiE 'Qt|qt6'; then
                  echo "FAIL: app_manager_ui_backend linked Qt!" >&2
                  exit 1
                fi
              ''}
            '';
            installPhase = ''
              mkdir -p $out
              cp report.txt $out/
            '';
          };

          # [G1280, B2-C1, B2-C4, B2-C5] Verify Qt6-free multi-module `qt-host.presentation.1` `.lgx`
          # (`app_manager_ui_backend` + `app_manager_ui_view`), stub digest, mandatory `backend.lcnbd`
          # & `backend.schema.cbor`, `logos-qml-check --view-dir`, and `B2-C4` `backendRequires`
          # recomputed live from `basecamp-installer-common`'s `clientHeaders`.
          appLgxVerifyCheck = verifyAppLgx { inherit appLgx; };
          # Only a package for this system has a report: lcn-conform runs what it checks.
          verifyAppLgx = { appLgx, conformed ? true }: pkgs.runCommand "logos-app-manager-ui-app-lgx-verify-check" {
            nativeBuildInputs = [
              appLgx.lcnViewKit
              appLgx.lcnViewStub
              pkgs.b3sum
              pkgs.python3
            ];
          } ''
            set -euo pipefail
            mkdir -p $out
            test -s "${appLgx}/logos-app-manager-ui-2.0.0.lgx"
            test -s "${appLgx}/verify-report.txt"
            ${lib.optionalString conformed ''
            test -s "${appLgx}/conform-report.txt"
            grep -q '^\[PASS\] init' "${appLgx}/conform-report.txt"
            ! grep -q '^\[FAIL\]' "${appLgx}/conform-report.txt"
            ''}
            grep -q 'package: logos-app-manager-ui 2.0.0' "${appLgx}/verify-report.txt"
            grep -q 'module: app_manager_ui_backend' "${appLgx}/verify-report.txt"
            grep -q 'module: app_manager_ui_view' "${appLgx}/verify-report.txt"

            vdir="$(find "${appLgx}/staged/variants" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
            vid="$(basename "$vdir")"
            case "$vid" in
              linux-x86_64) stubPlat="linux-x86_64"; stubExt="so" ;;
              linux-aarch64) stubPlat="linux-aarch64"; stubExt="so" ;;
              darwin-aarch64) stubPlat="darwin-arm64"; stubExt="dylib" ;;
              windows-x86_64) stubPlat="windows-x86_64"; stubExt="dll" ;;
              *) echo "unexpected variant id: $vid" >&2; exit 1 ;;
            esac

            # Verify untouched deterministic format-1 stub digest [STUB-FORMAT.md §6.1].
            want="$(lcn-viewstub digest --format 1 --platform "$stubPlat" app_manager_ui_view)"
            got="$(b3sum --no-names "$vdir/lib/libapp_manager_ui_view.view.$stubExt")"
            [ "$want" = "$got" ] || { echo "stub digest mismatch: $got != $want" >&2; exit 1; }

            # Verify mandatory B2-C1 backend descriptor & schema response inside `app_manager_ui_view/`.
            cmp "$vdir/app_manager_ui_view/backend.lcnbd" "${appLgx.generated}/app_manager_ui_backend.lcnbd"
            cmp "$vdir/app_manager_ui_view/backend.schema.cbor" "${appLgx.generated}/app_manager_ui_backend.schema.cbor"
            test -f "$vdir/app_manager_ui_view/Main.qml"
            test -f "$vdir/app_manager_ui_view/AppManager.qml"
            test -f "$vdir/app_manager_ui_view/app-icon.png"
            test -f "$vdir/app_manager_ui_view/view.cbor"

            # Re-verify staged view directory via `lcn-view-kit`'s `logos-qml-check --view-dir`.
            logos-qml-check --view-dir "$vdir/app_manager_ui_view"

            # Verify `contracts/generated/*.root` match live `basecamp-installer-common` `clientHeaders`
            # and verify `manifest.cbor` `app_manager_ui_backend.requires` (`B2-C4`) & `app_manager_ui_view`.
            python3 -I - \
              "${appLgx}/staged/manifest.cbor" \
              "${installerClientHeaders}" \
              "${./contracts/generated}" <<'PY'
import pathlib, re, sys

def dec_head(b, i):
    ib = b[i]; m, ai = ib >> 5, ib & 31; i += 1
    if ai < 24: return m, ai, i
    if ai == 24: return m, b[i], i + 1
    if ai == 25: return m, int.from_bytes(b[i:i+2], "big"), i + 2
    if ai == 26: return m, int.from_bytes(b[i:i+4], "big"), i + 4
    if ai == 27: return m, int.from_bytes(b[i:i+8], "big"), i + 8
    raise ValueError(ai)

def dec(b, i=0):
    m, n, i = dec_head(b, i)
    if m == 0: return n, i
    if m == 1: return -1 - n, i
    if m == 2: return bytes(b[i:i+n]), i + n
    if m == 3: return b[i:i+n].decode("utf-8"), i + n
    if m == 4:
        out = []
        for _ in range(n):
            v, i = dec(b, i); out.append(v)
        return out, i
    if m == 5:
        out = {}
        for _ in range(n):
            k, i = dec(b, i); v, i = dec(b, i); out[k] = v
        return out, i
    if m == 7:
        return ({20: False, 21: True, 22: None}[n]), i
    raise ValueError((m, n))

def extract_client_root(hdr_path):
    text = pathlib.Path(hdr_path).read_text(encoding="utf-8")
    m = re.search(r"contract_root\s*=\s*\{([^}]+)\}", text)
    assert m, f"missing contract_root in {hdr_path}"
    raw = bytes(int(tok.strip(), 16) for tok in m.group(1).split(",") if tok.strip())
    assert len(raw) == 32, f"bad root len in {hdr_path}: {len(raw)}"
    return raw

manifest_bytes = pathlib.Path(sys.argv[1]).read_bytes()
manifest, end = dec(manifest_bytes)
assert end == len(manifest_bytes)
client_dir = pathlib.Path(sys.argv[2])
gen_dir = pathlib.Path(sys.argv[3])

expected_roots = {}
for name, hdr in [
    ("logos_package_manager", "logos_package_manager_client.hpp"),
    ("lcn_storage_fetch", "lcn_NS_storage_fetch_client.hpp"),
    ("intents_module", "intents_module_client.hpp"),
]:
    live_root = extract_client_root(client_dir / hdr)
    file_hex = (gen_dir / f"{name}.root").read_text(encoding="utf-8").strip()
    assert file_hex == live_root.hex(), (
        f"contracts/generated/{name}.root ({file_hex}) != live {hdr} ({live_root.hex()})"
    )
    expected_roots[name] = live_root

mods = {m["module"]: m for m in manifest["modules"]}
assert set(mods.keys()) == {"app_manager_ui_backend", "app_manager_ui_view"}, list(mods.keys())

bmod = mods["app_manager_ui_backend"]
breqs = bmod.get("requires", [])
for name, want_root in expected_roots.items():
    assert any(
        r.get("cardinality") == "single" and r.get("contract", {}).get("schema_root") == want_root
        for r in breqs
    ), f"app_manager_ui_backend missing single-cardinality requires for {name}: {breqs!r}"

vmod = mods["app_manager_ui_view"]
assert "primary_contract" not in vmod
vcfg = vmod["configuration"]
assert vcfg["root"] == "qt_view.config"
assert "default_artifact" not in vcfg
assert "live_reconfiguration" not in vcfg
b_root = bmod["primary_contract"]["schema_root"]
vreqs = vmod.get("requires", [])
assert any(
    r.get("cardinality") == "single" and r.get("contract", {}).get("schema_root") == b_root
    for r in vreqs
), f"app_manager_ui_view missing single-cardinality requires on app_manager_ui_backend"
print("verified manifest.cbor: B2-C4 requires (logos_package_manager, lcn.storage_fetch, intents_module) + qt_view.config")
PY

            {
              echo "variant: $vid"
              echo "stub_digest: $got"
              cat "${appLgx}/verify-report.txt"
              echo "---"
              ${lib.optionalString conformed ''cat "${appLgx}/conform-report.txt"''}
              echo "PASSED logos-app-manager-ui-app-lgx-verify-check"
            } | tee "$out/report.txt"
          '';

          # [VR-C2] Executable `qmltestrunner` check verifying `AppManagerView.qml` calls `backend.refresh()`
          # once per ready transition (single-shot latch) while keeping manual Reload working.
          qmlStartupRefreshCheck = pkgs.runCommand "logos-app-manager-ui-qml-startup-refresh" {
            nativeBuildInputs = [ pkgs.qt6.qtdeclarative ];
          } ''
            set -euo pipefail
            mkdir -p $out work
            cp -R ${./qml} work/qml
            cp -R ${./tests} work/tests
            chmod -R u+w work
            export QT_QPA_PLATFORM=offscreen
            export QT_QUICK_CONTROLS_STYLE=Basic
            export QML_IMPORT_PATH="${pkgs.qt6.qtdeclarative}/lib/qt-6/qml"
            export QT_PLUGIN_PATH="${pkgs.qt6.qtbase}/lib/qt-6/plugins"
            export HOME="$TMPDIR"
            qmltestrunner -platform offscreen -import "${logos-design-system}/src/qml" \
              -input work/tests/qml/startup 2>&1 | tee "$out/report.txt"
            grep -Eq '^Totals: [0-9]+ passed, 0 failed' "$out/report.txt"
            grep -q '^PASS .*:test_refreshes_once_on_ready_transition()' "$out/report.txt"
            grep -q '^PASS .*:test_refreshes_once_when_already_ready()' "$out/report.txt"
            grep -q '^PASS .*:test_skips_auto_refresh_when_already_loaded()' "$out/report.txt"
            grep -q '^PASS .*:test_manual_reload_bypasses_latch()' "$out/report.txt"
            grep -q '^PASS .*:test_reconnect_refreshes_again_if_unloaded()' "$out/report.txt"
            grep -q '^PASS .*:test_no_apps_to_install_yet(an empty list)' "$out/report.txt"
            grep -q '^PASS .*:test_no_apps_to_install_yet(no list)' "$out/report.txt"
          '';

          # The views in `tests/qml/tst_*.qml`, on a stand-in backend and a stand-in `Logos.View`. `nix run .#qml-tests` runs the same.
          # First that views and tests read what the contract has: a name it lacks is `undefined` in QML, and no test would see it.
          # Each file runs by itself, and none may be left out: a file that does not compile fails.
          qmlTests = pkgs.writeShellApplication {
            name = "qml-tests";
            runtimeInputs = [ pkgs.qt6.qtdeclarative pkgs.python3 ];
            text = ''
              cd ${lib.fileset.toSource { root = ./.; fileset = lib.fileset.unions [ ./qml ./tests/qml ./contracts/app_manager_ui_backend.cddl ]; }}
              python3 tests/qml/contract.py --check
              export QT_QPA_PLATFORM=offscreen
              export QT_QUICK_CONTROLS_STYLE=Basic
              export QML_IMPORT_PATH="${pkgs.qt6.qtdeclarative}/lib/qt-6/qml"
              export QT_PLUGIN_PATH="${pkgs.qt6.qtbase}/lib/qt-6/plugins:${pkgs.qt6.qtsvg}/lib/qt-6/plugins"
              failed=""
              for test in tests/qml/tst_*.qml; do
                qmltestrunner -platform offscreen -import "${logos-design-system}/src/qml" \
                  -import tests/qml/stand-in -input "$test" || failed="$failed $test"
              done
              if [ -n "$failed" ]; then echo "qml-tests: failed:$failed" >&2; exit 1; fi
            '';
          };
          qmlTestsCheck = pkgs.runCommand "logos-app-manager-ui-qml-tests" { } ''
            set -euo pipefail
            mkdir -p $out
            HOME="$TMPDIR" ${lib.getExe qmlTests} 2>&1 | tee "$out/report.txt"
          '';

          # Extract contract root + verify `.lgx`, `.qmltypes`, `conform-report.txt`, `verify-report.txt`
          allChecks = pkgs.runCommand "logos-app-manager-ui-all-checks" {
            nativeBuildInputs = [ pkgs.python3 ];
          } ''
            set -euo pipefail
            mkdir -p $out
            test -s "${uiLgx}/logos-app-manager-ui-2.0.0.lgx"
            test -s "${uiLgx}/verify-report.txt"
            test -s "${uiLgx}/conform-report.txt"
            test -s "${uiLgx}/qmltypes/app_manager_ui_backend.qmltypes"
            test -s "${uiLgx}/qmltypes/qmldir"
            grep -q 'package: logos-app-manager-ui 2.0.0' "${uiLgx}/verify-report.txt"
            grep -q 'module: app_manager_ui_backend' "${uiLgx}/verify-report.txt"
            grep -q 'name: "AppManagerUiBackendReplica"' "${uiLgx}/qmltypes/app_manager_ui_backend.qmltypes"
            grep -q 'name: "AppManagerUiBackendAppsListModel"' "${uiLgx}/qmltypes/app_manager_ui_backend.qmltypes"
            python3 - "${uiLgx.generated}/app_manager_ui_backend_types.h" "LOGOS_DOCUMENT_app_ui_ROOT" "$out/contract.root" <<'PY'
import re, sys
text = open(sys.argv[1]).read()
prefix = sys.argv[2]
words = [re.search(rf"#define {prefix}_{i} 0x([0-9a-fA-F]+)ULL", text).group(1).zfill(16) for i in range(4)]
open(sys.argv[3], "w").write("".join(words).lower() + "\n")
PY
            {
              echo "contract_root: $(cat $out/contract.root)"
              cat "${uiLgx}/verify-report.txt"
              echo "---"
              cat "${uiLgx}/conform-report.txt"
              echo "---"
              cat "${appLgxVerifyCheck}/report.txt"
              echo "---"
              cat "${unitAndContractTests}/report.txt"
              echo "---"
              cat "${qmlStartupRefreshCheck}/report.txt"
              echo "PASSED logos-app-manager-ui v2"
            } | tee "$out/report.txt"
          '';
          # The package for x86_64 Windows and the backend's tests, built on x86_64 Linux with the compiler of `windowsPkgs`:
          # Basecamp, whose package has this one in it, gives its own set. The tests run on a Windows machine
          # (tests/windows/run-tests.ps1).
          windowsFor =
            { windowsPkgs }:
            let
              installerCore = (basecamp-installer-common.lib.${system}.windowsFor { inherit windowsPkgs; }).core-static-icu;
              icu = installerCore.icuStaticPic;
            in
            rec {
              app-lgx = mkLogosAppLgxPackage (
                appLgxArgs
                // {
                  inherit windowsPkgs;
                  extraNativeBuildInputs = [ ];
                  cmakeFlags = [ "-DBasecampInstallerCommon_DIR=${installerCore}/lib/cmake/BasecampInstallerCommon" ];
                }
              );
              app-lgx-verify = verifyAppLgx { appLgx = app-lgx; conformed = false; };
              tests = windowsPkgs.stdenv.mkDerivation {
                name = "app-manager-ui-backend-tests-windows";
                dontUnpack = true;
                buildPhase = ''
                  set -eo pipefail
                  $CXX -std=c++20 -O2 -fvisibility=hidden -Wall -Wextra -Wpedantic -Werror -Wno-missing-field-initializers -static \
                    -I${./tests/windows} \
                    -I${./src} \
                    -I${app-lgx.generated} \
                    -I${logosSdkCpp}/include \
                    -I${logosViewModule}/include \
                    -I${installerCore}/include \
                    -isystem ${icu}/include \
                    -o tst_app_manager_ui_backend.exe \
                    ${./tests/cpp/tst_app_manager_ui_backend.cpp} \
                    ${./src/AppManagerBackend.cpp} \
                    ${installerCore}/lib/libbasecamp_installer_core.a \
                    ${icu}/lib/libicui18n.a \
                    ${icu}/lib/libicuuc.a \
                    ${icu}/lib/libicudata.a \
                    -lbcrypt
                '';
                installPhase = ''
                  mkdir -p $out
                  cp tst_app_manager_ui_backend.exe ${app-lgx}/lib/libapp_manager_ui_backend.dll $out/
                  cp ${./tests/windows/run-tests.ps1} $out/run-tests.ps1
                '';
              };
            };
          onWindows = windowsFor { windowsPkgs = pkgs.pkgsCross.ucrt64; };
          buildsForWindows = system == "x86_64-linux";
        in
        {
          lib = lib.optionalAttrs buildsForWindows { inherit windowsFor; };
          packages = {
            lgx = uiLgx;
            app-lgx = appLgx;
            backend = uiLgx.backendModule;
            default = uiLgx;
            qml-tests = qmlTests;
          }
          // lib.optionalAttrs buildsForWindows {
            app-lgx-windows = onWindows.app-lgx;
            app-lgx-verify-windows = onWindows.app-lgx-verify;
            tests-windows = onWindows.tests;
          };
          checks = {
            lgx = uiLgx;
            app-lgx-verify = appLgxVerifyCheck;
            lcn-conform = uiLgx.conformCheck;
            unit-and-contract-tests = unitAndContractTests;
            qml-startup-refresh = qmlStartupRefreshCheck;
            qml-tests = qmlTestsCheck;
            default = allChecks;
          };
          devShells.default = pkgs.mkShell {
            packages = [ pkgs.cmake pkgs.ninja logosSdkCpp logosViewModule installerCoreStatic ];
          };
        };

      bySystem = lib.genAttrs systems perSystem;
    in
    {
      lib = lib.genAttrs systems (s: bySystem.${s}.lib);
      packages = lib.genAttrs systems (s: bySystem.${s}.packages);
      checks = lib.genAttrs systems (s: bySystem.${s}.checks);
      devShells = lib.genAttrs systems (s: bySystem.${s}.devShells);
    };
}
