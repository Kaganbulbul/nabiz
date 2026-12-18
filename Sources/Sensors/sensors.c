#include "Sensors.h"
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/hidsystem/IOHIDServiceClient.h>
#include <math.h>
#include <string.h>
#include <stdlib.h>
#include <sys/sysctl.h>
#include <sys/socket.h>
#include <net/if.h>
#include <net/route.h>
#include <net/if_dl.h>

// ---------- SMC ----------
typedef struct { char major, minor, build, reserved; uint16_t release; } smc_vers;
typedef struct { uint16_t version, length; uint32_t cpu, gpu, mem; } smc_plimit;
typedef struct { uint32_t dataSize, dataType; char dataAttributes; } smc_keyinfo;
typedef struct {
    uint32_t key; smc_vers vers; smc_plimit plimit; smc_keyinfo keyInfo;
    char result, status, data8; uint32_t data32; unsigned char bytes[32];
} smc_data;

static io_connect_t g_conn = 0;

static uint32_t k4(const char *s) {
    return ((uint32_t)s[0] << 24) | ((uint32_t)s[1] << 16) | ((uint32_t)s[2] << 8) | (uint32_t)s[3];
}

static int smc_call(smc_data *in, smc_data *out) {
    size_t outSize = sizeof(smc_data);
    return IOConnectCallStructMethod(g_conn, 2, in, sizeof(smc_data), out, &outSize);
}

int nabiz_smc_open(void) {
    if (g_conn) return 0;
    io_service_t svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!svc) return -1;
    kern_return_t r = IOServiceOpen(svc, mach_task_self(), 0, &g_conn);
    IOObjectRelease(svc);
    return r == KERN_SUCCESS ? 0 : -1;
}

double nabiz_smc_read(const char *key) {
    if (!g_conn || strlen(key) != 4) return NAN;
    smc_data in, out;
    memset(&in, 0, sizeof in); memset(&out, 0, sizeof out);
    in.key = k4(key); in.data8 = 9; // read key info
    if (smc_call(&in, &out) || out.result) return NAN;
    uint32_t size = out.keyInfo.dataSize, type = out.keyInfo.dataType;
    memset(&in, 0, sizeof in); memset(&out, 0, sizeof out);
    in.key = k4(key); in.keyInfo.dataSize = size; in.data8 = 5; // read bytes
    if (smc_call(&in, &out) || out.result) return NAN;
    if (type == k4("flt ") && size == 4) { float f; memcpy(&f, out.bytes, 4); return f; }
    if (type == k4("ui8 ")) return out.bytes[0];
    if (type == k4("ui16")) return (out.bytes[0] << 8) | out.bytes[1];
    return NAN;
}

int nabiz_smc_keys(const char *prefix, char (*out)[5], int max) {
    if (!g_conn) return 0;
    smc_data in, o;
    memset(&in, 0, sizeof in); memset(&o, 0, sizeof o);
    in.key = k4("#KEY"); in.data8 = 9;
    if (smc_call(&in, &o) || o.result) return 0;
    uint32_t sz = o.keyInfo.dataSize;
    memset(&in, 0, sizeof in); memset(&o, 0, sizeof o);
    in.key = k4("#KEY"); in.keyInfo.dataSize = sz; in.data8 = 5;
    if (smc_call(&in, &o) || o.result) return 0;
    uint32_t n = ((uint32_t)o.bytes[0] << 24) | ((uint32_t)o.bytes[1] << 16) | ((uint32_t)o.bytes[2] << 8) | o.bytes[3];
    size_t plen = strlen(prefix);
    int c = 0;
    for (uint32_t i = 0; i < n && c < max; i++) {
        memset(&in, 0, sizeof in); memset(&o, 0, sizeof o);
        in.data8 = 8; in.data32 = i; // key at index
        if (smc_call(&in, &o) || o.result) continue;
        char k[5] = { (char)(o.key >> 24), (char)(o.key >> 16), (char)(o.key >> 8), (char)o.key, 0 };
        if (strncmp(k, prefix, plen) != 0) continue;
        if (isnan(nabiz_smc_read(k))) continue;
        memcpy(out[c++], k, 5);
    }
    return c;
}

