// tests/cpp/tst_app_manager_ui_backend.cpp — Unit + C ABI dlopen contract tests
// for `app_manager_ui_backend` (Qt-free, placement: "sandbox", permissions: []).
#include "AppManagerBackend.hpp"

#include <logos/installer/core/Blake3.hpp>
#include <logos/sdk/abi.hpp>
#include <logos/sdk/cbor.hpp>

#include <dlfcn.h>

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <functional>
#include <iostream>
#include <map>
#include <mutex>
#include <optional>
#include <string>
#include <utility>
#include <variant>
#include <vector>

namespace {

using namespace logos::installer;
using namespace logos::app_ui_backend;
namespace cbor = logos::sdk::cbor;
namespace trust = logos::trust;

int g_failures = 0;
int g_checks = 0;

#define CHECK(cond)                                                                      \
    do {                                                                                 \
        ++g_checks;                                                                      \
        if (!(cond)) {                                                                   \
            std::cerr << "FAIL [" << __FILE__ << ":" << __LINE__ << "]: " #cond << "\n"; \
            ++g_failures;                                                                \
        }                                                                                \
    } while (0)

std::vector<std::uint8_t> makePubKey48(std::uint8_t seed) {
    std::vector<std::uint8_t> pk(48);
    for (std::size_t i = 0; i < 48; ++i) pk[i] = static_cast<std::uint8_t>((seed * 23u + i * 7u) & 0xffu);
    return pk;
}

std::vector<std::uint8_t> bytesOf(std::string_view s) {
    return std::vector<std::uint8_t>(s.begin(), s.end());
}

class FakePm final : public IPackageManagerClient {
public:
    std::vector<CatalogEntryRecord> catalog;
    std::vector<InstalledPackageInput> installed;
    std::vector<std::uint8_t> pk = makePubKey48(11);
    std::optional<logos::sdk::Failure> fail_reads;
    int list_calls = 0;
    int watch_starts = 0;
    std::function<void()> on_changed;

    logos::sdk::Result<std::vector<CatalogEntryRecord>> listPackages(std::string_view) override {
        ++list_calls;
        if (fail_reads) return logos::sdk::unexpected(*fail_reads);
        return catalog;
    }
    logos::sdk::Result<std::vector<InstalledPackageInput>> listInstalledPackages(std::string_view) override {
        if (fail_reads) return logos::sdk::unexpected(*fail_reads);
        return installed;
    }
    logos::sdk::Result<InspectResultRecord> inspectPackage(
        std::string_view package, std::string_view version, const std::optional<PackageSourceSpec>&) override {
        InspectResultRecord rec;
        rec.package = std::string(package);
        rec.version = version.empty() ? "1.0.0" : std::string(version);
        rec.signing_profile = std::string(trust::kSigningProfileSlhDsa192s);
        rec.signer_kid = bytesOf("logos-apps-2026");
        rec.signer_public_key = pk;
        rec.manifest_digest = "abcdef0123456789";
        rec.offered_variants = {"linux-x86_64", "darwin-arm64"};
        if (package == "chat-ui" || package == "wallet-ui") {
            rec.artifacts.push_back({.id = "basecamp-app-meta", .kind = "data"});
            BasecampAppMeta m;
            m.display_name = (package == "chat-ui") ? "Logos Chat" : "Logos Wallet";
            m.description = (package == "chat-ui") ? "Encrypted messaging" : "Self-custodial wallet";
            m.category = (package == "chat-ui") ? "Communication" : "Finance";
            m.backend_module = std::string(package) + "_backend";
            m.main_qml = "Main.qml";
            rec.app_meta = m;
        }
        return rec;
    }
    logos::sdk::Result<void> watchInstalledPackages(std::function<void()> cb) override {
        ++watch_starts;
        on_changed = std::move(cb);
        return {};
    }
    void stopWatching() noexcept override { on_changed = nullptr; }
};

class FakeFetch final : public IStorageFetchClient {
public:
    std::vector<std::vector<std::uint8_t>> asked;
    std::optional<FetchFailure> fail;
    std::vector<std::uint8_t> object;
    logos::sdk::Result<StatAnswer> statObject(std::span<const std::uint8_t> locator) override {
        asked.emplace_back(locator.begin(), locator.end());
        if (fail) return StatAnswer{0, fail};
        return StatAnswer{object.size(), std::nullopt};
    }
    logos::sdk::Result<ReadAnswer> readObject(std::span<const std::uint8_t> locator, std::uint64_t offset,
                                              std::uint32_t length) override {
        asked.emplace_back(locator.begin(), locator.end());
        if (fail) return ReadAnswer{{}, fail};
        const auto end = std::min<std::uint64_t>(object.size(), offset + length);
        return ReadAnswer{std::vector<std::uint8_t>(object.begin() + static_cast<std::ptrdiff_t>(offset),
                                                    object.begin() + static_cast<std::ptrdiff_t>(end)),
                          std::nullopt};
    }
};

class FakeIntents final : public IIntentsClient {
public:
    std::vector<InstallRequestFields> installs;
    std::vector<UpgradeRequestFields> upgrades;
    std::vector<UninstallRequestFields> uninstalls;
    std::vector<std::pair<std::string, std::vector<std::uint8_t>>> invoked;
    std::vector<std::string> cancelled;
    std::map<std::string, IntentOutcomeRecord> outcomes;
    Events events;
    int seq = 0;

