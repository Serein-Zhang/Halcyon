#ifndef MISTWHISPER_SMC_TELEMETRY_H
#define MISTWHISPER_SMC_TELEMETRY_H

#include "CSMC.h"

#ifdef __cplusplus
extern "C" {
#endif

enum { CSMCTelemetryMaxFans = 10 };

/* A zero size denotes an uncached key; only supported key metadata is kept. */
typedef struct {
    uint32_t type;
    uint32_t size;
} CSMCTelemetryKeyMetadata;

/* Zero-initialize for each connection and use serially. No readings are cached. */
typedef struct {
    CSMCTelemetryKeyMetadata fanCount;
    CSMCTelemetryKeyMetadata fans[CSMCTelemetryMaxFans][4];
    CSMCTelemetryKeyMetadata power[2];
} CSMCTelemetryCache;

typedef struct {
    double rpm;
    double minimumRPM;
    double maximumRPM;
    double targetRPM;
} CSMCFanTelemetry;

typedef struct {
    double systemWatts;
    double adapterInputWatts;
} CSMCPowerTelemetry;

/* fans must hold at least CSMCTelemetryMaxFans entries. On success, count is
 * -1 for an invalid FNum encoding/value, or the number of fans (0 through 10).
 * Each unavailable or invalid field is NaN. FNum read failures and malformed
 * non-ASCII type codes are returned as errors. */
CSMCStatus CSMCReadFanTelemetry(uint32_t connection, CSMCTelemetryCache * _Nonnull cache,
                                CSMCFanTelemetry * _Nonnull fans, int32_t * _Nonnull count);

/* Each unavailable or invalid field is NaN. */
CSMCPowerTelemetry CSMCReadPowerTelemetry(uint32_t connection, CSMCTelemetryCache * _Nonnull cache);

#ifdef __cplusplus
}
#endif

#endif
