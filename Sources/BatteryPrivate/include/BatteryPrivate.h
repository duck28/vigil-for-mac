// Private macOS interfaces used for battery management:
// PowerUI (the charge limit in System Settings › Battery) and the SMC.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// macOS's own charging features, as shown in System Settings.
/// Calls are synchronous XPC, so keep them off the main thread.
@interface VGLChargeLimitClient : NSObject
/// `nil` when this macOS version doesn't offer a charge limit (before 26.4) or changed the API.
+ (nullable instancetype)makeClient;
/// The limits macOS accepts without administrator access.
- (nullable NSArray<NSNumber *> *)availableLimits:(NSError **)error;
/// The manual limit in percent; 100 when it is off.
- (nullable NSNumber *)manualLimit:(NSError **)error;
- (BOOL)setManualLimit:(NSInteger)limit error:(NSError **)error;
- (BOOL)disableManualLimit:(NSError **)error;
/// Optimized Battery Charging. It has its own 80% hold, and the lowest limit wins.
- (nullable NSNumber *)optimizedChargingEnabled:(NSError **)error;
- (BOOL)setOptimizedCharging:(BOOL)enabled error:(NSError **)error;
@end

/// Reads a float (`flt `) SMC key, e.g. a temperature. False when it is absent.
bool VGLSMCReadFloat(const char *key, float *value);
/// Reads a one-byte SMC key.
bool VGLSMCReadByte(const char *key, uint8_t *value);
/// Writes an existing one-byte SMC key and reads it back. Needs root.
bool VGLSMCWriteByte(const char *key, uint8_t value);

NS_ASSUME_NONNULL_END
