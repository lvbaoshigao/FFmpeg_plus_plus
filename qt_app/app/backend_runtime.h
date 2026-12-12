#pragma once
#include "backend_client.h"
#include <memory>
#include <mutex>
namespace ffmpegpp::app {
// First-use jobs may overlap. Keep check/init atomic so a second job cannot
// rebuild the session while the first job is already submitting its request.
inline bool ensureBackend(const std::shared_ptr<backend::CAbiBackend>& backend) {
    static std::mutex initialization;
    const std::scoped_lock lock(initialization);
    return backend->isInitialized() || backend->init();
}
}
