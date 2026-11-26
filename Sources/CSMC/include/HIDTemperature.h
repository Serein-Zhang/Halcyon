#ifndef MISTWHISPER_HID_TEMPERATURE_H
#define MISTWHISPER_HID_TEMPERATURE_H

#include <stdbool.h>
#include <stddef.h>

typedef struct HIDTemperatureReader HIDTemperatureReader;

/* Open every named IOHID temperature service if the interface is available.
 * Calls on a reader must be serialized, including closing it. */
HIDTemperatureReader * _Nullable HIDTemperatureOpen(void);

/* Return the hottest valid PMU die reading, leaving celsius untouched on failure. */
bool HIDTemperatureRead(HIDTemperatureReader * _Nonnull reader, double * _Nonnull celsius);

/* Services in a fixed order; product names repeat across services. */
size_t HIDTemperatureSensorCount(const HIDTemperatureReader * _Nonnull reader);
/* NUL-terminated UTF-8 `Product`, owned by the reader and valid until close; "" when out of range. */
const char * _Nonnull HIDTemperatureSensorProduct(const HIDTemperatureReader * _Nonnull reader, size_t index);
/* Whether the service is one of the PMU die sensors used by HIDTemperatureRead. */
bool HIDTemperatureSensorIsPMUDie(const HIDTemperatureReader * _Nonnull reader, size_t index);
/* One service's raw, unvalidated level; NAN when no event was read or the index is out of range.
 * Each read is a separate IOHID round trip (about 0.7 ms on Mac17,9). */
double HIDTemperatureReadService(HIDTemperatureReader * _Nonnull reader, size_t index);

void HIDTemperatureClose(HIDTemperatureReader * _Nonnull reader);

#endif
