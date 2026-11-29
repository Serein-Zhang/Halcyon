#include "SMCTelemetry.h"

#include <cstring>
#include <limits>

namespace {

constexpr uint32_t fourCC(char a, char b, char c, char d) {
    return (static_cast<uint32_t>(a) << 24) | (static_cast<uint32_t>(b) << 16)
        | (static_cast<uint32_t>(c) << 8) | static_cast<uint32_t>(d);
}

constexpr uint32_t kFanCountKey = fourCC('F', 'N', 'u', 'm');
constexpr uint32_t kFloatType = fourCC('f', 'l', 't', ' ');
constexpr uint32_t kFPE2Type = fourCC('f', 'p', 'e', '2');
constexpr uint32_t kUInt8Type = fourCC('u', 'i', '8', ' ');

#define FAN_KEYS(index) \
    { fourCC('F', index, 'A', 'c'), fourCC('F', index, 'M', 'n'), \
      fourCC('F', index, 'M', 'x'), fourCC('F', index, 'T', 'g') }
constexpr uint32_t kFanKeys[CSMCTelemetryMaxFans][4] = {
    FAN_KEYS('0'), FAN_KEYS('1'), FAN_KEYS('2'), FAN_KEYS('3'), FAN_KEYS('4'),
    FAN_KEYS('5'), FAN_KEYS('6'), FAN_KEYS('7'), FAN_KEYS('8'), FAN_KEYS('9'),
};
#undef FAN_KEYS

constexpr uint32_t kPowerKeys[2] = {fourCC('P', 'S', 'T', 'R'), fourCC('P', 'D', 'T', 'R')};

enum class ReadingKind { FanCount, FanRPM, Power };

bool supported(const CSMCValue &value, ReadingKind kind) {
    if (kind == ReadingKind::FanCount) {
        return value.type == kUInt8Type && value.size == 1;
    }
    return (value.type == kFloatType && value.size == 4)
        || (kind == ReadingKind::FanRPM && value.type == kFPE2Type && value.size == 2);
}

CSMCStatus readValue(uint32_t connection, uint32_t key, CSMCTelemetryKeyMetadata &metadata,
                     ReadingKind kind, CSMCValue &value) {
    if (metadata.size != 0) {
        const CSMCStatus status = CSMCReadSized(connection, key, metadata.size, value.bytes);
        if (status.code == CSMCStatusOK) {
            value.type = metadata.type;
            value.size = metadata.size;
            return status;
        }
        metadata = {};
        // A mismatched response length can signal changed metadata. Other failures
        // are returned as-is and discovered again only on the next sample.
        if (status.code != CSMCStatusInvalidValue) {
            return status;
        }
    }

    const CSMCStatus status = CSMCRead(connection, key, &value);
    if (status.code == CSMCStatusOK && supported(value, kind)) {
        metadata.type = value.type;
        metadata.size = value.size;
    }
    return status;
}

double readNumber(uint32_t connection, uint32_t key, CSMCTelemetryKeyMetadata &metadata,
                  ReadingKind kind) {
    CSMCValue value;
    const CSMCStatus status = readValue(connection, key, metadata, kind, value);
    if (status.code != CSMCStatusOK || !supported(value, kind)) {
        return std::numeric_limits<double>::quiet_NaN();
    }

    double number;
    if (value.type == kFPE2Type) {
        number = static_cast<double>((static_cast<uint16_t>(value.bytes[0]) << 8)
                                     | value.bytes[1]) / 4.0;
    } else {
        static_assert(sizeof(float) == sizeof(uint32_t) && std::numeric_limits<float>::is_iec559,
                      "SMC flt requires an IEEE-754 binary32 float");
        const uint32_t bits = static_cast<uint32_t>(value.bytes[0])
            | (static_cast<uint32_t>(value.bytes[1]) << 8)
            | (static_cast<uint32_t>(value.bytes[2]) << 16)
            | (static_cast<uint32_t>(value.bytes[3]) << 24);
        float decoded;
        std::memcpy(&decoded, &bits, sizeof(decoded));
        number = decoded;
    }
    const double maximum = kind == ReadingKind::FanRPM ? 20000.0 : 1000.0;
    // Comparisons also reject NaN and infinity; zero remains a valid value.
    if (!(number >= 0.0 && number <= maximum)) {
        return std::numeric_limits<double>::quiet_NaN();
    }
    return number;
}

} // namespace

extern "C" CSMCStatus CSMCReadFanTelemetry(uint32_t connection, CSMCTelemetryCache *cache,
                                          CSMCFanTelemetry *fans, int32_t *count) {
    *count = -1;
    CSMCValue value;
    const CSMCStatus status = readValue(connection, kFanCountKey, cache->fanCount,
                                        ReadingKind::FanCount, value);
    if (status.code != CSMCStatusOK) {
        return status;
    }
    if (!supported(value, ReadingKind::FanCount)) {
        // Preserve the general Swift reader's transport-level rejection of malformed FourCC.
        return (value.type & 0x80808080U) != 0 ? CSMCStatus{CSMCStatusInvalidValue, 0} : status;
    }
    if (value.bytes[0] > CSMCTelemetryMaxFans) {
        return status;
    }

    *count = value.bytes[0];
    for (int32_t i = 0; i < *count; ++i) {
        fans[i] = {
            readNumber(connection, kFanKeys[i][0], cache->fans[i][0], ReadingKind::FanRPM),
            readNumber(connection, kFanKeys[i][1], cache->fans[i][1], ReadingKind::FanRPM),
            readNumber(connection, kFanKeys[i][2], cache->fans[i][2], ReadingKind::FanRPM),
            readNumber(connection, kFanKeys[i][3], cache->fans[i][3], ReadingKind::FanRPM),
        };
    }
    return status;
}

extern "C" CSMCPowerTelemetry CSMCReadPowerTelemetry(uint32_t connection, CSMCTelemetryCache *cache) {
    return {
        readNumber(connection, kPowerKeys[0], cache->power[0], ReadingKind::Power),
        readNumber(connection, kPowerKeys[1], cache->power[1], ReadingKind::Power),
    };
}
