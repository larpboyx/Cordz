#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// The mod menu, built to the approved mockup: Discord Settings sheet with a
// Cordz category (Cordz, Plugins, Design, Updates) above Discord's own
// Account Settings rows. No store row or screen, by Dieu's word.
@interface CDMenuViewController : UIViewController
// page: nil = Settings home, else cordz|plugins|design|updates
- (instancetype)initWithPage:(nullable NSString *)page;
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
