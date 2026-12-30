// src/AppManagerBackend.hpp — Qt-free C++20 App Manager UI backend module
// (`app_manager_ui_backend`, placement: "sandbox", permissions: []).
// Filters strictly to UI app packages carrying `id == "basecamp-app-meta"`.
#pragma once

#include "app_manager_ui_backend.hpp"

#include <logos/installer/core/Installer.hpp>
#include <logos/installer/core/RouteClients.hpp>
#include <logos/installer/core/PackageFilter.hpp>
#include <logos/installer/core/RepositoryLabels.hpp>
#include <logos/view/cbor_list_source.hpp>

#include <cstdint>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <vector>

namespace logos::app_ui_backend {

// What a deployment gives this backend, from its protected configuration (G1048, `settingsOf`): the
// intents_module instance for its requests and the launch intent, with none raised when there is none; and
// the catalog's provider and locator, where the UI catalog metadata is read with `stat_object` /
// `read_object`, and only there.
struct BackendSettings {
    std::optional<std::string> intents;
    std::optional<std::string> catalog_provider;
    std::vector<std::uint8_t> catalog_locator;
};

// The settings a configuration gives, and nothing else.
BackendSettings settingsOf(const ::app_ui_config::Config& config);

// Where the routes go: the Package Manager's route always, the catalog's only with a provider and a
// locator, the intents route (with `invoke_intent`, for the launch) only with an instance. The Package
// Manager's and the intents route name no provider: the Runtime takes the one that the deployment's rules
// let this backend use, so those rules name the instance.
struct RouteOptions {
    ::logos::installer::RouteClientOptions package_manager;
    std::optional<::logos::installer::RouteClientOptions> storage_fetch;
    std::optional<::logos::installer::RouteClientOptions> intents;
};
RouteOptions routeOptionsOf(const BackendSettings& settings);

class AppManagerUiBackend final : public ::logos::module::AppManagerUiBackendBase {
public:
    // With the route clients behind `services`, as the module factory makes it.
    static std::unique_ptr<AppManagerUiBackend> create(const ::logos::sdk::Services& svc,
                                                       const BackendSettings& settings);

    // With the clients given (tests). A null `pm` answers `not-connected`; a null `intents` refuses every
    // request and launch; a null `storage_fetch` or an empty locator reads no UI catalog metadata.
    AppManagerUiBackend(const ::logos::sdk::Services& svc,
                        ::logos::installer::IPackageManagerClient* pm,
                        ::logos::installer::IStorageFetchClient* storage_fetch,
                        ::logos::installer::IIntentsClient* intents,
                        std::vector<std::uint8_t> catalog_locator = {});
    ~AppManagerUiBackend() override;
    AppManagerUiBackend(const AppManagerUiBackend&) = delete;
    AppManagerUiBackend& operator=(const AppManagerUiBackend&) = delete;

    void setHostVariant(std::string variant);
    void setTrustDocument(::logos::trust::TrustDocument doc, bool loaded = true);
    void setOnline(bool online);
    void setDownloadStatus(std::string download_source, std::string storage_state);

    // The Package Manager's `installed_packages_changed_event` (through the watch): read again.
    void onInstalledPackagesChanged();
    // intents_module's `intent_resolved_event` for one of this backend's handles, and the re-arm after
    // its route came back (when an event may have been missed).
    void onRequestDue(const std::string& handle);

    void loadSnapshot(const std::vector<::logos::installer::CatalogEntryRecord>& catalog,
                      const std::vector<::logos::installer::InstalledPackageInput>& installed,
                      const std::optional<::logos::installer::UiCatalogMetadata>& ui_meta = std::nullopt);

    // ── AppManagerUiBackendBase RPC handlers ────────────────────────────────
    ::logos::sdk::Result<::app_ui::Get_view_state_response> get_view_state(
        ::logos::sdk::Invocation&, const ::app_ui::Get_view_state_request&) override;

    ::logos::sdk::Result<::app_ui::Apps_snapshot_response> apps_snapshot(
        ::logos::sdk::Invocation&, const ::app_ui::Apps_snapshot_request&) override;

    ::logos::sdk::Result<::app_ui::Refresh_response> refresh(
        ::logos::sdk::Invocation&, const ::app_ui::Refresh_request&) override;

    ::logos::sdk::Result<::app_ui::Request_install_response> request_install(
        ::logos::sdk::Invocation&, const ::app_ui::Request_install_request&) override;

    ::logos::sdk::Result<::app_ui::Request_upgrade_response> request_upgrade(
        ::logos::sdk::Invocation&, const ::app_ui::Request_upgrade_request&) override;

    ::logos::sdk::Result<::app_ui::Request_uninstall_response> request_uninstall(
        ::logos::sdk::Invocation&, const ::app_ui::Request_uninstall_request&) override;

    ::logos::sdk::Result<::app_ui::Launch_app_response> launch_app(
        ::logos::sdk::Invocation&, const ::app_ui::Launch_app_request&) override;

