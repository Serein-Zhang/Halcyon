#include "CSMC.h"

#include <IOKit/IOKitLib.h>
#include <IOKit/IOReturn.h>
#include <mach/mach.h>
#include <string.h>

// ABI facts only (no imported code): fand protocol notes (MIT),
// https://github.com/yolo-labz/fand/blob/d4bbcc808103d6593740169de9c23e3041569a14/docs/SMC-PROTOCOL.md
// Firmware result codes: OpenCorePkg 1.0.7 (BSD-3-Clause),
// https://github.com/acidanthera/OpenCorePkg/blob/1.0.7/Include/Apple/IndustryStandard/AppleSmc.h
// All multi-byte fields are native-endian. FourCC values put their first
// character in the high byte of the integer; the payload is opaque here.
typedef struct {
    uint32_t key;
    uint8_t reserved0[24];
    uint32_t size;
    uint32_t type;
    uint8_t attributes;
    uint8_t reserved1[3];
    uint8_t result;
    uint8_t status;
    uint8_t command;
    uint8_t reserved2;
    uint32_t argument;
    uint8_t bytes[CSMCMaxValueSize];
} SMCMessage;

_Static_assert(sizeof(SMCMessage) == 80, "Apple SMC message size changed");
_Static_assert(offsetof(SMCMessage, key) == 0, "Apple SMC key offset changed");
_Static_assert(offsetof(SMCMessage, size) == 28, "Apple SMC payload-size offset changed");
_Static_assert(offsetof(SMCMessage, type) == 32, "Apple SMC type offset changed");
_Static_assert(offsetof(SMCMessage, attributes) == 36, "Apple SMC attributes offset changed");
_Static_assert(offsetof(SMCMessage, result) == 40, "Apple SMC result offset changed");
_Static_assert(offsetof(SMCMessage, status) == 41, "Apple SMC status offset changed");
_Static_assert(offsetof(SMCMessage, command) == 42, "Apple SMC command offset changed");
_Static_assert(offsetof(SMCMessage, argument) == 44, "Apple SMC argument offset changed");
_Static_assert(offsetof(SMCMessage, bytes) == 48, "Apple SMC payload offset changed");

static const CSMCStatus ok = {CSMCStatusOK, 0};
static const CSMCStatus invalid_value = {CSMCStatusInvalidValue, 0};

enum {
    user_client_type = 0,
    key_method = 2,
    read_key = 5,
    write_key = 6,
    get_key_by_index = 8,
    get_key_info = 9,
    key_not_found = 0x84,
    key_not_readable = 0x85,
    key_not_writable = 0x86,
};

static CSMCStatus iokit_failure(kern_return_t result) {
    switch (result) {
        case kIOReturnNotPrivileged:
        case kIOReturnNotPermitted:
        case kIOReturnNotReadable:
        case kIOReturnNotWritable:
            return (CSMCStatus){CSMCStatusPermissionDenied, (uint32_t)result};
        default:
            return (CSMCStatus){CSMCStatusIOKitFailure, (uint32_t)result};
    }
}

static CSMCStatus open_service(const char *class_name, uint32_t *connection) {
    // IOServiceGetMatchingServices consumes the matching dictionary.
    CFMutableDictionaryRef matching = IOServiceMatching(class_name);
    if (matching == NULL) {
        return iokit_failure(kIOReturnNoMemory);
    }

    io_iterator_t services = MACH_PORT_NULL;
    kern_return_t result = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &services);
    if (result != KERN_SUCCESS) {
        return iokit_failure(result);
    }

    io_service_t service = IOIteratorNext(services);
    IOObjectRelease(services);
    if (service == MACH_PORT_NULL) {
        return (CSMCStatus){CSMCStatusServiceUnavailable, 0};
    }

    io_connect_t client = MACH_PORT_NULL;
    result = IOServiceOpen(service, mach_task_self(), user_client_type, &client);
    IOObjectRelease(service);
    if (result == kIOReturnNoDevice || result == kIOReturnNotAttached) {
        return (CSMCStatus){CSMCStatusServiceUnavailable, (uint32_t)result};
    }
    if (result != KERN_SUCCESS) {
        return iokit_failure(result);
    }
    if (client == MACH_PORT_NULL) {
        return iokit_failure(kIOReturnNotOpen);
    }

    *connection = client;
    return ok;
}