    IntentTicket next() {
        ++seq;
        return IntentTicket{"h" + std::to_string(seq), "r" + std::to_string(seq), false};
    }
    logos::sdk::Result<IntentTicket> confirmInstall(const InstallRequestFields& f) override {
        installs.push_back(f);
        return next();
    }
    logos::sdk::Result<IntentTicket> confirmUpgrade(const UpgradeRequestFields& f) override {
        upgrades.push_back(f);
        return next();
    }
    logos::sdk::Result<IntentTicket> confirmUninstall(const UninstallRequestFields& f) override {
        uninstalls.push_back(f);
        return next();
    }
    logos::sdk::Result<IntentTicket> invokeIntent(std::string_view intent, std::span<const std::uint8_t> params,
                                                  std::string_view) override {
        invoked.emplace_back(std::string(intent), std::vector<std::uint8_t>(params.begin(), params.end()));
        return next();
    }
    logos::sdk::Result<IntentOutcomeRecord> getIntentResult(std::string_view handle, std::string_view) override {
        auto it = outcomes.find(std::string(handle));
        if (it == outcomes.end()) return IntentOutcomeRecord{};
        return it->second;
    }
    logos::sdk::Result<bool> cancelIntent(std::string_view handle, std::string_view) override {
        cancelled.emplace_back(handle);
        return true;
    }
    void setEvents(Events e) override { events = std::move(e); }
};

template <class Arm, class Resp>
const Arm* armOf(const logos::sdk::Result<Resp>& r) {
    return r ? std::get_if<Arm>(&r->arm) : nullptr;
}
template <class Resp>
std::optional<::app_ui::Error_code> failureOf(const logos::sdk::Result<Resp>& r) {
    if (!r) return std::nullopt;
    return std::visit(
        [](const auto& a) -> std::optional<::app_ui::Error_code> {
            if constexpr (requires { a.failure.code; }) return a.failure.code;
            else return std::nullopt;
        },
        r->arm);
}

std::optional<::app_ui::App_row> rowNamed(AppManagerUiBackend& b, logos::sdk::Invocation& inv, std::string_view name) {
    auto snap = b.apps_snapshot(inv, {});
    if (!snap) return std::nullopt;
    for (const auto& r : snap->rows) if (!r.section_header && r.name == name) return r;
    return std::nullopt;
}

void seedCatalog(FakePm& pm) {
    // Two UI apps (carrying `basecamp-app-meta`) + one headless core module (must be filtered out!).
    pm.catalog.push_back({.package = "chat-ui", .version = "1.0.0", .source = {.kind = "lgx", .storage = "https", .object = bytesOf("https://releases.logos.co/chat-ui-1.0.0.lgx")}});
    pm.catalog.push_back({.package = "chat-ui", .version = "1.1.0", .source = {.kind = "lgx", .storage = "https", .object = bytesOf("https://releases.logos.co/chat-ui-1.1.0.lgx")}});
    pm.catalog.push_back({.package = "wallet-ui", .version = "2.0.0", .source = {.kind = "lgx", .storage = "https", .object = bytesOf("https://releases.logos.co/wallet-ui-2.0.0.lgx")}});
    pm.catalog.push_back({.package = "headless-core-module", .version = "3.0.0", .source = {.kind = "lgx", .storage = "https", .object = bytesOf("https://releases.logos.co/headless-3.0.0.lgx")}});
}

trust::TrustDocument trustFor(const FakePm& pm) {
    trust::TrustDocument doc;
    doc.revision = 1;
    doc.anchors = {{.kid = bytesOf("logos-apps-2026"), .public_key = pm.pk, .packages = {"chat-ui", "wallet-ui"}, .development = false, .display_name = "Logos Apps"}};
    return doc;
}

void testReads() {
    std::cout << "[reads] apps only, the watch, and nothing shown as empty that was not read...\n";
    FakePm pm;
    seedCatalog(pm);
    FakeIntents intents;
    logos::sdk::Services svc{};
    logos::sdk::Invocation inv(svc);
    AppManagerUiBackend backend(svc, &pm, nullptr, &intents);
    backend.setTrustDocument(trustFor(pm), true);

    auto ref = backend.refresh(inv, {});
    const auto* ok = armOf<::app_ui::Refresh_response_AR_Map_loaded_total_apps_visible_apps>(ref);
    CHECK(ok && ok->loaded && ok->total_apps == 2 && ok->visible_apps == 2);
    auto vs = backend.get_view_state(inv, {});
    CHECK(vs && vs->loaded && vs->total_apps == 2 && vs->requests_available && vs->waiting_requests == 0);
    CHECK(vs && vs->catalog_state == 0);

    // Snapshot: 1 section header + 2 app rows = 3 rows total
    auto snap = backend.apps_snapshot(inv, {});
    CHECK(snap && snap->total == 3 && snap->rows.size() == 3);
    if (snap && snap->rows.size() == 3) {
        CHECK(snap->rows[0].section_header);
        CHECK(snap->rows[1].name != "headless-core-module" && snap->rows[2].name != "headless-core-module");
    }

    // The watch is started once and each event reads again.
    CHECK(pm.watch_starts == 1);
    (void)backend.refresh(inv, {});
    CHECK(pm.watch_starts == 1);
    const int before = pm.list_calls;
    if (pm.on_changed) pm.on_changed();
    CHECK(pm.list_calls == before + 1);

    auto det_ok = backend.show_details(inv, {.name = "chat-ui"});
    const auto* d = armOf<::app_ui::Show_details_response_AR_Map_available_versions_dependencies_row>(det_ok);
    CHECK(d && d->row.display_name == "Logos Chat" && d->available_versions.size() == 2);
    auto det_miss = backend.show_details(inv, {.name = "headless-core-module"});
    CHECK(failureOf(det_miss) == ::app_ui::Error_code::Not_found);
    auto sel = backend.select_version(inv, {.name = "chat-ui", .version = "1.0.0"});
    CHECK((armOf<::app_ui::Select_version_response_AR_Map_selected_version>(sel) != nullptr));
    auto cls = backend.close_details(inv, {});
    CHECK(cls && cls->closed);
    auto flt = backend.set_filter(inv, {.category = std::string("Finance")});
    CHECK(flt && flt->visible_apps == 1 && flt->total_apps == 2);

    // Control: no Package Manager client is `not-connected`, never an empty list.
    AppManagerUiBackend none(svc, nullptr, nullptr, &intents);
    CHECK(failureOf(none.refresh(inv, {})) == ::app_ui::Error_code::Not_connected);
    auto nvs = none.get_view_state(inv, {});
    CHECK(nvs && !nvs->loaded && !nvs->load_error.empty());

    FakePm starting;
    starting.fail_reads = logos::sdk::Failure(logos::sdk::ErrorCode::NotReady, "starting");
    AppManagerUiBackend early(svc, &starting, nullptr, &intents);
    CHECK(failureOf(early.refresh(inv, {})) == ::app_ui::Error_code::Not_ready);
    auto evs = early.get_view_state(inv, {});
    CHECK(evs && !evs->loaded && evs->load_error == "catalog not available yet");
}

void testCatalogLocator() {
    std::cout << "[catalog] the configured locator only, its failures as given...\n";
    FakePm pm;
    seedCatalog(pm);
    FakeIntents intents;
    logos::sdk::Services svc{};
    logos::sdk::Invocation inv(svc);
    UiCatalogMetadata meta;
    meta.sequence = 5;
    UiCatalogMetadataEntry e;
    e.package = "wallet-ui";
    e.version = "2.0.0";
    e.display_name = "Wallet";
    e.standalone_source = PackageSourceSpec{.kind = "lgx", .storage = "https", .object = bytesOf("https://elsewhere.example/ui.cbor")};
    meta.entries.push_back(e);
    const auto locator = bytesOf("https://catalog.logos.co/ui-catalog.cbor");

    FakeFetch fetch;
    fetch.object = encodeUiCatalogMetadataCbor(meta);
    AppManagerUiBackend configured(svc, &pm, &fetch, &intents, locator);
    CHECK(configured.refresh(inv, {}).has_value());
    CHECK(!fetch.asked.empty());
    for (const auto& l : fetch.asked) CHECK(l == locator);
    auto vs = configured.get_view_state(inv, {});
    CHECK(vs && vs->catalog_state == 1);

    // Control: with no locator configured nothing is fetched, whatever the catalog names.
    FakeFetch idle;
    idle.object = fetch.object;
    AppManagerUiBackend unconfigured(svc, &pm, &idle, &intents);
    CHECK(unconfigured.refresh(inv, {}).has_value());
    CHECK(idle.asked.empty());

    FakeFetch notready;
    notready.fail = FetchFailure{"not-ready", "starting"};
    AppManagerUiBackend early(svc, &pm, &notready, &intents, locator);
    CHECK(early.refresh(inv, {}).has_value());
    auto evs = early.get_view_state(inv, {});
    CHECK(evs && evs->catalog_state == 2 && evs->catalog_error == "catalog not available yet");

    FakeFetch unlisted;
    unlisted.fail = FetchFailure{"unavailable", "host not in allowed_hosts"};
    AppManagerUiBackend refused(svc, &pm, &unlisted, &intents, locator);
    CHECK(refused.refresh(inv, {}).has_value());
    auto rvs = refused.get_view_state(inv, {});
    CHECK(rvs && rvs->catalog_state == 3 && rvs->catalog_error == "unavailable: host not in allowed_hosts");
    CHECK(unlisted.asked.size() == 1);
}

void testRequests() {
    std::cout << "[requests] confirmations and the launch intent, answered with a handle...\n";
    FakePm pm;
    seedCatalog(pm);
    FakeIntents intents;
    logos::sdk::Services svc{};
    logos::sdk::Invocation inv(svc);
    AppManagerUiBackend backend(svc, &pm, nullptr, &intents);
    backend.setTrustDocument(trustFor(pm), true);
    CHECK(backend.refresh(inv, {}).has_value());

    auto inst = backend.request_install(inv, {.name = "chat-ui", .version = std::string("1.0.0")});
    const auto* asked = armOf<::app_ui::Request_install_response_AR_Map_handle_name_version>(inst);
    CHECK(asked && asked->handle == "h1" && asked->version == "1.0.0");
    CHECK(intents.installs.size() == 1);
    if (!intents.installs.empty()) {
        CHECK(intents.installs[0].package_name == "chat-ui" && intents.installs[0].version == "1.0.0");
        CHECK(!intents.installs[0].signer_kid.empty());
        CHECK(!intents.installs[0].source.has_value());
    }
    auto row = rowNamed(backend, inv, "chat-ui");
    CHECK(row && row->request_state == 1 && row->request_message == "waiting for approval");
    auto vs = backend.get_view_state(inv, {});
    CHECK(vs && vs->waiting_requests == 1);

    intents.outcomes["h1"] = IntentOutcomeRecord{.resolved = true, .approved = false, .resolution = "denied"};
    if (intents.events.on_settled) intents.events.on_settled("h1");
    row = rowNamed(backend, inv, "chat-ui");
    CHECK(row && row->request_state == 3 && row->request_message == "denied");

    // From an address: passed as given. A file on this machine is refused before anything is asked.
    auto addr = backend.request_install(inv, {.name = "wallet-ui", .object = bytesOf("https://releases.logos.co/w.lgx"), .storage = std::string("https")});
    CHECK((armOf<::app_ui::Request_install_response_AR_Map_handle_name_version>(addr) != nullptr));
    CHECK(intents.installs.size() == 2 && intents.installs[1].source &&
          intents.installs[1].source->object == bytesOf("https://releases.logos.co/w.lgx"));
    auto local = backend.request_install(inv, {.name = "x", .object = bytesOf("/tmp/x.lgx"), .storage = std::string("local")});
    CHECK(failureOf(local) == ::app_ui::Error_code::Invalid_request);
    auto file = backend.request_install(inv, {.name = "x", .object = bytesOf("file:///tmp/x.lgx"), .storage = std::string("https")});
    CHECK(failureOf(file) == ::app_ui::Error_code::Invalid_request);
    auto half = backend.request_install(inv, {.name = "x", .storage = std::string("https")});
    CHECK(failureOf(half) == ::app_ui::Error_code::Invalid_request);
    CHECK(intents.installs.size() == 2);

    // Upgrade: `confirm_upgrade` from the installed version, never `update_package`.
    InstalledPackageInput old;
    old.name = "chat-ui";
    old.version = "1.0.0";
    old.signer_kid = bytesOf("logos-apps-2026");
    old.signer_public_key = pm.pk;
    pm.installed = {old};
    CHECK(backend.refresh(inv, {}).has_value());
    auto up = backend.request_upgrade(inv, {.name = "chat-ui", .target_version = std::string("1.1.0")});
    const auto* up_ok = armOf<::app_ui::Request_upgrade_response_AR_Map_from_version_handle_name_to_version>(up);
    CHECK(up_ok && up_ok->from_version == "1.0.0" && up_ok->to_version == "1.1.0");
    CHECK(intents.upgrades.size() == 1 && intents.upgrades[0].from_version == "1.0.0");

    auto un = backend.request_uninstall(inv, {.name = "chat-ui"});
    const auto* un_ok = armOf<::app_ui::Request_uninstall_response_AR_Map_handle_name_version>(un);
    CHECK(un_ok && un_ok->version == "1.0.0");
    CHECK(intents.uninstalls.size() == 1 && intents.uninstalls[0].package_name == "chat-ui");
    CHECK(failureOf(backend.request_uninstall(inv, {.name = "wallet-ui"})) == ::app_ui::Error_code::Not_found);

    // Launch: `basecamp.apps.launch` with `{app: name}`, answered with the handle.
    auto lnch = backend.launch_app(inv, {.name = "chat-ui"});
    const auto* l = armOf<::app_ui::Launch_app_response_AR_Map_handle>(lnch);
    CHECK(l && !l->handle.empty());
    CHECK(intents.invoked.size() == 1 && intents.invoked[0].first == "basecamp.apps.launch");
    if (!intents.invoked.empty()) {
        auto params = cbor::decode(intents.invoked[0].second);
        const auto* app = params ? params->find("app") : nullptr;
        CHECK(app && app->text_view() == "chat-ui");
    }
    // Its outcome is pulled and it no longer waits (the event names the app it was to open).
    if (l) {
        intents.outcomes[l->handle] = IntentOutcomeRecord{.resolved = true, .approved = false, .resolution = "failed", .error_message = "no such app"};
        const auto waiting_before = backend.get_view_state(inv, {});
        if (intents.events.on_settled) intents.events.on_settled(l->handle);
        const auto waiting_after = backend.get_view_state(inv, {});
        CHECK(waiting_before && waiting_after && waiting_after->waiting_requests + 1 == waiting_before->waiting_requests);
    }

    if (un_ok) {
        auto c = backend.cancel_request(inv, {.handle = un_ok->handle});
        CHECK((armOf<::app_ui::Cancel_request_response_AR_Map_cancelled>(c) != nullptr));
        CHECK(!intents.cancelled.empty() && intents.cancelled.back() == un_ok->handle);
    }

    // Control: no intents client, nothing asked; consent never fails open.
    FakePm pm2;
    seedCatalog(pm2);
    AppManagerUiBackend alone(svc, &pm2, nullptr, nullptr);
    CHECK(alone.refresh(inv, {}).has_value());
    auto vs2 = alone.get_view_state(inv, {});
    CHECK(vs2 && !vs2->requests_available);
    CHECK(failureOf(alone.request_install(inv, {.name = "chat-ui"})) == ::app_ui::Error_code::Not_connected);
    CHECK(failureOf(alone.request_uninstall(inv, {.name = "chat-ui"})) == ::app_ui::Error_code::Not_connected);
    CHECK(failureOf(alone.request_upgrade(inv, {.name = "chat-ui"})) == ::app_ui::Error_code::Not_connected);
    CHECK(failureOf(alone.launch_app(inv, {.name = "chat-ui"})) == ::app_ui::Error_code::Not_connected);
    CHECK(failureOf(alone.cancel_request(inv, {.handle = "h1"})) == ::app_ui::Error_code::Not_connected);
}

// What the shipped module asks the Runtime for: each `establish_route` request it sends.
std::mutex g_rc_mu;
std::vector<std::vector<std::uint8_t>> g_establish_requests;

std::string failureCodeIn(const std::uint8_t* p, std::size_t n) {
    auto dec = cbor::decode({p, n});
    if (!dec) return "";
    const auto* f = dec->find("failure");
    const auto* c = f ? f->find("code") : nullptr;
    return c ? std::string(c->text_view()) : "";
}

void testCAbiDlopen(const char* lib_path) {
    std::cout << "[abi] the shipped module: its routes' provider and access, and fail-closed requests...\n";
    void* handle = dlopen(lib_path, RTLD_NOW | RTLD_LOCAL);
    CHECK(handle != nullptr);
    if (!handle) {
        std::cerr << "dlopen error: " << dlerror() << "\n";
        return;
    }

    using NameFn = const char* (*)();
    using InitFn = logos_result_t (*)(const logos_module_init_input_t*, void**);
    using DispatchFn = logos_result_t (*)(void*, const char*, const std::uint8_t*, std::size_t,
                                          std::uint8_t**, std::size_t*);
    using FreeFn = void (*)(void*, std::uint8_t*);
    using DestroyFn = void (*)(void*);

    auto fn_name = reinterpret_cast<NameFn>(dlsym(handle, "logos_app_manager_ui_backend_MODULE_name"));
    auto fn_init = reinterpret_cast<InitFn>(dlsym(handle, "logos_app_manager_ui_backend_MODULE_init"));
    auto fn_dispatch = reinterpret_cast<DispatchFn>(dlsym(handle, "logos_app_manager_ui_backend_MODULE_dispatch"));
    auto fn_free = reinterpret_cast<FreeFn>(dlsym(handle, "logos_app_manager_ui_backend_MODULE_free"));
    auto fn_destroy = reinterpret_cast<DestroyFn>(dlsym(handle, "logos_app_manager_ui_backend_MODULE_destroy"));

    CHECK(fn_name && fn_init && fn_dispatch && fn_free && fn_destroy);
    if (!fn_name || !fn_init || !fn_dispatch || !fn_free || !fn_destroy) {
        dlclose(handle);
        return;
    }

    CHECK(std::strcmp(fn_name(), "app_manager_ui_backend") == 0);

    std::vector<std::string> emitted_events;
    auto publish_cb = [](void* ud, const char* ev_id, const std::uint8_t*, std::size_t) -> logos_error_code_t {
        static_cast<std::vector<std::string>*>(ud)->emplace_back(ev_id);
        return LOGOS_OK;
    };

    struct StubRc {
        static logos_result_t call(const logos_runtime_control_binding_t*, const char* method,
                                   const std::uint8_t* req, std::size_t len, std::uint8_t**, std::size_t*) {
            if (method != nullptr && std::strcmp(method, "establish_route") == 0) {
                std::lock_guard lock(g_rc_mu);
                g_establish_requests.emplace_back(req, req + len);
            }
            return {LOGOS_ERR_NOT_READY, nullptr, nullptr, 0};
        }
        static void rel_resp(const logos_runtime_control_binding_t*, std::uint8_t*, std::size_t) {}
        static logos_result_t sub(const logos_runtime_control_binding_t*, const char*,
                                  logos_event_handler_t, void*, std::uint64_t*) {
            return {LOGOS_ERR_NOT_READY, nullptr, nullptr, 0};
        }
        static logos_result_t unsub(const logos_runtime_control_binding_t*, std::uint64_t) {
            return {LOGOS_OK, nullptr, nullptr, 0};
        }
        static logos_result_t mat(const logos_runtime_control_binding_t*, const char*,
                                  const std::uint8_t*, const std::uint8_t*,
                                  std::size_t, logos_route_handle_t*) {
            return {LOGOS_ERR_NOT_READY, nullptr, nullptr, 0};
        }
        static logos_result_t conn(const logos_runtime_control_binding_t*, const std::uint8_t*,
                                   std::size_t, const std::uint8_t*, logos_runtime_control_binding_t*) {
            return {LOGOS_ERR_NOT_READY, nullptr, nullptr, 0};
        }
        static void rel(logos_runtime_control_binding_t*) {}
        static logos_result_t prep(const logos_runtime_control_binding_t*, const char*,
                                   const std::uint8_t*, std::size_t, const logos_async_options_t*,
                                   const logos_async_callbacks_t*, logos_async_call_t*) {
            return {LOGOS_ERR_NOT_READY, nullptr, nullptr, 0};
        }
        static logos_result_t obs(const logos_runtime_control_binding_t*,
                                  logos_subscription_end_handler_t, void*) {
            return {LOGOS_OK, nullptr, nullptr, 0};
        }
        static logos_result_t caller(const logos_invocation_context_t*, logos_caller_view_t* out) {
            static const char kRt[] = "test-rt";
            static const char kMod[] = "basecamp_bridge";
            out->kind = LOGOS_CALLER_MODULE;
            out->runtime_instance_id = {reinterpret_cast<const std::uint8_t*>(kRt), sizeof(kRt) - 1u};
            out->module_instance_id = {reinterpret_cast<const std::uint8_t*>(kMod), sizeof(kMod) - 1u};
            return {LOGOS_OK, nullptr, nullptr, 0};
        }
        static bool is_cancelled(const logos_invocation_context_t*) { return false; }
        static logos_result_t inv_pub(const logos_invocation_context_t*, const char*,
                                      const std::uint8_t*, std::size_t) {
            return {LOGOS_OK, nullptr, nullptr, 0};
        }
        static const logos_invocation_context_t* current(void* st) {
            return static_cast<const logos_invocation_context_t*>(st);
        }
    };

    logos_runtime_control_vtable_t rc_vt{};
    rc_vt.abi_version = logos::sdk::kRuntimeControlVtableAbiVersion;
    rc_vt.struct_size = sizeof(rc_vt);
    rc_vt.call = &StubRc::call;
    rc_vt.release_response = &StubRc::rel_resp;
    rc_vt.subscribe = &StubRc::sub;
    rc_vt.unsubscribe = &StubRc::unsub;
    rc_vt.materialize_route = &StubRc::mat;
    rc_vt.connect_remote = &StubRc::conn;
    rc_vt.release = &StubRc::rel;
    rc_vt.prepare_call = &StubRc::prep;
    rc_vt.observe_subscription_end = &StubRc::obs;
    logos_runtime_control_binding_t rc_binding{&rc_vt, &rc_vt};

    logos_invocation_context_vtable_t inv_vt{};
    inv_vt.abi_version = logos::sdk::kInvocationContextAbiVersion;
    inv_vt.struct_size = sizeof(inv_vt);
    inv_vt.caller = &StubRc::caller;
    inv_vt.is_cancelled = &StubRc::is_cancelled;
    inv_vt.publish = &StubRc::inv_pub;
    logos_invocation_context_t inv_ctx{&inv_vt, &inv_vt};

    logos_module_init_input_t init_in{};
    init_in.abi_version = logos::sdk::kModuleInitAbiVersion;
    init_in.struct_size = sizeof(init_in);
    init_in.runtime_control = &rc_binding;
    init_in.publish = publish_cb;
    init_in.publish_user_data = &emitted_events;
    init_in.invocation_access = logos_invocation_access_t{&inv_ctx, &StubRc::current};

    void* ctx = nullptr;
    const logos_result_t r_init = fn_init(&init_in, &ctx);
    CHECK(r_init.code == LOGOS_OK && ctx != nullptr);

    const auto empty_map = cbor::encode(cbor::Value::map({}));
    std::uint8_t* resp_ptr = nullptr;
    std::size_t resp_len = 0;

    const logos_result_t r_vs = fn_dispatch(ctx, "get_view_state", empty_map.data(), empty_map.size(), &resp_ptr, &resp_len);
    CHECK(r_vs.code == LOGOS_OK && resp_ptr != nullptr && resp_len > 0);
    if (resp_ptr) {
        auto dec = cbor::decode({resp_ptr, resp_len});
        CHECK(dec.has_value() && dec->kind() == cbor::Kind::Map);
        CHECK(dec->find("online") != nullptr);
        fn_free(ctx, resp_ptr);
    }

    resp_ptr = nullptr;
    resp_len = 0;
    const logos_result_t r_snap = fn_dispatch(ctx, "apps_snapshot", empty_map.data(), empty_map.size(), &resp_ptr, &resp_len);
    CHECK(r_snap.code == LOGOS_OK && resp_ptr != nullptr && resp_len > 0);
    if (resp_ptr) {
        auto dec = cbor::decode({resp_ptr, resp_len});
        CHECK(dec.has_value() && dec->kind() == cbor::Kind::Map);
        CHECK(dec->find("revision") != nullptr);
        fn_free(ctx, resp_ptr);
    }

    const auto flt_req = cbor::encode(cbor::Value::map({
        {cbor::Value::text("search_text"), cbor::Value::text("chat")},
    }));
    resp_ptr = nullptr;
    resp_len = 0;
    const logos_result_t r_flt = fn_dispatch(ctx, "set_filter", flt_req.data(), flt_req.size(), &resp_ptr, &resp_len);
    CHECK(r_flt.code == LOGOS_OK && resp_ptr != nullptr);
    if (resp_ptr) fn_free(ctx, resp_ptr);
    CHECK(!emitted_events.empty());

    // The shipped factory: Package Manager reads on a route of their own, at `package_manager`, asking for
    // the reads and the watch only. The Runtime is not ready here: the read answers `not-ready`.
    resp_ptr = nullptr;
    resp_len = 0;
    const logos_result_t r_ref = fn_dispatch(ctx, "refresh", empty_map.data(), empty_map.size(), &resp_ptr, &resp_len);
    CHECK(r_ref.code == LOGOS_OK && resp_ptr != nullptr);
    if (resp_ptr) {
        CHECK(failureCodeIn(resp_ptr, resp_len) == "not-ready");
        fn_free(ctx, resp_ptr);
    }
    {
        logos::installer::RouteClientOptions at_pm;
        at_pm.provider = logos::sdk::RouteProviderAddress{"package_manager", std::nullopt};
        const auto expected = logos::installer::packageManagerReadRoute(at_pm);
        std::lock_guard lock(g_rc_mu);
        // Each request the shipped module sent (the watch thread adds some, so how many varies):
        // the first one that is not as expected, or none.
        auto problemIn = [&](const std::vector<std::uint8_t>& bytes) -> std::string {
            auto dec = cbor::decode(bytes);
            if (!dec) return "not CBOR";
            const auto* prov = dec->find("provider");
            const auto* name = prov ? prov->find("provider") : nullptr;
            if (!name || name->text_view() != "package_manager") return "provider is not package_manager";
            const auto* access = dec->find("access");
            const auto* methods = access ? access->find("methods") : nullptr;
            const auto* subs = access ? access->find("subscribe_events") : nullptr;
            const auto* pubs = access ? access->find("publish_events") : nullptr;
            // list_packages, list_installed_packages, inspect_package, watch_installed_packages: no write.
            if (!methods || methods->items().size() != 4u) return "not the four read methods";
            if (!expected.access.methods || methods->items().size() != expected.access.methods->size())
                return "not the read route's methods";
            for (std::size_t i = 0; i < methods->items().size(); ++i) {
                const auto got = methods->items()[i].data();
                const auto& want = (*expected.access.methods)[i];
                if (!std::equal(got.begin(), got.end(), want.begin(), want.end())) return "a method root differs";
            }
            if (!subs || subs->items().size() != 1u) return "not the one changed event";
            if (!pubs || !pubs->items().empty()) return "publishes";
            return "";
        };
        CHECK(!g_establish_requests.empty());
        std::string problem;
        for (const auto& bytes : g_establish_requests) {
            problem = problemIn(bytes);
            if (!problem.empty()) break;
        }
        if (!problem.empty()) std::cerr << "establish_route: " << problem << "\n";
        CHECK(problem.empty());
    }

    // No intents_module instance is configured: a request or a launch is refused, never answered as done.
    for (const char* method : {"request_install", "launch_app"}) {
        const auto req = cbor::encode(cbor::Value::map({
            {cbor::Value::text("name"), cbor::Value::text("chat-ui")},
        }));
        resp_ptr = nullptr;
        resp_len = 0;
        const logos_result_t r = fn_dispatch(ctx, method, req.data(), req.size(), &resp_ptr, &resp_len);
        CHECK(r.code == LOGOS_OK && resp_ptr != nullptr);
        if (resp_ptr) {
            CHECK(failureCodeIn(resp_ptr, resp_len) == "not-connected");
            fn_free(ctx, resp_ptr);
        }
    }

    fn_destroy(ctx);
    dlclose(handle);
}

}  // namespace

int main(int argc, char** argv) {
    testReads();
    testCatalogLocator();
    testRequests();
    if (argc >= 2) {
        testCAbiDlopen(argv[1]);
    }
    if (g_failures != 0) {
        std::cerr << "APP_UI_BACKEND_TESTS_FAILED: " << g_failures << " assertion(s)\n";
        return 1;
    }
    std::cout << "APP_UI_BACKEND_TESTS_OK (" << g_checks << " checks passed)\n";
    return 0;
}