    ::logos::sdk::Result<::app_ui::Manage_repositories_response> manage_repositories(
        ::logos::sdk::Invocation&, const ::app_ui::Manage_repositories_request&) override;

    ::logos::sdk::Result<::app_ui::Cancel_request_response> cancel_request(
        ::logos::sdk::Invocation&, const ::app_ui::Cancel_request_request&) override;

    ::logos::sdk::Result<::app_ui::Show_details_response> show_details(
        ::logos::sdk::Invocation&, const ::app_ui::Show_details_request&) override;

    ::logos::sdk::Result<::app_ui::Close_details_response> close_details(
        ::logos::sdk::Invocation&, const ::app_ui::Close_details_request&) override;

    ::logos::sdk::Result<::app_ui::Select_version_response> select_version(
        ::logos::sdk::Invocation&, const ::app_ui::Select_version_request&) override;

    ::logos::sdk::Result<::app_ui::Set_optional_response> set_optional(
        ::logos::sdk::Invocation&, const ::app_ui::Set_optional_request&) override;

    ::logos::sdk::Result<::app_ui::Set_filter_response> set_filter(
        ::logos::sdk::Invocation&, const ::app_ui::Set_filter_request&) override;

    const ::logos::view::CborListSource<::app_ui::App_row>& appsSource() const noexcept {
        return apps_;
    }

private:
    struct OwnedClients;
    AppManagerUiBackend(const ::logos::sdk::Services& svc, std::unique_ptr<OwnedClients> owned,
                        std::vector<std::uint8_t> catalog_locator);

    // Request states on a row (`app_ui.app_row.request_state`).
    enum class RequestState : std::uint32_t {
        None = 0, Waiting = 1, Approved = 2, Denied = 3, Cancelled = 4, Failed = 5, Expired = 6,
        // [Fable F2] intents_module no longer knows the request: what was done is not known.
        Unknown = 7
    };
    struct RowRequest {
        RequestState state = RequestState::None;
        std::string handle;
        std::string message;
        ::logos::installer::PendingRequest::Kind kind = ::logos::installer::PendingRequest::Kind::Install;
        std::string version;

        // What was asked for is there already: Basecamp has done it, and only its answer is still to be read.
        bool doneWith(bool installed, const std::string& installed_version) const {
            if (state != RequestState::Waiting) return false;
            if (kind == ::logos::installer::PendingRequest::Kind::Uninstall) return !installed;
            return installed && installed_version == version;
        }
    };

    ::logos::sdk::Result<void> refreshLocked();
    void startWatchLocked();
    std::optional<::logos::installer::PendingRequest> waitingLocked(::logos::installer::PendingRequest::Kind kind, const std::string& name,
                                                                    const std::string& version) const;
    void noteRequestLocked(const ::logos::installer::PendingRequest& req);
    void noteSettledLocked(const ::logos::installer::SettledRequest& settled);
    void enrichAppMetadataFromPm();
    void rebuildAndPublish();
    void publishViewStateDelta();
    ::app_ui::App_row toWireRow(const ::logos::installer::PackageRowData& row) const;
    ::app_ui::App_row makeSectionHeaderRow(const ::app_ui::App_row& first) const;

    // Handlers, the watch thread and the intents events all come here.
    mutable std::recursive_mutex mu_;
    ::logos::sdk::Services svc_;
    std::unique_ptr<OwnedClients> owned_;
    ::logos::installer::IPackageManagerClient* pm_ = nullptr;
    ::logos::installer::IStorageFetchClient* storage_fetch_ = nullptr;
    ::logos::installer::IIntentsClient* intents_ = nullptr;
    std::vector<std::uint8_t> catalog_locator_;
    bool watching_ = false;

    ::logos::installer::CatalogClient catalog_;
    ::logos::installer::PackageRequester requests_;
    std::map<std::string, RowRequest> row_requests_;  // by app (package) name
    std::map<std::string, std::string> intent_names_;  // an invoke_intent handle -> app name or intent id
    ::logos::view::CborListSource<::app_ui::App_row> apps_;

    bool loading_ = false;
    bool loaded_ = false;
    std::string load_error_;
    bool online_ = true;
    std::string download_source_ = "https";
    std::string storage_state_ = "ready";
    std::string host_variant_;
    std::uint32_t repositories_total_ = 0;
    std::uint32_t enabled_repositories_ = 0;
    std::vector<std::string> unreachable_repositories_;
    std::vector<std::string> categories_ = {"All"};
    std::uint32_t visible_apps_ = 0;
    std::uint32_t total_apps_ = 0;
    std::uint32_t available_apps_ = 0;

    std::string search_text_;
    std::string category_ = "All";
    std::uint32_t install_state_ = 0;
    bool show_unavailable_ = false;
    std::string selected_app_name_;
    std::map<std::string, bool> optional_choices_;
    std::map<std::string, std::string> repo_labels_;
};

}  // namespace logos::app_ui_backend
