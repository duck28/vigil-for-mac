#import "BatteryPrivate.h"
#import <dlfcn.h>
#import <objc/runtime.h>

// Selectors of PowerUISmartChargeClient, declared so the compiler emits the right calls.
@protocol VGLPowerUIClient
- (id)initWithClientName:(NSString *)name;
- (BOOL)isMCLSupported;
- (NSArray *)availableChargeLimitsWithError:(NSError **)error;
- (unsigned char)getMCLLimitWithError:(NSError **)error;
- (unsigned long long)isMCLCurrentlyEnabled:(NSError **)error;
- (BOOL)setMCLLimit:(unsigned char)limit error:(NSError **)error;
- (BOOL)disableMCL:(NSError **)error;
- (unsigned long long)isSmartChargingCurrentlyEnabled:(NSError **)error;
- (BOOL)enableSmartCharging:(NSError **)error;
- (BOOL)disableSmartCharging:(NSError **)error;
@end

/// The signatures this code was written against. A mismatch means macOS changed the API.
static const struct { const char *name, *types; } kMethods[] = {
    {"initWithClientName:", "@24@0:8@16"},
    {"isMCLSupported", "B16@0:8"},
    {"availableChargeLimitsWithError:", "@24@0:8^@16"},
    {"getMCLLimitWithError:", "C24@0:8^@16"},
    {"isMCLCurrentlyEnabled:", "Q24@0:8^@16"},
    {"setMCLLimit:error:", "B28@0:8C16^@20"},
    {"disableMCL:", "B24@0:8^@16"},
    {"isSmartChargingCurrentlyEnabled:", "Q24@0:8^@16"},
    {"enableSmartCharging:", "B24@0:8^@16"},
    {"disableSmartCharging:", "B24@0:8^@16"},
};

@implementation VGLChargeLimitClient {
    id<VGLPowerUIClient> _client;
}

+ (instancetype)makeClient {
    if (!dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI", RTLD_NOW)) return nil;
    Class cls = NSClassFromString(@"PowerUISmartChargeClient");
    if (!cls) return nil;
    for (size_t i = 0; i < sizeof(kMethods) / sizeof(*kMethods); i++) {
        Method method = class_getInstanceMethod(cls, sel_registerName(kMethods[i].name));
        const char *types = method ? method_getTypeEncoding(method) : NULL;
        if (!types || strcmp(types, kMethods[i].types) != 0) return nil;
    }
    VGLChargeLimitClient *result = [self new];
    result->_client = [(id<VGLPowerUIClient>)[cls alloc] initWithClientName:@"Vigil"];
    return [result->_client isMCLSupported] ? result : nil;
}

- (NSArray<NSNumber *> *)availableLimits:(NSError **)error {
    return [_client availableChargeLimitsWithError:error];
}

- (NSNumber *)manualLimit:(NSError **)error {
    NSError *failure = nil;
    BOOL enabled = [_client isMCLCurrentlyEnabled:&failure] != 0;
    NSInteger limit = failure ? 0 : [_client getMCLLimitWithError:&failure];
    if (failure) {
        if (error) *error = failure;
        return nil;
    }
    return @(enabled ? limit : 100);
}

- (BOOL)setManualLimit:(NSInteger)limit error:(NSError **)error {
    return [_client setMCLLimit:(unsigned char)limit error:error];
}

- (BOOL)disableManualLimit:(NSError **)error {
    return [_client disableMCL:error];
}

- (NSNumber *)optimizedChargingEnabled:(NSError **)error {
    NSError *failure = nil;
    BOOL enabled = [_client isSmartChargingCurrentlyEnabled:&failure] == 1;
    if (failure) {
        if (error) *error = failure;
        return nil;
    }
    return @(enabled);
}

- (BOOL)setOptimizedCharging:(BOOL)enabled error:(NSError **)error {
    return enabled ? [_client enableSmartCharging:error] : [_client disableSmartCharging:error];
}

@end
