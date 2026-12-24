#import "BatteryPrivate.h"
#import <IOKit/IOKitLib.h>

// Layout of the AppleSMC user client's call structure (80 bytes).
typedef struct {
    uint32_t key;
    struct { uint8_t major, minor, build, reserved; uint16_t release; } version;
    struct { uint16_t version, length; uint32_t cpu, gpu, memory; } power;
    struct { uint32_t size, type; uint8_t attributes; } info;
    uint8_t result, status, command;
    uint32_t index;
    uint8_t bytes[32];
} SMCCall;
_Static_assert(sizeof(SMCCall) == 80, "unexpected SMC structure layout");

enum { kSMCRead = 5, kSMCWrite = 6, kSMCInfo = 9 };

static io_connect_t connection(void) {
    static io_connect_t port;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
        if (!service) return;
        if (IOServiceOpen(service, mach_task_self(), 0, &port) != kIOReturnSuccess) port = 0;
        IOObjectRelease(service);
    });
    return port;
}

static bool call(SMCCall *in, SMCCall *out) {
    size_t size = sizeof(*out);
    return connection() && IOConnectCallStructMethod(connection(), 2, in, sizeof(*in), out, &size) == kIOReturnSuccess
        && out->result == 0;
}

static bool prepare(const char *key, uint32_t size, SMCCall *request) {
    if (strlen(key) != 4) return false;
    *request = (SMCCall){0};
    request->key = (uint32_t)key[0] << 24 | (uint32_t)key[1] << 16 | (uint32_t)key[2] << 8 | (uint32_t)key[3];
    request->command = kSMCInfo;
    SMCCall reply = {0};
    if (!call(request, &reply) || reply.info.size != size) return false;
    request->info.size = size;
    request->info.type = reply.info.type;
    return true;
}

static bool readBytes(const char *key, void *value, uint32_t size, uint32_t type) {
    SMCCall request, reply = {0};
    if (!prepare(key, size, &request) || (type && request.info.type != type)) return false;
    request.command = kSMCRead;
    if (!call(&request, &reply)) return false;
    memcpy(value, reply.bytes, size);
    return true;
}

bool VGLSMCReadFloat(const char *key, float *value) {
    return readBytes(key, value, sizeof(float), 'flt ');
}

bool VGLSMCReadByte(const char *key, uint8_t *value) {
    return readBytes(key, value, 1, 0);
}

bool VGLSMCWriteByte(const char *key, uint8_t value) {
    SMCCall request, reply = {0};
    if (!prepare(key, 1, &request)) return false;
    request.command = kSMCWrite;
    request.bytes[0] = value;
    uint8_t stored;
    return call(&request, &reply) && VGLSMCReadByte(key, &stored) && stored == value;
}
