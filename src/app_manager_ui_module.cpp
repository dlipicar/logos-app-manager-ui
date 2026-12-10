// src/app_manager_ui_module.cpp — Factory wiring `app_manager_ui_backend`
// into the Logos Core C ABI module entry points (`placement: "sandbox"`, `permissions: []`).
#include "AppManagerBackend.hpp"

#include <memory>

namespace logos {
namespace module LOGOS_SDK_HIDDEN {

// [G1048] Where the routes go comes from this backend's protected configuration only
// (`contracts/app_ui_config.cddl`): the intents_module instance, the catalog binding's provider and locator,
// and the Package Manager instance when one is named. No name is typed here.
::logos::sdk::Result<std::unique_ptr<AppManagerUiBackendBase>> create_app_manager_ui_backend(
    const ::logos::sdk::ModuleInit& init, const ::app_ui_config::Config& config) {
    return std::unique_ptr<AppManagerUiBackendBase>(::logos::app_ui_backend::AppManagerUiBackend::create(
        init.services, ::logos::app_ui_backend::settingsOf(config)));
}

}  // namespace module
}  // namespace logos
