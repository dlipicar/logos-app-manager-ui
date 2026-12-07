#include "AppManagerBackend.hpp"

#include <logos/installer/core/PackageTrust.hpp>
#include <logos/sdk/cbor.hpp>

#include <algorithm>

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

}  // namespace

AppManagerUiBackend::AppManagerUiBackend(const ::logos::sdk::Services& svc,
                                         IPackageManagerClient* pm,
                                         IStorageFetchClient* storage_fetch,
                                         IIntentsClient* intents)
    : svc_(svc), pm_(pm), storage_fetch_(storage_fetch), intents_(intents) {
    apps_.bind_services_publisher(svc_, "app_ui.apps_delta_event");
    if (pm_) {
        installer_ = std::make_unique<Installer>(*pm_, intents_, progress_, &catalog_.trustDocument());
    }
    progress_.setCallbacks({
        .on_active_names_changed = nullptr,
        .on_stage_changed = [this](const std::string&) {
            catalog_.applyProgress(progress_);
            rebuildAndPublish();
        },
        .on_error_changed = [this](const std::string&) {
            catalog_.applyProgress(progress_);
            rebuildAndPublish();
        },
        .on_download_progress_changed = [this](const std::string&) {
            catalog_.applyProgress(progress_);
            rebuildAndPublish();
        },
        .on_plan_stage_changed = nullptr,
    });
}

void AppManagerUiBackend::setClients(IPackageManagerClient* pm,
                                     IStorageFetchClient* storage_fetch,
                                     IIntentsClient* intents) {
    pm_ = pm;
    storage_fetch_ = storage_fetch;
    intents_ = intents;
    if (pm_) {
        installer_ = std::make_unique<Installer>(*pm_, intents_, progress_, &catalog_.trustDocument());
    } else {
        installer_.reset();
    }
}

void AppManagerUiBackend::setHostVariant(std::string variant) {
    host_variant_ = std::move(variant);
    if (!host_variant_.empty()) {
        catalog_.setValidVariants({host_variant_});
    } else {
        catalog_.setValidVariants({});
    }
    publishViewStateDelta();
}

void AppManagerUiBackend::setTrustDocument(::logos::trust::TrustDocument doc, bool loaded) {
    catalog_.setTrustDocument(std::move(doc), loaded);
    if (installer_) installer_->setTrustDocument(&catalog_.trustDocument());
}

void AppManagerUiBackend::setOnline(bool online) {
    online_ = online;
    publishViewStateDelta();
}

void AppManagerUiBackend::setDownloadStatus(std::string download_source, std::string storage_state) {
    download_source_ = std::move(download_source);
    storage_state_ = std::move(storage_state);
    publishViewStateDelta();
}