CSMCStatus CSMCOpen(uint32_t *connection) {
    *connection = MACH_PORT_NULL;
    // Prefer the dedicated key service, falling back only if it is absent.
    CSMCStatus status = open_service("AppleSMCKeysEndpoint", connection);
    if (status.code == CSMCStatusServiceUnavailable) {
        return open_service("AppleSMC", connection);
    }
    return status;
}

void CSMCClose(uint32_t connection) {
    IOServiceClose(connection);
}

static CSMCStatus call_key_method(io_connect_t connection, const SMCMessage *request, SMCMessage *response) {
    size_t size = sizeof(*response);
    kern_return_t result = IOConnectCallStructMethod(connection, key_method, request, sizeof(*request), response, &size);
    if (result != KERN_SUCCESS) {
        return iokit_failure(result);
    }
    if (size != sizeof(*response)) {
        return (CSMCStatus){CSMCStatusBadResponseSize, (uint32_t)size};
    }

    switch (response->result) {
        case 0:
            return ok;
        case key_not_found:
            return (CSMCStatus){CSMCStatusMissingKey, response->result};
        case key_not_readable:
        case key_not_writable:
            return (CSMCStatus){CSMCStatusPermissionDenied, response->result};
        default:
            return (CSMCStatus){CSMCStatusFirmwareFailure, response->result};
    }
}

static CSMCStatus read_key_info(io_connect_t connection, uint32_t key, SMCMessage *info) {
    SMCMessage request = {.key = key, .command = get_key_info};
    CSMCStatus status = call_key_method(connection, &request, info);
    if (status.code == CSMCStatusOK && (info->size == 0 || info->size > CSMCMaxValueSize)) {
        return invalid_value;
    }
    return status;
}

CSMCStatus CSMCRead(uint32_t connection, uint32_t key, CSMCValue *value) {
    SMCMessage info;
    CSMCStatus status = read_key_info(connection, key, &info);
    if (status.code != CSMCStatusOK) {
        return status;
    }

    SMCMessage request = {.key = key, .size = info.size, .command = read_key};
    SMCMessage response;
    status = call_key_method(connection, &request, &response);
    if (status.code != CSMCStatusOK) {
        return status;
    }
    // The key-info reply declares the length; read replies need not echo it.
    if (response.size != 0 && response.size != info.size) {
        return invalid_value;
    }

    value->type = info.type;
    value->size = info.size;
    value->attributes = info.attributes;
    memcpy(value->bytes, response.bytes, info.size);
    return ok;
}

CSMCStatus CSMCKeyAtIndex(uint32_t connection, uint32_t index, uint32_t *key) {
    SMCMessage request = {.command = get_key_by_index, .argument = index};
    SMCMessage response;
    CSMCStatus status = call_key_method(connection, &request, &response);
    if (status.code == CSMCStatusOK) {
        *key = response.key;
    }
    return status;
}

CSMCStatus CSMCKeyInfo(uint32_t connection, uint32_t key, CSMCValue *info) {
    SMCMessage response;
    CSMCStatus status = read_key_info(connection, key, &response);
    if (status.code != CSMCStatusOK) {
        return status;
    }
    *info = (CSMCValue){.type = response.type, .size = response.size, .attributes = response.attributes};
    return ok;
}

CSMCStatus CSMCReadSized(uint32_t connection, uint32_t key, uint32_t size, uint8_t *bytes) {
    if (size == 0 || size > CSMCMaxValueSize) {
        return invalid_value;
    }
    SMCMessage request = {.key = key, .size = size, .command = read_key};
    SMCMessage response;
    CSMCStatus status = call_key_method(connection, &request, &response);
    if (status.code != CSMCStatusOK) {
        return status;
    }
    if (response.size != 0 && response.size != size) {
        return invalid_value;
    }
    memcpy(bytes, response.bytes, size);
    return ok;
}

// The App Store edition (-DAPP_STORE) never writes SMC keys.
#ifndef APP_STORE
CSMCStatus CSMCWrite(uint32_t connection, uint32_t key, const uint8_t *bytes, size_t size) {
    if (bytes == NULL || size == 0 || size > CSMCMaxValueSize) {
        return invalid_value;
    }

    SMCMessage info;
    CSMCStatus status = read_key_info(connection, key, &info);
    if (status.code != CSMCStatusOK) {
        return status;
    }
    if (size != info.size) {
        return invalid_value;
    }

    SMCMessage request = {.key = key, .size = info.size, .command = write_key};
    SMCMessage response;
    memcpy(request.bytes, bytes, size);
    return call_key_method(connection, &request, &response);
}
#endif
