// Platform capability checks shared by notification settings and their tests.

/// Keep provider/configuration failures visible on ColorOS for diagnosis.
bool shouldShowFluidCloudProgressSetting(Map<String, Object?>? status) =>
    status?['colorOs'] == true;

/// Release builds need the identifiers approved for this integration.
bool isFluidCloudIntegrationConfigured(Map<String, Object?>? status) =>
    status?['integrationConfigured'] == true;

/// Current-build configuration includes the official debug sample when present.
/// Keep [isFluidCloudIntegrationConfigured] specific to production authorization.
bool isFluidCloudIntegrationAvailable(Map<String, Object?>? status) =>
    status?['integrationAvailable'] == true;

/// Standard Android Live Update does not require OPPO integration identifiers.
/// Notification permission is diagnosed separately; Android owns delivery checks.
bool canEnableFluidCloudProgress(Map<String, Object?>? status) =>
    shouldShowFluidCloudProgressSetting(status) &&
    ((isFluidCloudIntegrationAvailable(status) &&
            status?['intentShareAvailable'] == true) ||
        status?['liveUpdatesSupported'] == true);

/// Super Island controls are relevant only on a ROM that advertises the island.
/// Protocol/permission problems remain visible on supported devices so the
/// settings page can explain how to enable the feature.
bool shouldShowSuperIslandProgressSetting(Map<String, Object?>? status) =>
    status?['islandSupported'] == true;
