#include "HIDTemperature.h"

#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>

/* SPI references for ABI facts only; implementation is original.
 * WebKit 2f7f2a11688698603f8ef12421efd6e3ace72685 (BSD-2-Clause):
 * https://github.com/WebKit/WebKit/blob/2f7f2a11688698603f8ef12421efd6e3ace72685/Source/WebCore/PAL/pal/spi/mac/IOKitSPIMac.h
 * Chromium 468b344c2ad69f895134a3a97eddc40055812ca0 (BSD-3-Clause), CopyEvent call shape:
 * https://github.com/chromium/chromium/blob/468b344c2ad69f895134a3a97eddc40055812ca0/components/power_metrics/m1_sensors_mac.mm
 * Apple IOHIDFamily-421.6 (APSL-2.0), AppleHIDUsageTables.h and IOHIDEventTypes.h:
 * https://github.com/apple-oss-distributions/IOHIDFamily/tree/ddfabab9d5907baaa51b66007a18853a08f66f62/IOHIDFamily
 */
typedef struct __IOHIDEventSystemClient *HIDClientRef;
typedef struct __IOHIDServiceClient *HIDServiceRef;
typedef struct __IOHIDEvent *HIDEventRef;

typedef HIDClientRef (*ClientCreateFn)(CFAllocatorRef);
typedef void (*ClientSetMatchingFn)(HIDClientRef, CFDictionaryRef);
typedef CFArrayRef (*ClientCopyServicesFn)(HIDClientRef);
typedef CFTypeRef (*ServiceCopyPropertyFn)(HIDServiceRef, CFStringRef);
typedef HIDEventRef (*ServiceCopyEventFn)(HIDServiceRef, int64_t, int32_t, int64_t);
typedef uint32_t (*EventGetTypeFn)(HIDEventRef);
typedef double (*EventGetFloatValueFn)(HIDEventRef, uint32_t);

enum {
    AppleVendorUsagePage = 0xff00,
    TemperatureSensorUsage = 0x0005,
    TemperatureEventType = 15,
    TemperatureLevelField = TemperatureEventType << 16,
};

enum { ProductCapacity = 128 };

typedef struct {
    HIDServiceRef service;
    bool isPMUDie;
    /* NUL-terminated UTF-8 `Product`; services without a representable name are not kept. */
    char product[ProductCapacity];
} HIDTemperatureSensor;

struct HIDTemperatureReader {
    void *library;
    HIDClientRef client;
    ServiceCopyEventFn copyEvent;
    EventGetTypeFn eventType;
    EventGetFloatValueFn floatValue;
    size_t count;
    HIDTemperatureSensor sensors[];
};

static CFDictionaryRef createTemperatureMatch(void) {
    const int page = AppleVendorUsagePage;
    const int usage = TemperatureSensorUsage;
    CFNumberRef pageNumber = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &page);
    CFNumberRef usageNumber = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &usage);
    CFDictionaryRef match = NULL;
    if (pageNumber && usageNumber) {
        const void *keys[] = {CFSTR("PrimaryUsagePage"), CFSTR("PrimaryUsage")};
        const void *values[] = {pageNumber, usageNumber};
        match = CFDictionaryCreate(kCFAllocatorDefault, keys, values, 2,
                                   &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    }
    if (pageNumber) CFRelease(pageNumber);
    if (usageNumber) CFRelease(usageNumber);
    return match;
}

static bool isPMUDieProduct(CFTypeRef product) {
    if (!product || CFGetTypeID(product) != CFStringGetTypeID()) return false;

    // Mac17,9 exposes PMU tdie1–14 in two service groups. Other PMU sensors are not die readings.
    CFStringRef name = product;
    CFStringRef prefix = CFSTR("PMU tdie");
    CFIndex start = CFStringGetLength(prefix);
    CFIndex suffixLength = CFStringGetLength(name) - start;
    if ((suffixLength != 1 && suffixLength != 2) || !CFStringHasPrefix(name, prefix)) return false;

    UniChar first = CFStringGetCharacterAtIndex(name, start);
    if (suffixLength == 1) return first >= '1' && first <= '9';
    UniChar second = CFStringGetCharacterAtIndex(name, start + 1);
    return first == '1' && second >= '0' && second <= '4';
}

