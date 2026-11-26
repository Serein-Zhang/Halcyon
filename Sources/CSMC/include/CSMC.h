#ifndef MISTWHISPER_CSMC_H
#define MISTWHISPER_CSMC_H

#include <stddef.h>
#include <stdint.h>

enum { CSMCMaxValueSize = 32 };

typedef enum {
    CSMCStatusOK,
    CSMCStatusServiceUnavailable,
    CSMCStatusPermissionDenied,
    CSMCStatusMissingKey,
    CSMCStatusInvalidValue,
    CSMCStatusBadResponseSize,
    CSMCStatusIOKitFailure,
    CSMCStatusFirmwareFailure,
} CSMCStatusCode;

typedef struct {
    CSMCStatusCode code;
    uint32_t detail;
} CSMCStatus;

typedef struct {
    uint32_t type;
    uint32_t size;
    uint8_t attributes;
    uint8_t bytes[CSMCMaxValueSize];
} CSMCValue;

CSMCStatus CSMCOpen(uint32_t * _Nonnull connection);
void CSMCClose(uint32_t connection);
CSMCStatus CSMCRead(uint32_t connection, uint32_t key, CSMCValue * _Nonnull value);
/* Read-only key inventory: the FourCC at a zero-based index below `#KEY`. */
CSMCStatus CSMCKeyAtIndex(uint32_t connection, uint32_t index, uint32_t * _Nonnull key);
/* Fill type, size and attributes only; bytes are zeroed. */
CSMCStatus CSMCKeyInfo(uint32_t connection, uint32_t key, CSMCValue * _Nonnull info);
/* Read `size` payload bytes of a key whose info is already known, skipping the info call.
 * `bytes` must hold at least `size` bytes. */
CSMCStatus CSMCReadSized(uint32_t connection, uint32_t key, uint32_t size, uint8_t * _Nonnull bytes);
/* Direct (website) edition only; App Store builds (-DAPP_STORE) never write SMC keys. */
#ifndef APP_STORE
CSMCStatus CSMCWrite(uint32_t connection, uint32_t key, const uint8_t * _Nullable bytes, size_t size);
#endif

#endif
