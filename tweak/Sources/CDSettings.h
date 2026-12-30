#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// One version, everywhere. Bump this, version.txt and CHANGELOG.md together,
// and add the new version's entry to +changelog — the What's New sheet then
// shows itself on first load of that version (standing rule).
#ifdef __cplusplus
extern "C" {
#endif
extern NSString *const CDVersion;
#ifdef __cplusplus
}
#endif

@interface CDSettings : NSObject
+ (instancetype)shared;

// Version-keyed What's New highlights: version -> [{icon,title,description}]
+ (NSDictionary<NSString *, NSArray<NSDictionary *> *> *)changelog;
+ (NSString *)versionLabel; // "1.0.0 beta 2"

// Mod toggles persist as cordz.mod.<id>; design choices as cordz.design.*.
- (BOOL)modEnabled:(NSString *)modID;
- (void)setModEnabled:(BOOL)value forID:(NSString *)modID;
- (NSString *)stringForKey:(NSString *)key;
- (void)setString:(NSString *)value forKey:(NSString *)key;
- (BOOL)boolForKey:(NSString *)key;
- (void)setBool:(BOOL)value forKey:(NSString *)key;

// Theme: Cordz Pink is the default accent from the approved mockup.
@property (nonatomic, copy) NSString *themeName;
- (UIColor *)accentColor;
- (UIColor *)backgroundColor;
- (UIColor *)cardColor;
// Full palette for the theme engine: accent, bg, card, elevated, text,
// muted. Derived from the theme row so every theme recolors the whole
// client, not just the accent.
- (NSDictionary<NSString *, UIColor *> *)themePalette;
// YES when a non-Discord theme is selected and ClientTheme is on.
- (BOOL)themeActive;
+ (UIColor *)colorFromHex:(NSString *)hex;
// [name, accentHex, bgHex, cardHex, credit]; "Discord" = default, off.
+ (NSArray<NSArray<NSString *> *> *)themes;

// Diagnostics counters (cordz.diag.*), screenshot-able, local only.
- (void)bumpCounter:(NSString *)name;
- (NSDictionary<NSString *, NSNumber *> *)counters;
- (void)resetCounters;

+ (void)cdOpenMenu;
+ (void)cdOpenMenuPage:(nullable NSString *)page;
// Settings-section row target: page in sender.accessibilityIdentifier.
+ (void)cdOpenMenuPageButton:(UIButton *)sender;
- (void)resetAll;
@end

NS_ASSUME_NONNULL_END
