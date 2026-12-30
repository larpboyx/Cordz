#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// The mod menu, built to Dieu's trimmed grey mockup: Discord Settings
// sheet with a lowercase cordz category (cordz, plugins, design,
// marketplace, updates) above Discord's own Account Settings rows.
// Marketplace is the built-in catalog only.
@interface CDMenuViewController : UIViewController
// page: nil = Settings home, else cordz|plugins|design|marketplace|updates
- (instancetype)initWithPage:(nullable NSString *)page;
- (NSString *)pageName;
// What's New: shows the current version's sheet if not dismissed yet
// (cordz.whatsNew.seen). Safe to call on every launch.
+ (void)presentWhatsNewIfNeededFrom:(UIViewController *)presenter;
+ (void)presentWhatsNewFrom:(UIViewController *)presenter;
@end

// Close the menu window. Implemented in Tweak.x (owns the window), so it
// is declared as a category: CDMenu.m's main @implementation does not (and
// must not) provide it.
@interface CDMenuViewController (CDClose)
- (void)cdCloseMenu;
@end

NS_ASSUME_NONNULL_END
