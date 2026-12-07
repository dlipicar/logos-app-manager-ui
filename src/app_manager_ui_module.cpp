// src/app_manager_ui_module.cpp — Factory wiring `app_manager_ui_backend`
// into the Logos Core C ABI module entry points (`placement: "sandbox"`, `permissions: []`).
#include "AppManagerBackend.hpp"

#include <memory>

namespace logos {
namespace module LOGOS_SDK_HIDDEN {

::logos::sdk::Result<std::unique_ptr<AppManagerUiBackendBase>> create_app_manager_ui_backend(
    const ::logos::sdk::ModuleInit& init) {
    return std::unique_ptr<AppManagerUiBackendBase>(
        std::make_unique<::logos::app_ui_backend::AppManagerUiBackend>(init.services));
}

}  // namespace module
}  // namespace logos