HIDTemperatureReader *HIDTemperatureOpen(void) {
    void *library = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY | RTLD_LOCAL);
    if (!library) return NULL;

    ClientCreateFn create = (ClientCreateFn)dlsym(library, "IOHIDEventSystemClientCreate");
    ClientSetMatchingFn setMatching = (ClientSetMatchingFn)dlsym(library, "IOHIDEventSystemClientSetMatching");
    ClientCopyServicesFn copyServices = (ClientCopyServicesFn)dlsym(library, "IOHIDEventSystemClientCopyServices");
    ServiceCopyPropertyFn copyProperty = (ServiceCopyPropertyFn)dlsym(library, "IOHIDServiceClientCopyProperty");
    ServiceCopyEventFn copyEvent = (ServiceCopyEventFn)dlsym(library, "IOHIDServiceClientCopyEvent");
    EventGetTypeFn eventType = (EventGetTypeFn)dlsym(library, "IOHIDEventGetType");
    EventGetFloatValueFn floatValue = (EventGetFloatValueFn)dlsym(library, "IOHIDEventGetFloatValue");

    HIDClientRef client = NULL;
    CFArrayRef services = NULL;
    if (!create || !setMatching || !copyServices || !copyProperty || !copyEvent || !eventType || !floatValue)
        goto unavailable;

    client = create(kCFAllocatorDefault);
    if (!client) goto unavailable;
    CFDictionaryRef match = createTemperatureMatch();
    if (!match) goto unavailable;
    setMatching(client, match);
    CFRelease(match);

    services = copyServices(client);
    if (!services) goto unavailable;
    CFIndex count = CFArrayGetCount(services);
    if (count <= 0 || (size_t)count > (SIZE_MAX - sizeof(HIDTemperatureReader)) / sizeof(HIDTemperatureSensor))
        goto unavailable;

    HIDTemperatureReader *reader = malloc(sizeof(*reader) + (size_t)count * sizeof(reader->sensors[0]));
    if (!reader) goto unavailable;
    *reader = (HIDTemperatureReader){
        .library = library,
        .client = client,
        .copyEvent = copyEvent,
        .eventType = eventType,
        .floatValue = floatValue,
    };
    for (CFIndex i = 0; i < count; ++i) {
        HIDServiceRef service = (HIDServiceRef)CFArrayGetValueAtIndex(services, i);
        if (!service) continue;
        CFTypeRef product = copyProperty(service, CFSTR("Product"));
        HIDTemperatureSensor *sensor = &reader->sensors[reader->count];
        // Product names may repeat across domains; keep each service.
        if (product && CFGetTypeID(product) == CFStringGetTypeID() &&
            CFStringGetCString(product, sensor->product, ProductCapacity, kCFStringEncodingUTF8) &&
            sensor->product[0] != '\0') {
            sensor->isPMUDie = isPMUDieProduct(product);
            CFRetain(service);
            sensor->service = service;
            reader->count++;
        }
        if (product) CFRelease(product);
    }
    CFRelease(services);
    if (reader->count != 0) return reader;
    HIDTemperatureClose(reader);
    return NULL;

unavailable:
    if (services) CFRelease(services);
    if (client) CFRelease(client);
    dlclose(library);
    return NULL;
}

/* The raw level of one service, or NAN when it reports no temperature event. */
static double readLevel(const HIDTemperatureReader *reader, HIDServiceRef service) {
    double value = NAN;
    HIDEventRef event = reader->copyEvent(service, TemperatureEventType, 0, 0);
    if (!event) return value;
    if (reader->eventType(event) == TemperatureEventType)
        value = reader->floatValue(event, TemperatureLevelField);
    CFRelease(event);
    return value;
}

bool HIDTemperatureRead(HIDTemperatureReader *reader, double *celsius) {
    double hottest = 0.0;
    for (size_t i = 0; i < reader->count; ++i) {
        if (!reader->sensors[i].isPMUDie) continue;
        double value = readLevel(reader, reader->sensors[i].service);
        // Reject missing-field zero and implausible values for a live PMU die.
        if (isfinite(value) && value > hottest && value < 150.0) hottest = value;
    }
    if (hottest == 0.0) return false;
    *celsius = hottest;
    return true;
}

size_t HIDTemperatureSensorCount(const HIDTemperatureReader *reader) {
    return reader->count;
}

const char *HIDTemperatureSensorProduct(const HIDTemperatureReader *reader, size_t index) {
    return index < reader->count ? reader->sensors[index].product : "";
}

bool HIDTemperatureSensorIsPMUDie(const HIDTemperatureReader *reader, size_t index) {
    return index < reader->count && reader->sensors[index].isPMUDie;
}

double HIDTemperatureReadService(HIDTemperatureReader *reader, size_t index) {
    return index < reader->count ? readLevel(reader, reader->sensors[index].service) : NAN;
}

void HIDTemperatureClose(HIDTemperatureReader *reader) {
    for (size_t i = 0; i < reader->count; ++i) CFRelease(reader->sensors[i].service);
    CFRelease(reader->client);
    dlclose(reader->library);
    free(reader);
}
