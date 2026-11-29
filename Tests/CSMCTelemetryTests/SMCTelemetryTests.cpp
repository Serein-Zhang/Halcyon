#include "SMCTelemetry.h"

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <type_traits>

#define CHECK(condition) do { \
    if (!(condition)) { \
        std::fprintf(stderr, "%s:%d: check failed: %s\n", __FILE__, __LINE__, #condition); \
        std::abort(); \
    } \
} while (false)

static_assert(std::is_trivial<CSMCTelemetryCache>::value
              && std::is_standard_layout<CSMCTelemetryCache>::value,
              "the connection cache must be a zero-initializable POD");

namespace {

constexpr uint32_t fourCC(char a, char b, char c, char d) {
    return (static_cast<uint32_t>(a) << 24) | (static_cast<uint32_t>(b) << 16)
        | (static_cast<uint32_t>(c) << 8) | static_cast<uint32_t>(d);
}

constexpr uint32_t kFanCount = fourCC('F', 'N', 'u', 'm');
constexpr uint32_t kSystemPower = fourCC('P', 'S', 'T', 'R');
constexpr uint32_t kAdapterPower = fourCC('P', 'D', 'T', 'R');
constexpr uint32_t kFloat = fourCC('f', 'l', 't', ' ');
constexpr uint32_t kFPE2 = fourCC('f', 'p', 'e', '2');
constexpr uint32_t kUInt8 = fourCC('u', 'i', '8', ' ');
constexpr uint32_t kUInt16 = fourCC('u', 'i', '1', '6');
constexpr char kFanSuffix[4][2] = {{'A', 'c'}, {'M', 'n'}, {'M', 'x'}, {'T', 'g'}};

struct FakeKey {
    uint32_t key;
    uint32_t type;
    uint32_t size;
    uint8_t bytes[CSMCMaxValueSize];
    CSMCStatus fullStatus;
    CSMCStatus sizedStatus;
    int fullCalls;
    int sizedCalls;
};

struct FakeDevice {
    FakeKey keys[1 + CSMCTelemetryMaxFans * 4 + 2];
    int keyCount;
};

FakeDevice devices[2];

FakeDevice &device(uint32_t connection) {
    CHECK(connection == 1 || connection == 2);
    return devices[connection - 1];
}

FakeKey &addKey(uint32_t connection, uint32_t key) {
    FakeDevice &fake = device(connection);
    CHECK(fake.keyCount < static_cast<int>(sizeof(fake.keys) / sizeof(fake.keys[0])));
    FakeKey &entry = fake.keys[fake.keyCount++];
    entry.key = key;
    return entry;
}

FakeKey &key(uint32_t connection, uint32_t code) {
    FakeDevice &fake = device(connection);
    for (int i = 0; i < fake.keyCount; ++i) {
        if (fake.keys[i].key == code) return fake.keys[i];
    }
    CHECK(false);
    std::abort();
}

FakeKey &fan(uint32_t connection, int index, int field) {
    CHECK(index >= 0 && index < CSMCTelemetryMaxFans && field >= 0 && field < 4);
    return key(connection, fourCC('F', static_cast<char>('0' + index),
                                  kFanSuffix[field][0], kFanSuffix[field][1]));
}

void setFloat(FakeKey &entry, float number) {
    uint32_t bits;
    static_assert(sizeof(bits) == sizeof(number), "test float must be binary32-sized");
    std::memcpy(&bits, &number, sizeof(bits));
    entry.type = kFloat;
    entry.size = 4;
    for (int i = 0; i < 4; ++i) entry.bytes[i] = static_cast<uint8_t>(bits >> (i * 8));
}

void setFPE2(FakeKey &entry, uint16_t quarterRPM) {
    entry.type = kFPE2;
    entry.size = 2;
    entry.bytes[0] = static_cast<uint8_t>(quarterRPM >> 8);
    entry.bytes[1] = static_cast<uint8_t>(quarterRPM);
}

void initialize(uint32_t connection, uint8_t fanCount) {
    device(connection) = {};
    FakeKey &count = addKey(connection, kFanCount);
    count.type = kUInt8;
    count.size = 1;
    count.bytes[0] = fanCount;
    for (int i = 0; i < CSMCTelemetryMaxFans; ++i) {
        for (int field = 0; field < 4; ++field) {
            FakeKey &entry = addKey(connection, fourCC('F', static_cast<char>('0' + i),
                                                       kFanSuffix[field][0], kFanSuffix[field][1]));
            setFloat(entry, static_cast<float>(100 + i * 100 + field * 10));
        }
    }
    setFloat(addKey(connection, kSystemPower), 20.0f);
    setFloat(addKey(connection, kAdapterPower), 30.0f);
}

int fullCalls(uint32_t connection) {
    const FakeDevice &fake = device(connection);
    int total = 0;
    for (int i = 0; i < fake.keyCount; ++i) total += fake.keys[i].fullCalls;
    return total;
}

int sizedCalls(uint32_t connection) {
    const FakeDevice &fake = device(connection);
    int total = 0;
    for (int i = 0; i < fake.keyCount; ++i) total += fake.keys[i].sizedCalls;
    return total;
}

void checkOK(CSMCStatus status) {
    CHECK(status.code == CSMCStatusOK);
}

void testColdAndWarmReads() {
    initialize(1, 2);
    setFloat(fan(1, 0, 0), 0.0f);
    setFloat(fan(1, 0, 1), 900.25f);
    setFloat(fan(1, 0, 2), 20000.0f);
    setFPE2(fan(1, 0, 3), 401);
    setFloat(fan(1, 1, 0), 1500.0f);
    setFPE2(fan(1, 1, 1), 5000);
    setFloat(fan(1, 1, 2), 4500.0f);
    setFloat(fan(1, 1, 3), 1400.0f);
    setFloat(key(1, kSystemPower), 0.0f);
    setFloat(key(1, kAdapterPower), 1000.0f);

    CSMCTelemetryCache cache{};
    CSMCFanTelemetry fans[CSMCTelemetryMaxFans]{};
    int32_t count = -99;
    checkOK(CSMCReadFanTelemetry(1, &cache, fans, &count));
    CSMCPowerTelemetry power = CSMCReadPowerTelemetry(1, &cache);
    CHECK(count == 2);
    CHECK(fans[0].rpm == 0.0 && fans[0].minimumRPM == 900.25);
    CHECK(fans[0].maximumRPM == 20000.0 && fans[0].targetRPM == 100.25);
    CHECK(fans[1].rpm == 1500.0 && fans[1].minimumRPM == 1250.0);
    CHECK(fans[1].maximumRPM == 4500.0 && fans[1].targetRPM == 1400.0);
    CHECK(power.systemWatts == 0.0 && power.adapterInputWatts == 1000.0);
    CHECK(fullCalls(1) == 11 && sizedCalls(1) == 0);

    setFloat(fan(1, 0, 0), 125.0f);
    setFloat(fan(1, 0, 1), 0.0f);
    setFloat(fan(1, 0, 2), 18000.0f);
    setFPE2(fan(1, 0, 3), 4000);
    setFloat(fan(1, 1, 0), 1510.0f);
    setFPE2(fan(1, 1, 1), 0x1122);
    setFloat(fan(1, 1, 2), 4510.0f);
    setFloat(fan(1, 1, 3), 1410.0f);
    setFloat(key(1, kSystemPower), 5.5f);
    setFloat(key(1, kAdapterPower), 6.25f);
    checkOK(CSMCReadFanTelemetry(1, &cache, fans, &count));
    power = CSMCReadPowerTelemetry(1, &cache);
    CHECK(count == 2);
    CHECK(fans[0].rpm == 125.0 && fans[0].minimumRPM == 0.0);
    CHECK(fans[0].maximumRPM == 18000.0 && fans[0].targetRPM == 1000.0);
    CHECK(fans[1].rpm == 1510.0 && fans[1].minimumRPM == 1096.5);
    CHECK(fans[1].maximumRPM == 4510.0 && fans[1].targetRPM == 1410.0);
    CHECK(power.systemWatts == 5.5 && power.adapterInputWatts == 6.25);
    CHECK(fullCalls(1) == 11 && sizedCalls(1) == 11);
}

void testFanCountsAndInvalidEncoding() {
    initialize(1, 0);
    CSMCTelemetryCache cache{};
    CSMCFanTelemetry fans[CSMCTelemetryMaxFans]{};
    int32_t count = -99;
    checkOK(CSMCReadFanTelemetry(1, &cache, fans, &count));
    CHECK(count == 0 && fullCalls(1) == 1 && sizedCalls(1) == 0);

    key(1, kFanCount).bytes[0] = 10;
    checkOK(CSMCReadFanTelemetry(1, &cache, fans, &count));
    CHECK(count == 10 && fans[9].rpm == 1000.0 && fans[9].targetRPM == 1030.0);
    CHECK(fullCalls(1) == 41 && sizedCalls(1) == 1);
    key(1, kFanCount).bytes[0] = 11;
    checkOK(CSMCReadFanTelemetry(1, &cache, fans, &count));
    CHECK(count == -1 && fullCalls(1) == 41 && sizedCalls(1) == 2);
    key(1, kFanCount).bytes[0] = 1;
    checkOK(CSMCReadFanTelemetry(1, &cache, fans, &count));
    CHECK(count == 1 && fullCalls(1) == 41 && sizedCalls(1) == 7);

    // An invalid FNum type or size is not cached, even if the read succeeded.
    initialize(1, 1);
    CSMCTelemetryCache invalidCache{};
    FakeKey &fnum = key(1, kFanCount);
    fnum.size = 2;
    checkOK(CSMCReadFanTelemetry(1, &invalidCache, fans, &count));
    CHECK(count == -1);
    fnum.type = kUInt16;
    fnum.size = 1;
    checkOK(CSMCReadFanTelemetry(1, &invalidCache, fans, &count));
    CHECK(count == -1 && fnum.fullCalls == 2 && fnum.sizedCalls == 0);
    fnum.type = kUInt8;
    checkOK(CSMCReadFanTelemetry(1, &invalidCache, fans, &count));
    CHECK(count == 1 && fnum.fullCalls == 3 && fnum.sizedCalls == 0);

    // A size change while cached is rediscovered in this same sample.
    fnum.size = 2;
    const int oldTotal = fullCalls(1);
    checkOK(CSMCReadFanTelemetry(1, &invalidCache, fans, &count));
    CHECK(count == -1 && fullCalls(1) == oldTotal + 1 && fnum.sizedCalls == 1);
    fnum.size = 1;
    checkOK(CSMCReadFanTelemetry(1, &invalidCache, fans, &count));
    CHECK(count == 1 && fnum.fullCalls == 5);

    // The monitor reconnects for a malformed FourCC, not for a valid but unsupported one.
    CSMCTelemetryCache freshCache{};
    fnum.type = 0xFF000000U;
    const int before = fullCalls(1);
    CHECK(CSMCReadFanTelemetry(1, &freshCache, fans, &count).code == CSMCStatusInvalidValue);
    CHECK(count == -1 && fullCalls(1) == before + 1);
}

void testFanCountTransportFailures() {
    initialize(1, 2);
    FakeKey &fnum = key(1, kFanCount);
    fnum.fullStatus = {CSMCStatusPermissionDenied, 0x1234};
    CSMCTelemetryCache cache{};
    CSMCFanTelemetry fans[CSMCTelemetryMaxFans]{};
    int32_t count = -99;
    CSMCStatus status = CSMCReadFanTelemetry(1, &cache, fans, &count);
    CHECK(status.code == CSMCStatusPermissionDenied && status.detail == 0x1234);
    CHECK(count == -1 && fullCalls(1) == 1 && sizedCalls(1) == 0);

    fnum.fullStatus = {CSMCStatusOK, 0};
    checkOK(CSMCReadFanTelemetry(1, &cache, fans, &count));
    CHECK(count == 2 && fullCalls(1) == 10 && sizedCalls(1) == 0);
    fnum.sizedStatus = {CSMCStatusIOKitFailure, 0x5678};
    status = CSMCReadFanTelemetry(1, &cache, fans, &count);
    CHECK(status.code == CSMCStatusIOKitFailure && status.detail == 0x5678);
    CHECK(count == -1 && fullCalls(1) == 10 && sizedCalls(1) == 1);
    fnum.sizedStatus = {CSMCStatusOK, 0};
    checkOK(CSMCReadFanTelemetry(1, &cache, fans, &count));
    CHECK(count == 2 && fnum.fullCalls == 3 && fnum.sizedCalls == 1);
    CHECK(fullCalls(1) == 11 && sizedCalls(1) == 9);
}

void testUnavailableFieldsAndRecovery() {
    initialize(1, 1);
    FakeKey &maximum = fan(1, 0, 2);
    FakeKey &target = fan(1, 0, 3);
    FakeKey &adapter = key(1, kAdapterPower);
    maximum.fullStatus = {CSMCStatusMissingKey, 0x84};
    target.fullStatus = {CSMCStatusFirmwareFailure, 0x55};
    adapter.fullStatus = {CSMCStatusMissingKey, 0x84};
    CSMCTelemetryCache cache{};
    CSMCFanTelemetry fans[CSMCTelemetryMaxFans]{};
    int32_t count = -99;
    checkOK(CSMCReadFanTelemetry(1, &cache, fans, &count));
    CSMCPowerTelemetry power = CSMCReadPowerTelemetry(1, &cache);
    CHECK(count == 1 && fans[0].rpm == 100.0 && fans[0].minimumRPM == 110.0);
    CHECK(std::isnan(fans[0].maximumRPM) && std::isnan(fans[0].targetRPM));
    CHECK(power.systemWatts == 20.0 && std::isnan(power.adapterInputWatts));
    CHECK(fullCalls(1) == 7 && sizedCalls(1) == 0);

    maximum.fullStatus = {CSMCStatusOK, 0};
    target.fullStatus = {CSMCStatusOK, 0};
    adapter.fullStatus = {CSMCStatusOK, 0};
    checkOK(CSMCReadFanTelemetry(1, &cache, fans, &count));
    power = CSMCReadPowerTelemetry(1, &cache);
    CHECK(fans[0].maximumRPM == 120.0 && fans[0].targetRPM == 130.0);
    CHECK(power.adapterInputWatts == 30.0);
    CHECK(fullCalls(1) == 10 && sizedCalls(1) == 4);

    FakeKey &actual = fan(1, 0, 0);
    actual.sizedStatus = {CSMCStatusIOKitFailure, 0x9876};
    checkOK(CSMCReadFanTelemetry(1, &cache, fans, &count));
    CHECK(std::isnan(fans[0].rpm) && fans[0].minimumRPM == 110.0);
    CHECK(fullCalls(1) == 10 && sizedCalls(1) == 9);
    actual.sizedStatus = {CSMCStatusOK, 0};
    checkOK(CSMCReadFanTelemetry(1, &cache, fans, &count));
    CHECK(fans[0].rpm == 100.0 && actual.fullCalls == 2 && actual.sizedCalls == 2);
    CHECK(fullCalls(1) == 11 && sizedCalls(1) == 13);
}

void testNumericRangesAndUnsupportedMetadata() {
    initialize(1, 1);
    CSMCTelemetryCache cache{};
    CSMCFanTelemetry fans[CSMCTelemetryMaxFans]{};
    int32_t count = -99;
    struct NumberCase { float value; bool valid; };
    const NumberCase rpmCases[] = {
        {0.0f, true}, {-0.0f, true}, {20000.0f, true}, {-1.0f, false},
        {20000.25f, false}, {std::numeric_limits<float>::infinity(), false},
        {-std::numeric_limits<float>::infinity(), false},
        {std::numeric_limits<float>::quiet_NaN(), false},
    };
    const NumberCase powerCases[] = {
        {0.0f, true}, {-0.0f, true}, {1000.0f, true}, {-1.0f, false},
        {1000.25f, false}, {std::numeric_limits<float>::infinity(), false},
        {-std::numeric_limits<float>::infinity(), false},
        {std::numeric_limits<float>::quiet_NaN(), false},
    };
    static_assert(sizeof(rpmCases) / sizeof(rpmCases[0]) == sizeof(powerCases) / sizeof(powerCases[0]),
                  "case arrays must stay aligned");
    for (unsigned i = 0; i < sizeof(rpmCases) / sizeof(rpmCases[0]); ++i) {
        setFloat(fan(1, 0, 0), rpmCases[i].value);
        setFloat(key(1, kSystemPower), powerCases[i].value);
        checkOK(CSMCReadFanTelemetry(1, &cache, fans, &count));
        const CSMCPowerTelemetry power = CSMCReadPowerTelemetry(1, &cache);
        CHECK(count == 1);
        if (rpmCases[i].valid) CHECK(fans[0].rpm == rpmCases[i].value);
        else CHECK(std::isnan(fans[0].rpm));
        if (powerCases[i].valid) CHECK(power.systemWatts == powerCases[i].value);
        else CHECK(std::isnan(power.systemWatts));
    }
    CHECK(fan(1, 0, 0).fullCalls == 1 && fan(1, 0, 0).sizedCalls == 7);
    CHECK(key(1, kSystemPower).fullCalls == 1 && key(1, kSystemPower).sizedCalls == 7);

    // Wrong-sized fan encodings and a power fpe2 remain uncached, then recover.
    initialize(1, 1);
    CSMCTelemetryCache unsupported{};
    FakeKey &minimum = fan(1, 0, 1);
    FakeKey &maximum = fan(1, 0, 2);
    FakeKey &adapter = key(1, kAdapterPower);
    minimum.size = 2; // flt requires four bytes
    maximum.type = kFPE2; // fpe2 requires two bytes
    setFPE2(adapter, 400); // power accepts flt only
    for (int i = 0; i < 2; ++i) {
        checkOK(CSMCReadFanTelemetry(1, &unsupported, fans, &count));
        const CSMCPowerTelemetry power = CSMCReadPowerTelemetry(1, &unsupported);
        CHECK(std::isnan(fans[0].minimumRPM) && std::isnan(fans[0].maximumRPM));
        CHECK(std::isnan(power.adapterInputWatts));
    }
    CHECK(minimum.fullCalls == 2 && minimum.sizedCalls == 0);
    CHECK(maximum.fullCalls == 2 && maximum.sizedCalls == 0);
    CHECK(adapter.fullCalls == 2 && adapter.sizedCalls == 0);
    setFloat(minimum, 1.0f);
    setFPE2(maximum, 0xffff);
    setFloat(adapter, 0.0f);
    for (int i = 0; i < 2; ++i) {
        checkOK(CSMCReadFanTelemetry(1, &unsupported, fans, &count));
        const CSMCPowerTelemetry power = CSMCReadPowerTelemetry(1, &unsupported);
        CHECK(fans[0].minimumRPM == 1.0 && fans[0].maximumRPM == 16383.75);
        CHECK(power.adapterInputWatts == 0.0);
    }
    CHECK(minimum.fullCalls == 3 && minimum.sizedCalls == 1);
    CHECK(maximum.fullCalls == 3 && maximum.sizedCalls == 1);
    CHECK(adapter.fullCalls == 3 && adapter.sizedCalls == 1);
}

void testSizeChangesAndRediscoveryFailure() {
    initialize(1, 1);
    CSMCTelemetryCache cache{};
    CSMCFanTelemetry fans[CSMCTelemetryMaxFans]{};
    int32_t count = -99;
    FakeKey &actual = fan(1, 0, 0);
    checkOK(CSMCReadFanTelemetry(1, &cache, fans, &count));
    CHECK(fans[0].rpm == 100.0 && actual.fullCalls == 1 && actual.sizedCalls == 0);
    setFPE2(actual, 0x1122);
    checkOK(CSMCReadFanTelemetry(1, &cache, fans, &count));
    CHECK(fans[0].rpm == 1096.5 && actual.fullCalls == 2 && actual.sizedCalls == 1);
    checkOK(CSMCReadFanTelemetry(1, &cache, fans, &count));
    CHECK(fans[0].rpm == 1096.5 && actual.fullCalls == 2 && actual.sizedCalls == 2);

    setFloat(actual, 320.0f);
    actual.fullStatus = {CSMCStatusMissingKey, 0x84};
    checkOK(CSMCReadFanTelemetry(1, &cache, fans, &count));
    CHECK(std::isnan(fans[0].rpm) && actual.fullCalls == 3 && actual.sizedCalls == 3);
    actual.fullStatus = {CSMCStatusOK, 0};
    checkOK(CSMCReadFanTelemetry(1, &cache, fans, &count));
    CHECK(fans[0].rpm == 320.0 && actual.fullCalls == 4 && actual.sizedCalls == 3);
    checkOK(CSMCReadFanTelemetry(1, &cache, fans, &count));
    CHECK(fans[0].rpm == 320.0 && actual.fullCalls == 4 && actual.sizedCalls == 4);
}

void testNewConnectionCache() {
    initialize(1, 2);
    initialize(2, 2);
    setFloat(fan(1, 0, 0), 1234.0f);
    setFPE2(fan(2, 0, 0), 1001);
    setFloat(key(2, kSystemPower), 55.0f);
    CSMCTelemetryCache first{};
    CSMCTelemetryCache reconnected{};
    CSMCFanTelemetry fans[CSMCTelemetryMaxFans]{};
    int32_t count = -99;
    checkOK(CSMCReadFanTelemetry(1, &first, fans, &count));
    CHECK(count == 2 && fans[0].rpm == 1234.0);
    CHECK(CSMCReadPowerTelemetry(1, &first).systemWatts == 20.0);
    CHECK(fullCalls(1) == 11 && sizedCalls(1) == 0);
    checkOK(CSMCReadFanTelemetry(2, &reconnected, fans, &count));
    CHECK(count == 2 && fans[0].rpm == 250.25);
    CHECK(CSMCReadPowerTelemetry(2, &reconnected).systemWatts == 55.0);
    CHECK(fullCalls(2) == 11 && sizedCalls(2) == 0);
    checkOK(CSMCReadFanTelemetry(2, &reconnected, fans, &count));
    CSMCReadPowerTelemetry(2, &reconnected);
    CHECK(fullCalls(2) == 11 && sizedCalls(2) == 11);
}

} // namespace

