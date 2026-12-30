#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// Clean-room astral plugin compatibility. Cordz parses astral plugin
// manifests, shows their declared permissions before enabling, runs the
// Pluto code in a sandbox with Cordz's own astral.* shim, and records any
// unsupported API call in Diagnostics. No astral code is copied or forked;
// premium-bypass and ad-blocking plugins are blocked even if imported.
@interface CDAstralPlugin : NSObject
@property (nonatomic, copy) NSString *pluginID;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *pluginDescription;
@property (nonatomic, copy) NSString *version;
@property (nonatomic, copy) NSString *minAPIVersion;
@property (nonatomic, copy) NSArray<NSString *> *permissions;
@property (nonatomic, copy) NSArray<NSString *> *networkHosts;
@property (nonatomic, copy) NSArray<NSString *> *authors;
@property (nonatomic, copy) NSString *directory; // on-device plugin folder
@property (nonatomic) BOOL enabled;
@property (nonatomic, copy, nullable) NSString *lastError;
- (NSDictionary *)dictionaryRepresentation;
+ (nullable instancetype)pluginFromDictionary:(NSDictionary *)dict;
@end

@interface CDAstral : NSObject
+ (instancetype)shared;
- (NSArray<CDAstralPlugin *> *)plugins;
// Import a plugin .zip or folder picked in Files. Failure always carries a
// human reason; nothing fails silently.
- (void)importFromURL:(NSURL *)url
           completion:(void (^)(CDAstralPlugin *_Nullable plugin,
                                NSString *_Nullable errorMessage))completion;
- (void)setPlugin:(CDAstralPlugin *)plugin enabled:(BOOL)enabled;
- (void)deletePlugin:(CDAstralPlugin *)plugin;
- (void)startEnabledPlugins;
- (NSString *)diagnostics;
+ (NSString *)runtimeDescription;
@end

NS_ASSUME_NONNULL_END
