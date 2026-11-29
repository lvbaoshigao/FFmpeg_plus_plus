#include "ffmpeg_features.h"
#include "installer.h"
#include "subprocess.h"
#include <iostream>
#include <stdexcept>

namespace {
int subprocessCalls = 0;
void require(bool ok, const char* message) {
    if (!ok) throw std::runtime_error(message);
}
}

// This regression exercises cache locking, not process management. A deterministic
// stub keeps it independent of the installed FFmpeg and avoids spawning tools.
namespace ffmpegpp {
ProcessResult Subprocess::run(const std::vector<std::string>& cmd, int,
                              const std::function<bool()>&) {
    ++subprocessCalls;
    ProcessResult result;
    result.exit_code = 0;
    const auto& option = cmd.at(1);
    if (option == "-encoders" || option == "-decoders")
        result.stdout_output = "Codecs:\n ------\n V..... fixture_video Description\n A..... fixture_audio Description\n";
    else if (option == "-formats") result.stdout_output = "Formats:\n ---\n DE mkv Matroska\n";
    else if (option == "-filters") result.stdout_output = "Filters:\n ... null V->V Null\n";
    else if (option == "-protocols") result.stdout_output = "Input:\n file\nOutput:\n file\n";
    else if (option == "-hwaccels") result.stdout_output = "Hardware acceleration methods:\n cuda\n";
    else throw std::runtime_error("unexpected feature query");
    return result;
}
}

int main() {
    try {
        using namespace ffmpegpp;
        setFFmpegPaths("/fixture/features-a", "/fixture/ffprobe");
        const auto seeded = queryFFmpegFeatures();
        require(subprocessCalls == 6, "initial feature query did not run six tools");
        int checks = 0;
        const auto cached = queryFFmpegFeatures([&] {
            // The first checkpoint precedes the cache lookup. Reenter from a
            // subsequent checkpoint to catch callbacks invoked under its lock.
            if (++checks >= 2) require(queryFFmpegFeatures() == seeded, "reentry changed cached features");
            return false;
        });
        require(cached == seeded && checks >= 2 && subprocessCalls == 6, "cache-hit reentry reran tools");

        setFFmpegPaths("/fixture/features-b", "");
        const int beforePublish = subprocessCalls;
        int publishReentries = 0;
        const auto published = queryFFmpegFeatures([&] {
            // Once all outer queries finish, every remaining callback may
            // reenter. This covers both pre-publication and publication checks.
            if (subprocessCalls >= beforePublish + 6) {
                ++publishReentries;
                require(queryFFmpegFeatures() == seeded, "publication reentry changed features");
            }
            return false;
        });
        require(publishReentries >= 2 && published == seeded, "publication reentry was not exercised");

        const auto requireCancelled = [](const std::function<bool()>& cancel) {
            bool cancelled = false;
            try { queryFFmpegFeatures(cancel); }
            catch (const std::runtime_error& e) { cancelled = std::string(e.what()) == "任务已取消"; }
            require(cancelled, "feature query ignored cancellation");
        };
        const int beforeCachedCancel = subprocessCalls;
        requireCancelled([] { return true; });
        requireCancelled([]() -> bool { throw 1; });
        int cachedChecks = 0;
        requireCancelled([&] { return ++cachedChecks == 3; }); // After the cache lock is released.
        require(subprocessCalls == beforeCachedCancel, "cancelled cache hit launched a tool");

        setFFmpegPaths("/fixture/features-c", "");
        const int beforeCancel = subprocessCalls;
        requireCancelled([&] { return subprocessCalls >= beforeCancel + 6; });
        require(subprocessCalls == beforeCancel + 6, "late cancellation lost a query");
        require(queryFFmpegFeatures() == seeded && subprocessCalls == beforeCancel + 12,
                "cancelled feature query was cached instead of retried");
        std::cout << "Feature cache hit/publication callback reentry, cancellation, and retry passed\n";
        return 0;
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
