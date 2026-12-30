#include "AppManagerBackend.hpp"

#include <logos/installer/core/PackageTrust.hpp>
#include <logos/sdk/cbor.hpp>

#include <algorithm>
#include <optional>

namespace logos::app_ui_backend {

namespace {

using namespace ::logos::installer;
namespace cbor = ::logos::sdk::cbor;
using ::logos::sdk::Result;

template <class Resp, class FailArm>
Resp makeFailureResp(::app_ui::Error_code code, std::string msg) {
    FailArm f;
    f.failure.code = code;
    if (!msg.empty()) f.failure.message = std::move(msg);
    Resp r;
    r.arm = std::move(f);
    return r;
}

std::string truncate(std::string_view sv, std::size_t max_len) {
    if (sv.size() <= max_len) return std::string(sv);
    return std::string(sv.substr(0, max_len));
}

constexpr std::string_view kCatalogNotReady = "catalog not available yet";
constexpr std::string_view kNoConsent = "no intents_module route: requests cannot be asked";
constexpr std::string_view kLaunchIntent = "basecamp.apps.launch";
constexpr std::string_view kRepositoriesIntent = "basecamp.repositories.manage";
constexpr std::string_view kOwnStoreBinding = "local";  // what `package_manager.storage` calls this machine's own store
constexpr std::string_view kNoCatalogueSection = "installed";

// Consent never fails open: with no intents client, nothing is requested.
std::optional<std::string> notConnected(const IPackageManagerClient* pm, const IIntentsClient* intents) {
    if (!pm) return std::string("logos_package_manager route not connected");
    if (!intents) return std::string(kNoConsent);
    return std::nullopt;
}

::app_ui::Error_code errorCodeOf(const ::logos::sdk::Failure& f) {
    using ::logos::sdk::ErrorCode;
    const std::string msg = f.message.value_or("");
    if (msg.starts_with("trust-blocked")) return ::app_ui::Error_code::Trust_blocked;
    switch (f.code) {
        case ErrorCode::NotReady: return ::app_ui::Error_code::Not_ready;
        case ErrorCode::InvalidParams: return ::app_ui::Error_code::Invalid_request;
        case ErrorCode::Cancelled: return ::app_ui::Error_code::Cancelled;
        default: break;
    }
    if (msg.starts_with("package-not-found") || msg.starts_with("unknown-handle")) return ::app_ui::Error_code::Not_found;
    return ::app_ui::Error_code::Operation_failed;
}

std::string messageOf(const ::logos::sdk::Failure& f, std::string_view fallback) {
    return truncate(f.message.value_or(std::string(fallback)), 512);
}

std::string catalogErrorText(const CatalogClient::CatalogRead& read) {
    using State = CatalogClient::CatalogRead::State;
    switch (read.state) {
        case State::NotConfigured: return "";
        case State::Ok: return "";
        case State::NotReady: return std::string(kCatalogNotReady);
        case State::Failed: break;
    }
    // As the provider gave it: an unlisted host is shown, never retried.
    if (read.detail.empty()) return read.code;
    return read.code + ": " + read.detail;
}

}  // namespace

BackendSettings settingsOf(const ::app_ui_config::Config& config) {
    BackendSettings settings;
    settings.intents = config.intents;
    if (config.catalog) {
        settings.catalog_provider = config.catalog->provider;
        settings.catalog_locator = config.catalog->locator;
    }
    return settings;
}

struct AppManagerUiBackend::OwnedClients {
    std::unique_ptr<RoutePackageManagerClient> pm;
    std::unique_ptr<RouteStorageFetchClient> storage_fetch;
    std::unique_ptr<RouteIntentsClient> intents;
};

RouteOptions routeOptionsOf(const BackendSettings& settings) {
    RouteOptions routes;
    if (settings.catalog_provider && !settings.catalog_locator.empty()) {
        RouteClientOptions at_store;
        at_store.provider = ::logos::sdk::RouteProviderAddress{*settings.catalog_provider, std::nullopt};
        routes.storage_fetch = at_store;
    }
    // By contract: a route's provider is named by the id that the Runtime gave it, never by its instance.
    if (settings.intents) routes.intents = RouteClientOptions{};
    return routes;
}

std::unique_ptr<AppManagerUiBackend> AppManagerUiBackend::create(const ::logos::sdk::Services& svc,
                                                                 const BackendSettings& settings) {
    const RouteOptions routes = routeOptionsOf(settings);
    auto owned = std::make_unique<OwnedClients>();
    owned->pm = std::make_unique<RoutePackageManagerClient>(svc, routes.package_manager);
    if (routes.storage_fetch) owned->storage_fetch = std::make_unique<RouteStorageFetchClient>(svc, *routes.storage_fetch);
    if (routes.intents) {
        // App Manager also asks `basecamp.apps.launch` (`invoke_intent`).
        owned->intents = std::make_unique<RouteIntentsClient>(svc, *routes.intents, /*with_invoke=*/true);
    }
    return std::unique_ptr<AppManagerUiBackend>(
        new AppManagerUiBackend(svc, std::move(owned), settings.catalog_locator));
}

AppManagerUiBackend::AppManagerUiBackend(const ::logos::sdk::Services& svc,
                                         std::unique_ptr<OwnedClients> owned,
                                         std::vector<std::uint8_t> catalog_locator)
    : AppManagerUiBackend(svc, owned->pm.get(), owned->storage_fetch.get(), owned->intents.get(),
                          std::move(catalog_locator)) {
    owned_ = std::move(owned);
}

AppManagerUiBackend::AppManagerUiBackend(const ::logos::sdk::Services& svc,
                                         IPackageManagerClient* pm,
                                         IStorageFetchClient* storage_fetch,
                                         IIntentsClient* intents,
                                         std::vector<std::uint8_t> catalog_locator)
    : svc_(svc),
      pm_(pm),
      storage_fetch_(storage_fetch),
      intents_(intents),
      catalog_locator_(std::move(catalog_locator)),
      requests_(pm, intents, &catalog_.trustDocument()) {
    apps_.bind_services_publisher(svc_, "app_ui.apps_delta_event");
    if (intents_) {
        intents_->setEvents({
            .on_check = [this](const std::string& handle) { onRequestDue(handle); },
        });
    }
}

AppManagerUiBackend::~AppManagerUiBackend() {
    // The clients' threads call back into this backend: stop them before anything here goes.
    if (intents_) intents_->setEvents({});
    if (pm_) pm_->stopWatching();
    if (owned_) {
        if (owned_->intents) owned_->intents->close();
        if (owned_->storage_fetch) owned_->storage_fetch->close();
        if (owned_->pm) owned_->pm->close();
    }
}

void AppManagerUiBackend::setHostVariant(std::string variant) {
    std::lock_guard lock(mu_);
    host_variant_ = std::move(variant);
    if (!host_variant_.empty()) {
        catalog_.setValidVariants({host_variant_});
    } else {
        catalog_.setValidVariants({});
    }
    publishViewStateDelta();
}

void AppManagerUiBackend::setTrustDocument(::logos::trust::TrustDocument doc, bool loaded) {
    std::lock_guard lock(mu_);
    catalog_.setTrustDocument(std::move(doc), loaded);
    requests_.setTrustDocument(&catalog_.trustDocument());
}

void AppManagerUiBackend::setOnline(bool online) {
    std::lock_guard lock(mu_);
    online_ = online;
    publishViewStateDelta();
}

void AppManagerUiBackend::setDownloadStatus(std::string download_source, std::string storage_state) {
    std::lock_guard lock(mu_);
    download_source_ = std::move(download_source);
    storage_state_ = std::move(storage_state);
    publishViewStateDelta();
}

// A request of this backend's is due to be asked about (the intents client's schedule). [Fable, fix round,
// point 1] The question is asked without the backend's lock: it may wait for the call's timeout, and the
// view's calls do not wait behind it. The requester guards its own requests; the lock is taken only to note
// an outcome.
void AppManagerUiBackend::onRequestDue(const std::string& handle) {
    auto settled = requests_.settle(handle);
    if (!settled) return;
    std::lock_guard lock(mu_);
    noteSettledLocked(*settled);
}

// [G988; SPEC PKG l.1744-1745] The changed event arrives only through a pending watch's own call; the
// client keeps one pending and starts it again when it ends. Each start and each event reads again.
void AppManagerUiBackend::startWatchLocked() {
    if (watching_ || !pm_) return;
    auto started = pm_->watchInstalledPackages([this] { onInstalledPackagesChanged(); });
    watching_ = started.has_value();
}

::logos::sdk::Result<void> AppManagerUiBackend::refreshLocked() {
    loading_ = true;
    publishViewStateDelta();
    auto res = catalog_.refresh(*pm_, storage_fetch_, catalog_locator_);
    loading_ = false;
    if (!res) {
        // A read that is not ready is not an empty catalog.
        load_error_ = res.error().code == ::logos::sdk::ErrorCode::NotReady
            ? std::string(kCatalogNotReady)
            : res.error().message.value_or("catalog refresh failed");
        publishViewStateDelta();
        ::app_ui::Load_failed_event lfe{truncate(load_error_, 512)};
        (void)svc_.publish("app_ui.load_failed_event", lfe);
        return res;
    }
    loaded_ = true;
    load_error_.clear();
    enrichAppMetadataFromPm();
    rebuildAndPublish();
    return {};
}

// The same request, still with the person. The view offers a button until the row says that Basecamp was asked, which waits while the
// list is being read: a second click in that time is this request, not another sheet.
std::optional<PendingRequest> AppManagerUiBackend::waitingLocked(PendingRequest::Kind kind, const std::string& name,
                                                                   const std::string& version) const {
    const auto it = row_requests_.find(name);
    if (it == row_requests_.end() || it->second.state != RequestState::Waiting || it->second.kind != kind
        || it->second.version != version) return std::nullopt;
    const auto installed = catalog_.installedByName().find(name);
    const bool there = installed != catalog_.installedByName().end();
    if (it->second.doneWith(there, there ? installed->second.version : std::string{})) return std::nullopt;
    return PendingRequest{kind, it->second.handle, name, version};
}

void AppManagerUiBackend::noteRequestLocked(const PendingRequest& req) {
    if (req.package_name.empty()) return;
    row_requests_[req.package_name] = RowRequest{RequestState::Waiting, req.handle, "waiting for approval", req.kind, req.version};
    rebuildAndPublish();
}

void AppManagerUiBackend::noteSettledLocked(const SettledRequest& settled) {
    const auto& o = settled.outcome;
    const auto& r = settled.request;
    RequestState state = RequestState::Failed;
    if (o.approved) state = RequestState::Approved;
    else if (o.resolution == "denied") state = RequestState::Denied;
    else if (o.resolution == "cancelled") state = RequestState::Cancelled;
    else if (o.resolution == "expired") state = RequestState::Expired;
    else if (o.resolution == "unknown") state = RequestState::Unknown;
    std::string message = o.approved                     ? std::string("approved")
                          : state == RequestState::Unknown ? std::string("outcome not known")
                          : (o.resolution.empty() ? "failed" : o.resolution);
    if (!o.error_message.empty()) message += ": " + o.error_message;
    else if (!o.error_code.empty()) message += ": " + o.error_code;

    if (!r.package_name.empty()) {
        auto it = row_requests_.find(r.package_name);
        if (it == row_requests_.end() || it->second.handle == r.handle) {
            row_requests_[r.package_name] = RowRequest{state, r.handle, truncate(message, 512), r.kind, r.version};
        }
    }
    std::string name = r.package_name;
    if (auto it = intent_names_.find(r.handle); it != intent_names_.end()) {
        name = it->second;
        intent_names_.erase(it);
    }
    ::app_ui::Request_settled_event ev;
    ev.handle = truncate(r.handle, 128);
    ev.name = truncate(name, 128);
    ev.version = truncate(r.version, 128);
    ev.kind = static_cast<std::uint32_t>(r.kind);
    ev.resolution = truncate(o.resolution.empty() ? "failed" : o.resolution, 32);
    ev.approved = o.approved;
    ev.error = truncate(!o.error_message.empty() ? o.error_message : o.error_code, 512);
    (void)svc_.publish("app_ui.request_settled_event", ev);
    // An approved change is carried out by the shell; the watch brings what it changed. An outcome not
    // known may have been carried out too: read again.
    if (pm_ && (o.approved || state == RequestState::Unknown) && r.kind != PendingRequest::Kind::Intent)
        (void)refreshLocked();
    else rebuildAndPublish();
}

void AppManagerUiBackend::enrichAppMetadataFromPm() {
    if (!pm_) return;
    // Collect row keys first to avoid invalidating references while updating.
    struct Key { std::string name; std::string repo; std::string version; };
    std::vector<Key> keys;
    keys.reserve(catalog_.rows().size());
    for (const auto& r : catalog_.rows()) {
        keys.push_back({r.name, r.repository_url, r.version});
    }
    for (const auto& k : keys) {
        auto* row = catalog_.findMutableRow(k.name, k.repo);
        if (!row) continue;
        auto insp = pm_->inspectPackage(k.name, k.version);
        catalog_.noteInspection(k.name, k.version, insp ? std::nullopt : std::optional(insp.error()));
        if (!insp) continue;
        if (isUiAppPackage(insp->artifacts, insp->modules)) {
            row->package_type = "app";
            if (insp->app_meta) {
                if (!insp->app_meta->display_name.empty()) row->display_name = insp->app_meta->display_name;
                if (!insp->app_meta->description.empty()) row->description = insp->app_meta->description;
                if (!insp->app_meta->category.empty()) row->category = insp->app_meta->category;
                if (!insp->app_meta->main_qml.empty()) row->main_qml = insp->app_meta->main_qml;
                if (!insp->app_meta->icon.empty()) row->icon_url = insp->app_meta->icon;
                if (!insp->app_meta->backend_module.empty()) row->module_name = insp->app_meta->backend_module;
            }
        }
        if (!insp->manifest_digest.empty()) row->manifest_digest = insp->manifest_digest;
        if (!insp->signer_kid.empty()) {
            row->signer_kid = ::logos::trust::formatKid(insp->signer_kid);
        }
        if (!insp->signer_public_key.empty()) {
            row->signer_fingerprint = ::logos::trust::fingerprint(insp->signer_public_key);
        }
        ::logos::trust::Package tpkg = ::logos::trust::fromVerifiedPackage(
            k.name, k.version, insp->signing_profile, insp->signer_kid,
            insp->signer_public_key, insp->manifest_digest, true, catalog_.trustDocument());
        const auto consent = buildConsentPresentation(tpkg, insp->modules, catalog_.trustDocument());
        row->trust_status = consent.authenticated.trust_status;
    }
}

void AppManagerUiBackend::onInstalledPackagesChanged() {
    std::lock_guard lock(mu_);
    if (!pm_) return;
    (void)refreshLocked();
}

void AppManagerUiBackend::loadSnapshot(const std::vector<CatalogEntryRecord>& catalog,
                                       const std::vector<InstalledPackageInput>& installed,
                                       const std::optional<UiCatalogMetadata>& ui_meta) {
    std::lock_guard lock(mu_);
    catalog_.rebuildRows(catalog, installed, ui_meta);
    loaded_ = true;
    load_error_.clear();
    enrichAppMetadataFromPm();
    rebuildAndPublish();
}

// The row over a section's apps, from the first of them.
::app_ui::App_row AppManagerUiBackend::makeSectionHeaderRow(const ::app_ui::App_row& first) const {
    ::app_ui::App_row row{};
    row.section_header = true;
    row.section_key = first.section_key;
    row.section_label = first.section_label;
    row.source_key = first.source_key;
    row.repository_label = first.repository_label;
    return row;
}

::app_ui::App_row AppManagerUiBackend::toWireRow(const PackageRowData& row) const {
    ::app_ui::App_row out{};
    out.section_header = false;
    out.section_key = row.is_local_only ? std::string(kNoCatalogueSection) : truncate(row.source_key, 512);
    if (row.is_local_only) {
        out.repository_label = "Installed, not in a catalogue";
    } else if (auto it = repo_labels_.find(row.repository_url); it != repo_labels_.end()) {
        out.repository_label = truncate(it->second, 128);
    } else if (!row.repository_name.empty() && row.repository_name != kOwnStoreBinding) {
        out.repository_label = truncate(row.repository_name, 128);
    } else {
        // As Basecamp's settings call it: a catalogue whose files are in this machine's own store.
        out.repository_label = "Offline catalogue";
    }
    out.section_label = out.repository_label;
    out.name = truncate(row.name, 128);
    out.module_name = truncate(row.module_name.empty() ? row.name : row.module_name, 128);
    out.display_name = truncate(row.display_name.empty() ? row.name : row.display_name, 128);
    out.description = truncate(row.description, 512);
    out.category = truncate(row.category.empty() ? "General" : row.category, 64);
    out.version = truncate(row.version, 128);
    out.installed_version = truncate(row.installed_version, 128);
    out.manifest_digest = truncate(row.manifest_digest, 128);
    out.repository_url = truncate(row.repository_url, 512);
    out.source_key = truncate(row.source_key.empty() ? "local" : row.source_key, 512);
    out.install_status = toUInt(row.install_status);
    out.install_stage = toUInt(row.install_stage);
    out.row_action = toUInt(row.row_action);
    out.not_available_reason = toUInt(row.not_available_reason);
    out.download_source = toUInt(row.download_source);
    out.installed = row.is_installed;
    out.can_uninstall = row.can_uninstall;
    out.update_available = row.has_update;
    out.size_bytes = row.size_bytes;
    out.release_date = truncate(row.release_date, 64);
    out.download_received = row.download_received;
    out.download_total = row.download_total;
    out.download_transport = truncate(row.download_transport, 32);
    out.download_fell_back = row.download_fell_back;
    out.signer_kid = truncate(row.signer_kid, 128);
    out.signer_fingerprint = truncate(row.signer_fingerprint, 64);
    out.trust_status = truncate(row.trust_status.empty() ? "unknown" : row.trust_status, 32);
    out.claimed_signer_name = truncate(row.claimed_signer_name, 128);
    out.icon_url = truncate(row.icon_url, 512);
    out.main_qml = truncate(row.main_qml.empty() ? "Main.qml" : row.main_qml, 256);
    out.error_message = truncate(row.error_message, 512);
    out.request_state = 0;
    if (auto it = row_requests_.find(row.name); it != row_requests_.end() && !it->second.doneWith(row.is_installed, row.installed_version)) {
        out.request_state = static_cast<std::uint32_t>(it->second.state);
        out.request_message = truncate(it->second.message, 512);
    }
    return out;
}

void AppManagerUiBackend::rebuildAndPublish() {
    const auto& repos = catalog_.repositories();
    repo_labels_ = repositoryLabels(repos);
    repositories_total_ = static_cast<std::uint32_t>(repos.size());
    enabled_repositories_ = 0;
    unreachable_repositories_.clear();
    for (const auto& r : repos) {
        if (r.enabled) {
            ++enabled_repositories_;
            if (!r.reachable) {
                unreachable_repositories_.push_back(r.display_name.empty() ? r.name : r.display_name);
            }
        }
    }

    // Strictly filter to UI app packages (`package_type == "app"`, set from `id == "basecamp-app-meta"`).
    FilterCriteria fc;
    fc.type_scope = {"app"};
    fc.search_text = search_text_;
    fc.category_filter = (category_ == "All") ? std::string{} : category_;
    fc.install_state = static_cast<InstallStateFilter>(install_state_);
    fc.show_unavailable = show_unavailable_;
    fc.source_order = sourceOrder(repos);
    fc.sort_role = "display_name";
    fc.sort_direction = SortDirection::Ascending;

    FilterResult res = filterAndSortPackages(catalog_.rows(), fc);
    std::stable_partition(res.rows.begin(), res.rows.end(), [](const PackageRowData& r) { return !r.is_local_only; });
    total_apps_ = res.total_in_scope;
    available_apps_ = res.available_here_count;
    visible_apps_ = res.total_matched;

    categories_ = {"All"};
    for (const auto& c : res.categories) categories_.push_back(c);

    // Emit sectioned rows matching AppSections: section header row before each section's apps
    std::vector<::app_ui::App_row> sectioned;
    std::string current_section;
    for (const auto& r : res.rows) {
        const auto wire = toWireRow(r);
        if (wire.section_key != current_section) {
            current_section = wire.section_key;
            sectioned.push_back(makeSectionHeaderRow(wire));
        }
        sectioned.push_back(wire);
    }

    // The same rows in the same places change where they are. A reset has the view build each of them anew: a press on one that is under
    // way never becomes a click, and an open menu goes. The list is read again after every install, often without a change.
    const auto samePlace = [](const ::app_ui::App_row& a, const ::app_ui::App_row& b) {
        return a.section_header == b.section_header && a.section_key == b.section_key && a.name == b.name
            && a.repository_url == b.repository_url;
    };
    if (!sectioned.empty() && std::ranges::equal(apps_.rows(), sectioned, samePlace)) apps_.update_range(0, std::move(sectioned));
    else apps_.reset(std::move(sectioned));
    publishViewStateDelta();
}

void AppManagerUiBackend::publishViewStateDelta() {
    ::app_ui::View_state_changed_event ev;
    ev.loading = loading_;
    ev.loaded = loaded_;
    ev.load_error = load_error_;
    ev.online = online_;
    ev.download_source = download_source_;
    ev.storage_state = storage_state_;
    ev.host_variant = host_variant_;
    ev.repositories_total = repositories_total_;
    ev.enabled_repositories = enabled_repositories_;
    ev.unreachable_repositories = unreachable_repositories_;
    ev.categories = categories_;
    ev.visible_apps = visible_apps_;
    ev.total_apps = total_apps_;
    ev.available_apps = available_apps_;
    ev.search_text = search_text_;
    ev.category = category_;
    ev.install_state = install_state_;
    ev.show_unavailable = show_unavailable_;
    ev.selected_app_name = selected_app_name_;
    ev.waiting_requests = static_cast<std::uint32_t>(requests_.pending().size());
    ev.requests_available = intents_ != nullptr;
    ev.catalog_state = static_cast<std::uint32_t>(catalog_.lastCatalogRead().state);
    ev.catalog_error = truncate(catalogErrorText(catalog_.lastCatalogRead()), 512);
    (void)svc_.publish("app_ui.view_state_changed_event", ev);
}

Result<::app_ui::Get_view_state_response> AppManagerUiBackend::get_view_state(
    ::logos::sdk::Invocation&, const ::app_ui::Get_view_state_request&) {
    std::lock_guard lock(mu_);
    ::app_ui::Get_view_state_response resp;
    resp.loading = loading_;
    resp.loaded = loaded_;
    resp.load_error = load_error_;
    resp.online = online_;
    resp.download_source = download_source_;
    resp.storage_state = storage_state_;
    resp.host_variant = host_variant_;
    resp.repositories_total = repositories_total_;
    resp.enabled_repositories = enabled_repositories_;
    resp.unreachable_repositories = unreachable_repositories_;
    resp.categories = categories_;
    resp.visible_apps = visible_apps_;
    resp.total_apps = total_apps_;
    resp.available_apps = available_apps_;
    resp.search_text = search_text_;
    resp.category = category_;
    resp.install_state = install_state_;
    resp.show_unavailable = show_unavailable_;
    resp.selected_app_name = selected_app_name_;
    resp.waiting_requests = static_cast<std::uint32_t>(requests_.pending().size());
    resp.requests_available = intents_ != nullptr;
    resp.catalog_state = static_cast<std::uint32_t>(catalog_.lastCatalogRead().state);
    resp.catalog_error = truncate(catalogErrorText(catalog_.lastCatalogRead()), 512);
    return resp;
}

Result<::app_ui::Apps_snapshot_response> AppManagerUiBackend::apps_snapshot(
    ::logos::sdk::Invocation&, const ::app_ui::Apps_snapshot_request& req) {
    std::lock_guard lock(mu_);
    const auto snap = apps_.snapshot(req.offset.value_or(0), req.limit.value_or(0));
    ::app_ui::Apps_snapshot_response resp;
    resp.revision = snap.revision;
    resp.total = snap.total_count;
    resp.rows = snap.rows;
    return resp;
}

Result<::app_ui::Refresh_response> AppManagerUiBackend::refresh(
    ::logos::sdk::Invocation&, const ::app_ui::Refresh_request&) {
    std::lock_guard lock(mu_);
    if (!pm_) {
        load_error_ = "logos_package_manager route not connected";
        publishViewStateDelta();
        ::app_ui::Load_failed_event lfe{load_error_};
        (void)svc_.publish("app_ui.load_failed_event", lfe);
        return makeFailureResp<::app_ui::Refresh_response, ::app_ui::Refresh_response_AR_Map_failure>(
            ::app_ui::Error_code::Not_connected, load_error_);
    }
    startWatchLocked();
    if (auto res = refreshLocked(); !res) {
        return makeFailureResp<::app_ui::Refresh_response, ::app_ui::Refresh_response_AR_Map_failure>(
            errorCodeOf(res.error()), load_error_);
    }
    ::app_ui::Refresh_response_AR_Map_loaded_total_apps_visible_apps ok;
    ok.loaded = loaded_;
    ok.total_apps = total_apps_;
    ok.visible_apps = visible_apps_;
    ::app_ui::Refresh_response resp;
    resp.arm = std::move(ok);
    return resp;
}

Result<::app_ui::Request_install_response> AppManagerUiBackend::request_install(
    ::logos::sdk::Invocation&, const ::app_ui::Request_install_request& req) {
    using Resp = ::app_ui::Request_install_response;
    using Fail = ::app_ui::Request_install_response_AR_Map_failure;
    std::lock_guard lock(mu_);
    std::optional<PackageSourceSpec> source;
    if (req.storage || req.object) {
        PackageSourceSpec src;
        src.kind = "lgx";
        src.storage = req.storage.value_or("");
        src.object = req.object.value_or(std::vector<std::uint8_t>{});
        // An address only: a file on this machine is refused before anything is asked.
        if (auto refusal = addressRefusal(src); !refusal.empty()) {
            return makeFailureResp<Resp, Fail>(::app_ui::Error_code::Invalid_request, refusal);
        }
        source = std::move(src);
    }
    if (auto refusal = notConnected(pm_, intents_)) return makeFailureResp<Resp, Fail>(::app_ui::Error_code::Not_connected, *refusal);
    std::string version = req.version.value_or("");
    if (version.empty() && !source) {
        if (const auto* row = catalog_.findRow(req.name, req.repository_url.value_or(""))) version = row->version;
    }
    const auto waiting = source ? std::nullopt : waitingLocked(PendingRequest::Kind::Install, req.name, version);
    auto asked = waiting ? Result<PendingRequest>(*waiting) : requests_.requestInstall(req.name, version, source);
    if (!asked) return makeFailureResp<Resp, Fail>(errorCodeOf(asked.error()), messageOf(asked.error(), "install request failed"));
    noteRequestLocked(*asked);
    ::app_ui::Request_install_response_AR_Map_handle_name_version ok;
    ok.name = req.name;
    ok.version = truncate(asked->version, 128);
    ok.handle = truncate(asked->handle, 128);
    Resp resp;
    resp.arm = std::move(ok);
    return resp;
}

// [Owner 2026-12-10] The views offer no upgrade until core's (b) store step has one; this path is here
// and tested. It asks `confirm_upgrade`, never `update_package`.
Result<::app_ui::Request_upgrade_response> AppManagerUiBackend::request_upgrade(
    ::logos::sdk::Invocation&, const ::app_ui::Request_upgrade_request& req) {
    using Resp = ::app_ui::Request_upgrade_response;
    using Fail = ::app_ui::Request_upgrade_response_AR_Map_failure;
    std::lock_guard lock(mu_);
    if (auto refusal = notConnected(pm_, intents_)) return makeFailureResp<Resp, Fail>(::app_ui::Error_code::Not_connected, *refusal);
    std::string from_version;
    if (auto it = catalog_.installedByName().find(req.name); it != catalog_.installedByName().end()) {
        from_version = it->second.version;
    }
    if (from_version.empty()) return makeFailureResp<Resp, Fail>(::app_ui::Error_code::Not_found, "app is not installed");
    std::string to_version = req.target_version.value_or("");
    if (to_version.empty()) {
        if (const auto* row = catalog_.findRow(req.name, req.repository_url.value_or(""))) to_version = row->version;
    }
    if (to_version.empty() || to_version == from_version) {
        return makeFailureResp<Resp, Fail>(::app_ui::Error_code::Invalid_request, "no other version to upgrade to");
    }
    const auto waiting = waitingLocked(PendingRequest::Kind::Upgrade, req.name, to_version);
    auto asked = waiting ? Result<PendingRequest>(*waiting) : requests_.requestUpgrade(req.name, from_version, to_version);
    if (!asked) return makeFailureResp<Resp, Fail>(errorCodeOf(asked.error()), messageOf(asked.error(), "upgrade request failed"));
    noteRequestLocked(*asked);
    ::app_ui::Request_upgrade_response_AR_Map_from_version_handle_name_to_version ok;
    ok.name = req.name;
    ok.from_version = truncate(from_version, 128);
    ok.to_version = truncate(to_version, 128);
    ok.handle = truncate(asked->handle, 128);
    Resp resp;
    resp.arm = std::move(ok);
    return resp;
}

Result<::app_ui::Request_uninstall_response> AppManagerUiBackend::request_uninstall(
    ::logos::sdk::Invocation&, const ::app_ui::Request_uninstall_request& req) {
    using Resp = ::app_ui::Request_uninstall_response;
    using Fail = ::app_ui::Request_uninstall_response_AR_Map_failure;
    std::lock_guard lock(mu_);
    if (auto refusal = notConnected(pm_, intents_)) return makeFailureResp<Resp, Fail>(::app_ui::Error_code::Not_connected, *refusal);
    auto it = catalog_.installedByName().find(req.name);
    if (it == catalog_.installedByName().end()) {
        return makeFailureResp<Resp, Fail>(::app_ui::Error_code::Not_found, "app is not installed");
    }
    const auto waiting = waitingLocked(PendingRequest::Kind::Uninstall, req.name, it->second.version);
    auto asked = waiting ? Result<PendingRequest>(*waiting) : requests_.requestUninstall(req.name, it->second.version);
    if (!asked) return makeFailureResp<Resp, Fail>(errorCodeOf(asked.error()), messageOf(asked.error(), "uninstall request failed"));
    noteRequestLocked(*asked);
    ::app_ui::Request_uninstall_response_AR_Map_handle_name_version ok;
    ok.name = req.name;
    ok.version = truncate(asked->version, 128);
    ok.handle = truncate(asked->handle, 128);
    Resp resp;
    resp.arm = std::move(ok);
    return resp;
}

Result<::app_ui::Launch_app_response> AppManagerUiBackend::launch_app(
    ::logos::sdk::Invocation&, const ::app_ui::Launch_app_request& req) {
    using Resp = ::app_ui::Launch_app_response;
    using Fail = ::app_ui::Launch_app_response_AR_Map_failure;
    std::lock_guard lock(mu_);
    if (!intents_) return makeFailureResp<Resp, Fail>(::app_ui::Error_code::Not_connected, std::string(kNoConsent));
    const auto params = cbor::encode(cbor::Value::map({
        {cbor::Value::text("app"), cbor::Value::text(req.name)},
    }));
    auto asked = requests_.requestIntent(kLaunchIntent, params);
    if (!asked) return makeFailureResp<Resp, Fail>(errorCodeOf(asked.error()), messageOf(asked.error(), "launch failed"));
    intent_names_[asked->handle] = req.name;
    ::app_ui::Launch_app_response_AR_Map_handle ok;
    ok.handle = truncate(asked->handle, 128);
    Resp resp;
    resp.arm = std::move(ok);
    return resp;
}

Result<::app_ui::Manage_repositories_response> AppManagerUiBackend::manage_repositories(
    ::logos::sdk::Invocation&, const ::app_ui::Manage_repositories_request&) {
    using Resp = ::app_ui::Manage_repositories_response;
    using Fail = ::app_ui::Manage_repositories_response_AR_Map_failure;
    std::lock_guard lock(mu_);
    if (!intents_) return makeFailureResp<Resp, Fail>(::app_ui::Error_code::Not_connected, std::string(kNoConsent));
    const auto params = cbor::encode(cbor::Value::map({}));
    auto asked = requests_.requestIntent(kRepositoriesIntent, params);
    if (!asked) {
        return makeFailureResp<Resp, Fail>(errorCodeOf(asked.error()),
                                           messageOf(asked.error(), "open repositories failed"));
    }
    intent_names_[asked->handle] = std::string(kRepositoriesIntent);
    ::app_ui::Manage_repositories_response_AR_Map_handle ok;
    ok.handle = truncate(asked->handle, 128);
    Resp resp;
    resp.arm = std::move(ok);
    return resp;
}

Result<::app_ui::Cancel_request_response> AppManagerUiBackend::cancel_request(
    ::logos::sdk::Invocation&, const ::app_ui::Cancel_request_request& req) {
    using Resp = ::app_ui::Cancel_request_response;
    using Fail = ::app_ui::Cancel_request_response_AR_Map_failure;
    std::lock_guard lock(mu_);
    if (!intents_) return makeFailureResp<Resp, Fail>(::app_ui::Error_code::Not_connected, std::string(kNoConsent));
    auto done = requests_.cancel(req.handle);
    if (!done) return makeFailureResp<Resp, Fail>(errorCodeOf(done.error()), messageOf(done.error(), "cancel failed"));
    ::app_ui::Cancel_request_response_AR_Map_cancelled ok;
    ok.cancelled = *done;
    Resp resp;
    resp.arm = std::move(ok);
    return resp;
}

Result<::app_ui::Show_details_response> AppManagerUiBackend::show_details(
    ::logos::sdk::Invocation&, const ::app_ui::Show_details_request& req) {
    std::lock_guard lock(mu_);
    const auto* row = catalog_.findRow(req.name, req.repository_url.value_or(""));
    if (!row || row->package_type != "app") {
        return makeFailureResp<::app_ui::Show_details_response, ::app_ui::Show_details_response_AR_Map_failure>(
            ::app_ui::Error_code::Not_found, "app not found: " + req.name);
    }
    selected_app_name_ = row->name;
    optional_choices_.clear();

    ::app_ui::Show_details_response_AR_Map_available_versions_dependencies_row ok;
    ok.row = toWireRow(*row);
    ok.dependencies = renderDependencies(row->dependencies);
    for (const auto& v : row->available_versions) ok.available_versions.push_back(v.version);

    ::app_ui::Details_changed_event ev;
    ev.name = ok.row.name;
    ev.display_name = ok.row.display_name;
    ev.version = ok.row.version;
    ev.category = ok.row.category;
    ev.trust_status = ok.row.trust_status;
    ev.signer_fingerprint = ok.row.signer_fingerprint;
    (void)svc_.publish("app_ui.details_changed_event", ev);
    publishViewStateDelta();

    ::app_ui::Show_details_response resp;
    resp.arm = std::move(ok);
    return resp;
}

Result<::app_ui::Close_details_response> AppManagerUiBackend::close_details(
    ::logos::sdk::Invocation&, const ::app_ui::Close_details_request&) {
    std::lock_guard lock(mu_);
    selected_app_name_.clear();
    optional_choices_.clear();
    ::app_ui::Details_changed_event ev{};
    (void)svc_.publish("app_ui.details_changed_event", ev);
    publishViewStateDelta();
    ::app_ui::Close_details_response resp;
    resp.closed = true;
    return resp;
}

Result<::app_ui::Select_version_response> AppManagerUiBackend::select_version(
    ::logos::sdk::Invocation&, const ::app_ui::Select_version_request& req) {
    std::lock_guard lock(mu_);
    auto* row = catalog_.findMutableRow(req.name, req.repository_url.value_or(""));
    if (!row || row->package_type != "app") {
        return makeFailureResp<::app_ui::Select_version_response, ::app_ui::Select_version_response_AR_Map_failure>(
            ::app_ui::Error_code::Not_found, "app not found");
    }
    for (std::uint32_t i = 0; i < row->available_versions.size(); ++i) {
        if (row->available_versions[i].version == req.version) {
            selectVersion(*row, i);
            rebuildAndPublish();
            ::app_ui::Select_version_response_AR_Map_selected_version ok;
            ok.selected = true;
            ok.version = row->version;
            ::app_ui::Select_version_response resp;
            resp.arm = std::move(ok);
            return resp;
        }
    }
    return makeFailureResp<::app_ui::Select_version_response, ::app_ui::Select_version_response_AR_Map_failure>(
        ::app_ui::Error_code::Not_found, "version not found");
}

Result<::app_ui::Set_optional_response> AppManagerUiBackend::set_optional(
    ::logos::sdk::Invocation&, const ::app_ui::Set_optional_request& req) {
    std::lock_guard lock(mu_);
    optional_choices_[req.name] = req.selected;
    ::app_ui::Set_optional_response resp;
    resp.accepted = true;
    return resp;
}

Result<::app_ui::Set_filter_response> AppManagerUiBackend::set_filter(
    ::logos::sdk::Invocation&, const ::app_ui::Set_filter_request& req) {
    std::lock_guard lock(mu_);
    if (req.search_text) search_text_ = *req.search_text;
    if (req.category) category_ = req.category->empty() ? "All" : *req.category;
    if (req.install_state) install_state_ = *req.install_state;
    if (req.show_unavailable) show_unavailable_ = *req.show_unavailable;

    rebuildAndPublish();
    ::app_ui::Set_filter_response resp;
    resp.visible_apps = visible_apps_;
    resp.total_apps = total_apps_;
    return resp;
}

}  // namespace logos::app_ui_backend