// Fake transport: independent of CSMC.c, IOKit, and actual SMC connections.
extern "C" CSMCStatus CSMCRead(uint32_t connection, uint32_t code, CSMCValue *value) {
    FakeKey &entry = key(connection, code);
    ++entry.fullCalls;
    if (entry.fullStatus.code != CSMCStatusOK) return entry.fullStatus;
    CHECK(entry.size > 0 && entry.size <= CSMCMaxValueSize);
    value->type = entry.type;
    value->size = entry.size;
    value->attributes = 0;
    std::memcpy(value->bytes, entry.bytes, entry.size);
    return {CSMCStatusOK, 0};
}

extern "C" CSMCStatus CSMCReadSized(uint32_t connection, uint32_t code, uint32_t size, uint8_t *bytes) {
    FakeKey &entry = key(connection, code);
    ++entry.sizedCalls;
    if (entry.sizedStatus.code != CSMCStatusOK) return entry.sizedStatus;
    if (size != entry.size) return {CSMCStatusInvalidValue, 0};
    CHECK(size > 0 && size <= CSMCMaxValueSize);
    std::memcpy(bytes, entry.bytes, size);
    return {CSMCStatusOK, 0};
}

int main() {
    testColdAndWarmReads();
    testFanCountsAndInvalidEncoding();
    testFanCountTransportFailures();
    testUnavailableFieldsAndRecovery();
    testNumericRangesAndUnsupportedMetadata();
    testSizeChangesAndRediscoveryFailure();
    testNewConnectionCache();
    std::puts("SMCTelemetry tests passed");
}
