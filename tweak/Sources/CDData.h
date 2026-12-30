#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Mod catalog. Each entry: id, name, description, author, version, icon
// (SF Symbol), status (implemented|partial|coming), optional gear
// (settings hint).
//
// Status is honest, audited against Phoenix (Discord's native renderer,
// which does not expose message text as UILabels):
// - implemented: working by construction. Send-path transforms run in the
//   network core on every outgoing message/request; the rest own their
//   surface outright (composer counter, theme engine, pasteboard copy).
// - partial: real code, but it only fires on some surfaces or on data
//   Cordz can actually see (gateway text frames only, zstd frames missed,
//   cache/API-template dependent, UIImageView/UIButton scans, gear pages
//   fed by that cache). It may do nothing in places. Description says so.
// - coming: no reachable apply path on Phoenix today (UILabel-text scans,
//   toast-only stubs, missing data). Card shows Coming in a later beta
//   and the toggle stays disabled. Never ship a dead toggle pretending
//   to work.
@interface CDData : NSObject
+ (NSArray<NSDictionary *> *)tierOneMods;
+ (NSArray<NSDictionary *> *)tierTwoMods;
+ (NSArray<NSDictionary *> *)allMods;
// Implemented only; partial mods are never counted as implemented.
+ (NSUInteger)implementedCountForTier:(NSInteger)tier;
+ (NSUInteger)partialCountForTier:(NSInteger)tier;
+ (NSUInteger)comingCountForTier:(NSInteger)tier;
+ (nullable NSDictionary *)modWithID:(NSString *)modID;
+ (NSUInteger)implementedCount;
+ (NSUInteger)partialCount;
+ (NSUInteger)comingCount;
@end

NS_ASSUME_NONNULL_END
