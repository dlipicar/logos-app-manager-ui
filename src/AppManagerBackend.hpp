// src/AppManagerBackend.hpp — Qt-free C++20 App Manager UI backend module
// (`app_manager_ui_backend`, placement: "sandbox", permissions: []).
// Filters strictly to UI app packages carrying `id == "basecamp-app-meta"`.
#pragma once

#include "app_manager_ui_backend.hpp"

#include <logos/installer/core/Installer.hpp>
#include <logos/installer/core/PackageFilter.hpp>
#include <logos/installer/core/RepositoryLabels.hpp>
#include <logos/view/cbor_list_source.hpp>

#include <cstdint>
#include <map>
#include <memory>
#include <string>
#include <vector>

namespace logos::app_ui_backend {

class AppManagerUiBackend final : public ::logos::module::AppManagerUiBackendBase {
public:
    explicit AppManagerUiBackend(const ::logos::sdk::Services& svc,
                                 ::logos::installer::IPackageManagerClient* pm = nullptr,
                                 ::logos::installer::IStorageFetchClient* storage_fetch = nullptr,
                                 ::logos::installer::IIntentsClient* intents = nullptr);

    void setClients(::logos::installer::IPackageManagerClient* pm,
                    ::logos::installer::IStorageFetchClient* storage_fetch = nullptr,
                    ::logos::installer::IIntentsClient* intents = nullptr);
    void setHostVariant(std::string variant);
    void setTrustDocument(::logos::trust::TrustDocument doc, bool loaded = true);
    void setOnline(bool online);
    void setDownloadStatus(std::string download_source, std::string storage_state);

    void onPackageManagerProgress(std::string_view progress_key,
                                  std::string_view phase,
                                  std::uint64_t bytes_completed,
                                  std::uint64_t bytes_total);
    void onInstalledPackagesChanged();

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

    ::logos::sdk::Result<::app_ui::Install_app_response> install_app(
        ::logos::sdk::Invocation&, const ::app_ui::Install_app_request&) override;

    ::logos::sdk::Result<::app_ui::Upgrade_app_response> upgrade_app(
        ::logos::sdk::Invocation&, const ::app_ui::Upgrade_app_request&) override;

    ::logos::sdk::Result<::app_ui::Uninstall_app_response> uninstall_app(
        ::logos::sdk::Invocation&, const ::app_ui::Uninstall_app_request&) override;

    ::logos::sdk::Result<::app_ui::Launch_app_response> launch_app(
        ::logos::sdk::Invocation&, const ::app_ui::Launch_app_request&) override;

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
    void enrichAppMetadataFromPm();
    void rebuildAndPublish();
    void publishViewStateDelta();
    ::app_ui::App_row toWireRow(const ::logos::installer::PackageRowData& row) const;
    ::app_ui::App_row makeSectionHeaderRow(const std::string& source_key,
                                           const std::string& label) const;

    ::logos::sdk::Services svc_;
    ::logos::installer::IPackageManagerClient* pm_ = nullptr;
    ::logos::installer::IStorageFetchClient* storage_fetch_ = nullptr;
    ::logos::installer::IIntentsClient* intents_ = nullptr;

    ::logos::installer::CatalogClient catalog_;
    ::logos::installer::InstallProgress progress_;
    std::unique_ptr<::logos::installer::Installer> installer_;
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