void AppManagerUiBackend::onPackageManagerProgress(std::string_view progress_key,
                                                   std::string_view phase,
                                                   std::uint64_t bytes_completed,
                                                   std::uint64_t bytes_total) {
    if (installer_) {
        installer_->handleOperationProgress(progress_key, phase, bytes_completed, bytes_total);
    }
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
        if (!insp) continue;
        if (isUiAppPackage(insp->artifacts)) {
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
    if (!pm_) return;
    if (auto res = catalog_.refresh(*pm_, storage_fetch_); res) {
        loaded_ = true;
        load_error_.clear();
        enrichAppMetadataFromPm();
        catalog_.applyProgress(progress_);
        rebuildAndPublish();
    }
}

void AppManagerUiBackend::loadSnapshot(const std::vector<CatalogEntryRecord>& catalog,
                                       const std::vector<InstalledPackageInput>& installed,
                                       const std::optional<UiCatalogMetadata>& ui_meta) {
    catalog_.rebuildRows(catalog, installed, ui_meta);
    loaded_ = true;
    load_error_.clear();
    enrichAppMetadataFromPm();
    catalog_.applyProgress(progress_);
    rebuildAndPublish();
}

::app_ui::App_row AppManagerUiBackend::makeSectionHeaderRow(const std::string& source_key,
                                                            const std::string& label) const {
    ::app_ui::App_row row{};
    row.section_header = true;
    row.section_key = truncate(source_key, 512);
    row.section_label = truncate(label, 128);
    row.source_key = row.section_key;
    row.repository_label = row.section_label;
    return row;
}

::app_ui::App_row AppManagerUiBackend::toWireRow(const PackageRowData& row) const {
    ::app_ui::App_row out{};
    out.section_header = false;
    out.section_key = truncate(row.source_key, 512);
    if (auto it = repo_labels_.find(row.repository_url); it != repo_labels_.end()) {
        out.repository_label = truncate(it->second, 128);
    } else if (!row.repository_name.empty()) {
        out.repository_label = truncate(row.repository_name, 128);
    } else {
        out.repository_label = localRepositoryLabel();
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

    const FilterResult res = filterAndSortPackages(catalog_.rows(), fc);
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
        if (wire.source_key != current_section) {
            current_section = wire.source_key;
            sectioned.push_back(makeSectionHeaderRow(wire.source_key, wire.repository_label));
        }
        sectioned.push_back(wire);
    }

    apps_.reset(std::move(sectioned));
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
    (void)svc_.publish("app_ui.view_state_changed_event", ev);
}

Result<::app_ui::Get_view_state_response> AppManagerUiBackend::get_view_state(
    ::logos::sdk::Invocation&, const ::app_ui::Get_view_state_request&) {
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
    return resp;
}

Result<::app_ui::Apps_snapshot_response> AppManagerUiBackend::apps_snapshot(
    ::logos::sdk::Invocation&, const ::app_ui::Apps_snapshot_request& req) {
    const auto snap = apps_.snapshot(req.offset.value_or(0), req.limit.value_or(0));
    ::app_ui::Apps_snapshot_response resp;
    resp.revision = snap.revision;
    resp.total = snap.total_count;
    resp.rows = snap.rows;
    return resp;
}

Result<::app_ui::Refresh_response> AppManagerUiBackend::refresh(
    ::logos::sdk::Invocation&, const ::app_ui::Refresh_request&) {
    if (!pm_) {
        load_error_ = "logos_package_manager route not connected";
        publishViewStateDelta();
        ::app_ui::Load_failed_event lfe{load_error_};
        (void)svc_.publish("app_ui.load_failed_event", lfe);
        return makeFailureResp<::app_ui::Refresh_response, ::app_ui::Refresh_response_AR_Map_failure>(
            ::app_ui::Error_code::Not_connected, load_error_);
    }
    loading_ = true;
    publishViewStateDelta();
    auto res = catalog_.refresh(*pm_, storage_fetch_);
    loading_ = false;
    if (!res) {
        load_error_ = res.error().message.value_or("catalog refresh failed");
        publishViewStateDelta();
        ::app_ui::Load_failed_event lfe{truncate(load_error_, 512)};
        (void)svc_.publish("app_ui.load_failed_event", lfe);
        return makeFailureResp<::app_ui::Refresh_response, ::app_ui::Refresh_response_AR_Map_failure>(
            ::app_ui::Error_code::Operation_failed, load_error_);
    }
    loaded_ = true;
    load_error_.clear();
    enrichAppMetadataFromPm();
    catalog_.applyProgress(progress_);
    rebuildAndPublish();

    ::app_ui::Refresh_response_AR_Map_loaded_total_apps_visible_apps ok;
    ok.loaded = loaded_;
    ok.total_apps = total_apps_;
    ok.visible_apps = visible_apps_;
    ::app_ui::Refresh_response resp;
    resp.arm = std::move(ok);
    return resp;
}

Result<::app_ui::Install_app_response> AppManagerUiBackend::install_app(
    ::logos::sdk::Invocation&, const ::app_ui::Install_app_request& req) {
    if (!installer_) {
        return makeFailureResp<::app_ui::Install_app_response, ::app_ui::Install_app_response_AR_Map_failure>(
            ::app_ui::Error_code::Not_connected, "logos_package_manager route not connected");
    }
    std::optional<PackageSourceSpec> explicit_src;
    if (req.source_kind && req.storage && req.object) {
        explicit_src = PackageSourceSpec{
            (*req.source_kind == ::app_ui::Source_kind::Nix) ? "nix" : "lgx",
            *req.storage, *req.object, {}, {},
        };
    } else if (const auto* row = catalog_.findRow(req.name, req.repository_url.value_or(""))) {
        if (!row->available_versions.empty()) {
            const auto& v = row->available_versions[row->selected_version_index];
            if (!v.source_storage.empty() && !v.source_object.empty()) {
                explicit_src = PackageSourceSpec{v.source_kind, v.source_storage, v.source_object, {}, {}};
            }
        }
    }

    const auto outcome = installer_->installPackage(
        req.name, req.version.value_or(""), req.repository_url.value_or(""), explicit_src);
    ::app_ui::Finished_event fev{truncate(outcome.error, 512), req.name, static_cast<std::uint32_t>(outcome.outcome)};
    (void)svc_.publish("app_ui.finished_event", fev);

    if (outcome.outcome == InstallOutcome::Done) {
        onInstalledPackagesChanged();
        ::app_ui::Install_app_response_AR_Map_name_outcome_version ok;
        ok.name = req.name;
        ok.version = outcome.installed ? outcome.installed->version : req.version.value_or("");
        ok.outcome = static_cast<std::uint32_t>(outcome.outcome);
        ::app_ui::Install_app_response resp;
        resp.arm = std::move(ok);
        return resp;
    }
    const auto code = (outcome.outcome == InstallOutcome::Cancelled)
        ? ::app_ui::Error_code::Cancelled
        : ::app_ui::Error_code::Operation_failed;
    return makeFailureResp<::app_ui::Install_app_response, ::app_ui::Install_app_response_AR_Map_failure>(
        code, outcome.error.empty() ? "install_app failed" : outcome.error);
}

Result<::app_ui::Upgrade_app_response> AppManagerUiBackend::upgrade_app(
    ::logos::sdk::Invocation&, const ::app_ui::Upgrade_app_request& req) {
    if (!installer_) {
        return makeFailureResp<::app_ui::Upgrade_app_response, ::app_ui::Upgrade_app_response_AR_Map_failure>(
            ::app_ui::Error_code::Not_connected, "logos_package_manager route not connected");
    }
    auto it = catalog_.installedByName().find(req.name);
    if (it == catalog_.installedByName().end()) {
        return makeFailureResp<::app_ui::Upgrade_app_response, ::app_ui::Upgrade_app_response_AR_Map_failure>(
            ::app_ui::Error_code::Not_found, "app is not installed");
    }
    const auto outcome = installer_->updatePackage(
        req.name, it->second.version, req.target_version.value_or(""), req.repository_url.value_or(""));
    ::app_ui::Finished_event fev{truncate(outcome.error, 512), req.name, static_cast<std::uint32_t>(outcome.outcome)};
    (void)svc_.publish("app_ui.finished_event", fev);

    if (outcome.outcome == InstallOutcome::Done) {
        onInstalledPackagesChanged();
        ::app_ui::Upgrade_app_response_AR_Map_name_outcome_version ok;
        ok.name = req.name;
        ok.version = outcome.installed ? outcome.installed->version : req.target_version.value_or("");
        ok.outcome = static_cast<std::uint32_t>(outcome.outcome);
        ::app_ui::Upgrade_app_response resp;
        resp.arm = std::move(ok);
        return resp;
    }
    const auto code = (outcome.outcome == InstallOutcome::Cancelled)
        ? ::app_ui::Error_code::Cancelled
        : ::app_ui::Error_code::Operation_failed;
    return makeFailureResp<::app_ui::Upgrade_app_response, ::app_ui::Upgrade_app_response_AR_Map_failure>(
        code, outcome.error.empty() ? "upgrade_app failed" : outcome.error);
}

Result<::app_ui::Uninstall_app_response> AppManagerUiBackend::uninstall_app(
    ::logos::sdk::Invocation&, const ::app_ui::Uninstall_app_request& req) {
    if (!installer_) {
        return makeFailureResp<::app_ui::Uninstall_app_response, ::app_ui::Uninstall_app_response_AR_Map_failure>(
            ::app_ui::Error_code::Not_connected, "logos_package_manager route not connected");
    }
    auto it = catalog_.installedByName().find(req.name);
    if (it == catalog_.installedByName().end()) {
        return makeFailureResp<::app_ui::Uninstall_app_response, ::app_ui::Uninstall_app_response_AR_Map_failure>(
            ::app_ui::Error_code::Not_found, "app is not installed");
    }
    const auto outcome = installer_->uninstallPackage(req.name, it->second.version);
    ::app_ui::Finished_event fev{truncate(outcome.error, 512), req.name, static_cast<std::uint32_t>(outcome.outcome)};
    (void)svc_.publish("app_ui.finished_event", fev);

    if (outcome.outcome == InstallOutcome::Done) {
        onInstalledPackagesChanged();
        ::app_ui::Uninstall_app_response_AR_Map_name_outcome ok;
        ok.name = req.name;
        ok.outcome = static_cast<std::uint32_t>(outcome.outcome);
        ::app_ui::Uninstall_app_response resp;
        resp.arm = std::move(ok);
        return resp;
    }
    const auto code = (outcome.outcome == InstallOutcome::Cancelled)
        ? ::app_ui::Error_code::Cancelled
        : ::app_ui::Error_code::Operation_failed;
    return makeFailureResp<::app_ui::Uninstall_app_response, ::app_ui::Uninstall_app_response_AR_Map_failure>(
        code, outcome.error.empty() ? "uninstall_app failed" : outcome.error);
}

Result<::app_ui::Launch_app_response> AppManagerUiBackend::launch_app(
    ::logos::sdk::Invocation&, const ::app_ui::Launch_app_request& req) {
    if (!intents_) {
        return makeFailureResp<::app_ui::Launch_app_response, ::app_ui::Launch_app_response_AR_Map_failure>(
            ::app_ui::Error_code::Not_connected, "intents_module route not connected");
    }
    const auto params = cbor::encode(cbor::Value::map({
        {cbor::Value::text("app"), cbor::Value::text(req.name)},
    }));
    auto res = intents_->invokeIntent("basecamp.apps.launch", params);
    if (!res) {
        return makeFailureResp<::app_ui::Launch_app_response, ::app_ui::Launch_app_response_AR_Map_failure>(
            ::app_ui::Error_code::Operation_failed, res.error().message.value_or("launch failed"));
    }
    ::app_ui::Launch_app_response_AR_Map_handle_launched ok;
    ok.launched = true;
    ok.handle = truncate(res->handle, 64);
    ::app_ui::Launch_app_response resp;
    resp.arm = std::move(ok);
    return resp;
}

Result<::app_ui::Show_details_response> AppManagerUiBackend::show_details(
    ::logos::sdk::Invocation&, const ::app_ui::Show_details_request& req) {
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
    optional_choices_[req.name] = req.selected;
    ::app_ui::Set_optional_response resp;
    resp.accepted = true;
    return resp;
}

Result<::app_ui::Set_filter_response> AppManagerUiBackend::set_filter(
    ::logos::sdk::Invocation&, const ::app_ui::Set_filter_request& req) {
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