int nabiz_net_bytes(uint64_t *in, uint64_t *out) {
    int mib[6] = { CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0 };
    size_t len = 0;
    if (sysctl(mib, 6, NULL, &len, NULL, 0) < 0) return -1;
    char *buf = malloc(len);
    if (!buf) return -1;
    if (sysctl(mib, 6, buf, &len, NULL, 0) < 0) { free(buf); return -1; }
    uint64_t i = 0, o = 0;
    for (char *p = buf; p < buf + len; ) {
        struct if_msghdr *ifm = (struct if_msghdr *)p;
        if (ifm->ifm_msglen == 0) break;
        if (ifm->ifm_type == RTM_IFINFO2) {
            struct if_msghdr2 *m2 = (struct if_msghdr2 *)p;
            struct sockaddr_dl *sdl = (struct sockaddr_dl *)(m2 + 1);
            char name[IFNAMSIZ + 1] = {0};
            memcpy(name, sdl->sdl_data, sdl->sdl_nlen < IFNAMSIZ ? sdl->sdl_nlen : IFNAMSIZ);
            if (strncmp(name, "en", 2) == 0) { i += m2->ifm_data.ifi_ibytes; o += m2->ifm_data.ifi_obytes; }
        }
        p += ifm->ifm_msglen;
    }
    free(buf);
    *in = i; *out = o;
    return 0;
}

// ---------- HID temperature sensors (private but stable API) ----------
typedef struct __IOHIDEvent *IOHIDEventRef;
typedef struct __IOHIDEventSystemClient *IOHIDEventSystemClientRef;
extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef);
extern int IOHIDEventSystemClientSetMatching(IOHIDEventSystemClientRef, CFDictionaryRef);
extern CFArrayRef IOHIDEventSystemClientCopyServices(IOHIDEventSystemClientRef);
extern IOHIDEventRef IOHIDServiceClientCopyEvent(IOHIDServiceClientRef, int64_t, int32_t, int64_t);
extern double IOHIDEventGetFloatValue(IOHIDEventRef, int32_t);

static IOHIDEventSystemClientRef g_hid = NULL;

int nabiz_hid_temps(nabiz_hid_temp *out, int max) {
    if (!g_hid) {
        int page = 0xff00, usage = 5;
        CFNumberRef p = CFNumberCreate(NULL, kCFNumberIntType, &page);
        CFNumberRef u = CFNumberCreate(NULL, kCFNumberIntType, &usage);
        const void *keys[] = { CFSTR("PrimaryUsagePage"), CFSTR("PrimaryUsage") };
        const void *vals[] = { p, u };
        CFDictionaryRef m = CFDictionaryCreate(NULL, keys, vals, 2,
            &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        g_hid = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
        if (g_hid) IOHIDEventSystemClientSetMatching(g_hid, m);
        CFRelease(m); CFRelease(p); CFRelease(u);
        if (!g_hid) return 0;
    }
    CFArrayRef services = IOHIDEventSystemClientCopyServices(g_hid);
    if (!services) return 0;
    int n = 0;
    for (CFIndex i = 0; i < CFArrayGetCount(services) && n < max; i++) {
        IOHIDServiceClientRef sc = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(services, i);
        IOHIDEventRef ev = IOHIDServiceClientCopyEvent(sc, 15 /* temperature */, 0, 0);
        if (!ev) continue;
        double v = IOHIDEventGetFloatValue(ev, 15 << 16);
        CFRelease(ev);
        CFStringRef name = (CFStringRef)IOHIDServiceClientCopyProperty(sc, CFSTR("Product"));
        out[n].name[0] = 0;
        if (name) { CFStringGetCString(name, out[n].name, sizeof out[n].name, kCFStringEncodingUTF8); CFRelease(name); }
        out[n].celsius = v;
        n++;
    }
    CFRelease(services);
    return n;
}
