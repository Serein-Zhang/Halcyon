#ifndef MISTWHISPER_HID_TEMPERATURE_H
#define MISTWHISPER_HID_TEMPERATURE_H

#include <stdbool.h>

typedef struct HIDTemperatureReader HIDTemperatureReader;

/* Open the PMU die sensors if the IOHID temperature interface is available. */
HIDTemperatureReader * _Nullable HIDTemperatureOpen(void);

/* Return the hottest valid PMU die reading, leaving celsius untouched on failure.
 * Calls on a reader must be serialized, including closing it. */
bool HIDTemperatureRead(HIDTemperatureReader * _Nonnull reader, double * _Nonnull celsius);
void HIDTemperatureClose(HIDTemperatureReader * _Nonnull reader);

#endif
