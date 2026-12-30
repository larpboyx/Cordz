#import <UIKit/UIKit.h>
#import "CDAstral.h"
#import "CDFeatures.h"
#import "CDMenu.h"
#import "CDSettings.h"

// Cordz entry point. Clean-built: no astral or Vencord code. The constructor
// arms safe mode, then installs only the network layer early (beta 8: so
// Discord's first sessions/requests are covered); every other hook still
// installs after the app is active, staged, so a bad launch can never take
// Discord down with it. Safe mode skips the early network install too.

// CDMenuViewController (CDClose) is declared in CDMenu.h (imported above);
// its implementation lives below, with the menu window it closes.

static UIWindow *CDMenuWindow;

static UIViewController *CDTopViewController(void) {
  UIViewController *vc = CDMenuWindow.rootViewController;
  while (vc.presentedViewController) vc = vc.presentedViewController;
  return vc;
}

static UIWindowScene *CDActiveScene(void) {
  for (UIScene *scene in UIApplication.sharedApplication.connectedScenes)
    if ([scene isKindOfClass:UIWindowScene.class] &&
        scene.activationState == UISceneActivationStateForegroundActive)
      return (UIWindowScene *)scene;
  return nil;
}

static void CDPresentMenuLocked(NSString *page);
static void CDPresentMenuPage(NSString *page) {
  @try { CDPresentMenuLocked(page); }
  @catch (NSException *e) {
    NSLog(@"[Cordz] present menu failed: %@ %@", e.name, e.reason);
    CDMenuWindow.hidden = YES;
    CDMenuWindow = nil;
    CDFeaturesMenuClosed();
  }
  if (!CDMenuWindow) CDFeaturesMenuClosed();
}

static void CDPresentMenuLocked(NSString *page) {
  CDFeaturesMenuOpened();
  if (CDMenuWindow) {
    CDMenuWindow.hidden = NO;
    if (page.length) {
      UINavigationController *nav =
          (UINavigationController *)CDMenuWindow.rootViewController;
      CDMenuViewController *home =
          [[CDMenuViewController alloc] initWithPage:nil];
      CDMenuViewController *next =
          [[CDMenuViewController alloc] initWithPage:page];
      [nav setViewControllers:@[ home, next ] animated:NO];
    }
    return;
  }
  UIWindowScene *scene = CDActiveScene();
  if (!scene) return;
  CDMenuWindow = [[UIWindow alloc] initWithWindowScene:scene];
  CDMenuWindow.windowLevel = UIWindowLevelAlert + 1;
  CDMenuViewController *home = [[CDMenuViewController alloc] initWithPage:nil];
  UINavigationController *nav =
      [[UINavigationController alloc] initWithRootViewController:home];
  nav.navigationBarHidden = YES;
  if (page.length) {
    CDMenuViewController *next =
        [[CDMenuViewController alloc] initWithPage:page];
    [nav pushViewController:next animated:NO];
  }
  CDMenuWindow.rootViewController = nav;
  CDMenuWindow.hidden = NO;
  [CDMenuViewController presentWhatsNewIfNeededFrom:CDTopViewController()];
}

@implementation CDMenuViewController (CDClose)
- (void)cdCloseMenu {
  CDMenuWindow.hidden = YES;
  CDFeaturesMenuClosed();
  // Rebuild next open so theme/settings changes show everywhere.
  CDMenuWindow = nil;
}
@end

static void CDStageOne(void) {
  @try {
    CDFeaturesInstall();
    if (CDFeaturesSafeMode()) {
      CDShowToast(@"Cordz safe mode: hooks paused. Shake to open Cordz.");
    } else {
      [[CDAstral shared] startEnabledPlugins];
    }
    // What's New on first load of this version, over Discord itself.
    UIWindowScene *scene = CDActiveScene();
    for (UIWindow *window in scene.windows) {
      if (!window.hidden && window.windowLevel == UIWindowLevelNormal &&
          window.rootViewController) {
        UIViewController *top = window.rootViewController;
        while (top.presentedViewController) top = top.presentedViewController;
        [CDMenuViewController presentWhatsNewIfNeededFrom:top];
        break;
      }
    }
  } @catch (NSException *e) {
    NSLog(@"[Cordz] stage 1 failed: %@ %@", e.name, e.reason);
  }
}

%ctor {
  NSString *bundleID = NSBundle.mainBundle.bundleIdentifier ?: @"";
  NSString *exe = NSProcessInfo.processInfo.processName ?: @"";
  NSString *bundlePath = NSBundle.mainBundle.bundlePath ?: @"";
  // Exact Discord ID, plus signer-altered variants (ESign may change the
  // bundle ID; an exact allowlist would silently kill the whole tweak).
  // Extensions are excluded by path + name.
  BOOL mainApp = [bundleID isEqualToString:@"com.hammerandchisel.discord"] ||
                 [bundleID containsString:@"hammerandchisel"] ||
                 [exe isEqualToString:@"Discord"];
  if (!mainApp || [bundlePath containsString:@".appex"] ||
      [exe containsString:@"Extension"] || [exe containsString:@"Widget"]) {
    NSLog(@"[Cordz] skipping non-main process %@ (%@)", exe, bundleID);
    return;
  }
  NSLog(@"[Cordz] ctor in %@", exe);
  // Arm safe mode first, then the network layer only; the rest stays
  // staged after activation. Early install skips itself in safe mode.
  @try { CDFeaturesArmSafeMode(); }
  @catch (NSException *e) {
    NSLog(@"[Cordz] safe mode arm failed: %@ %@", e.name, e.reason);
  }
  @try { CDFeaturesInstallNetworkEarly(); }
  @catch (NSException *e) {
    NSLog(@"[Cordz] network early failed: %@ %@", e.name, e.reason);
  }
  dispatch_async(dispatch_get_main_queue(), ^{
    [[NSNotificationCenter defaultCenter]
        addObserverForName:@"cordz.openMenu" object:nil
                     queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *note) {
      CDPresentMenuPage(note.userInfo[@"page"]);
    }];
    __block BOOL staged = NO;
    void (^stageOnce)(void) = ^{
      if (staged) return;
      staged = YES;
      // Let Discord settle before any hook or hierarchy work.
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC),
                     dispatch_get_main_queue(), ^{ CDStageOne(); });
    };
    [[NSNotificationCenter defaultCenter]
        addObserverForName:UIApplicationDidBecomeActiveNotification
                    object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *note) { stageOnce(); }];
    if (UIApplication.sharedApplication.applicationState ==
        UIApplicationStateActive)
      stageOnce();
  });
}
