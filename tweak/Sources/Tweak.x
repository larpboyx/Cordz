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
    // Beta 9: reuse the built pages. Rebuilding home + page from
    // scratch on every open was most of the tap-to-open lag; pages
    // rebuild themselves on appear when state may have changed.
    UINavigationController *nav =
        (UINavigationController *)CDMenuWindow.rootViewController;
    if (page.length) {
      CDMenuViewController *existing = nil;
      for (UIViewController *vc in nav.viewControllers)
        if ([vc isKindOfClass:CDMenuViewController.class] &&
            [((CDMenuViewController *)vc).pageName isEqualToString:page])
          existing = (CDMenuViewController *)vc;
      if (existing) {
        [nav popToViewController:existing animated:NO];
      } else {
        CDMenuViewController *home =
            (CDMenuViewController *)nav.viewControllers.firstObject;
        CDMenuViewController *next =
            [[CDMenuViewController alloc] initWithPage:page];
        [nav setViewControllers:@[ home, next ] animated:NO];
      }
    } else {
      [nav popToRootViewControllerAnimated:NO];
    }
    CDMenuWindow.hidden = NO;
    [CDMenuViewController presentWhatsNewIfNeededFrom:CDTopViewController()];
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


// ------------------------------------------------- in-Settings pages
// Beta 9: tapping a cordz row in Discord Settings opens the Cordz
// page INSIDE that Settings sheet, like a normal Discord settings
// subpage — not a separate Cordz window with its own fake Settings
// home (that was the stripped cordz-only page Dieu hit on back).
// The page is a child nav controller over the Settings container
// with a push-style slide; Discord's Settings underneath is never
// touched, so back/swipe-back restores the full list and scroll
// position exactly. The injected section stays in Discord's
// hierarchy the whole time. Shake/pill still use the window above.
static UINavigationController *CDOverlayNav;
static __weak UIViewController *CDOverlayHost;
static BOOL CDOverlayAnimating;

static UIViewController *CDHostViewController(UIView *view) {
  for (UIResponder *responder = view; responder;
       responder = responder.nextResponder)
    if ([responder isKindOfClass:UIViewController.class])
      return (UIViewController *)responder;
  return nil;
}

static void CDCloseOverlay(BOOL animated) {
  if (!CDOverlayNav || CDOverlayAnimating) return;
  UIView *overlayView = CDOverlayNav.view;
  void (^finish)(void) = ^{
    [CDOverlayNav willMoveToParentViewController:nil];
    [overlayView removeFromSuperview];
    [CDOverlayNav removeFromParentViewController];
    CDOverlayHost = nil;
    CDOverlayAnimating = NO;
    CDFeaturesMenuClosed();
  };
  if (!animated) {
    finish();
    return;
  }
  CDOverlayAnimating = YES;
  [UIView animateWithDuration:0.30 delay:0
      options:UIViewAnimationOptionCurveEaseInOut
      animations:^{
        overlayView.transform = CGAffineTransformMakeTranslation(
            overlayView.bounds.size.width, 0);
      }
      completion:^(__unused BOOL done) {
        overlayView.transform = CGAffineTransformIdentity;
        finish();
      }];
}

@interface CDOverlayGestureTarget : NSObject
- (void)edgePan:(UIScreenEdgePanGestureRecognizer *)gesture;
@end
@implementation CDOverlayGestureTarget
- (void)edgePan:(UIScreenEdgePanGestureRecognizer *)gesture {
  if (!CDOverlayNav || CDOverlayAnimating) return;
  // Only swipe back from the page root; deeper pages pop normally.
  if (CDOverlayNav.viewControllers.count > 1) return;
  UIView *overlayView = CDOverlayNav.view;
  CGFloat width = overlayView.bounds.size.width;
  CGFloat x = MAX(0, [gesture translationInView:overlayView].x);
  if (gesture.state == UIGestureRecognizerStateChanged) {
    overlayView.transform = CGAffineTransformMakeTranslation(x, 0);
  } else if (gesture.state == UIGestureRecognizerStateEnded ||
             gesture.state == UIGestureRecognizerStateCancelled) {
    CGFloat velocity = [gesture velocityInView:overlayView].x;
    if (x > width * 0.35 || velocity > 600) {
      CDOverlayAnimating = YES;
      [UIView animateWithDuration:0.22 delay:0
          options:UIViewAnimationOptionCurveEaseOut
          animations:^{
            overlayView.transform =
                CGAffineTransformMakeTranslation(width, 0);
          }
          completion:^(__unused BOOL done) {
            overlayView.transform = CGAffineTransformIdentity;
            CDOverlayAnimating = NO;
            CDCloseOverlay(NO);
          }];
    } else {
      [UIView animateWithDuration:0.22 delay:0
          options:UIViewAnimationOptionCurveEaseOut
          animations:^{
            overlayView.transform = CGAffineTransformIdentity;
          }
          completion:nil];
    }
  }
}
@end

static BOOL CDPresentInSettings(NSString *page, UIView *sourceView) {
  UIViewController *host = CDHostViewController(sourceView);
  if (!host || !page.length) return NO;
  CDFeaturesMenuOpened();
  if (!CDOverlayNav) {
    CDMenuViewController *root =
        [[CDMenuViewController alloc] initWithPage:page];
    CDOverlayNav =
        [[UINavigationController alloc] initWithRootViewController:root];
    CDOverlayNav.navigationBarHidden = YES;
    static CDOverlayGestureTarget *gestureTarget;
    gestureTarget = [CDOverlayGestureTarget new];
    UIScreenEdgePanGestureRecognizer *edgePan =
        [[UIScreenEdgePanGestureRecognizer alloc]
            initWithTarget:gestureTarget action:@selector(edgePan:)];
    edgePan.edges = UIRectEdgeLeft;
    [CDOverlayNav.view addGestureRecognizer:edgePan];
  } else {
    // Reuse built pages; switch root page if a different row tapped.
    CDMenuViewController *root =
        (CDMenuViewController *)CDOverlayNav.viewControllers.firstObject;
    if (![root.pageName isEqualToString:page]) {
      CDMenuViewController *next =
          [[CDMenuViewController alloc] initWithPage:page];
      [CDOverlayNav setViewControllers:@[ next ] animated:NO];
    } else {
      [CDOverlayNav popToRootViewControllerAnimated:NO];
    }
  }
  if (CDOverlayHost == host &&
      CDOverlayNav.view.superview == host.view) {
    [host.view bringSubviewToFront:CDOverlayNav.view];
    return YES;
  }
  if (CDOverlayNav.parentViewController) {
    [CDOverlayNav willMoveToParentViewController:nil];
    [CDOverlayNav.view removeFromSuperview];
    [CDOverlayNav removeFromParentViewController];
  }
  CDOverlayHost = host;
  [host addChildViewController:CDOverlayNav];
  CDOverlayNav.view.frame = host.view.bounds;
  CDOverlayNav.view.autoresizingMask =
      UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  CDOverlayNav.view.layer.cornerRadius = host.view.layer.cornerRadius;
  CDOverlayNav.view.clipsToBounds = YES;
  CDOverlayNav.view.layer.shadowColor = UIColor.blackColor.CGColor;
  CDOverlayNav.view.layer.shadowOpacity = 0.35;
  CDOverlayNav.view.layer.shadowRadius = 12;
  CDOverlayNav.view.layer.shadowOffset = CGSizeMake(-4, 0);
  [host.view addSubview:CDOverlayNav.view];
  [CDOverlayNav didMoveToParentViewController:host];
  CGFloat width = host.view.bounds.size.width;
  CDOverlayNav.view.transform =
      CGAffineTransformMakeTranslation(width, 0);
  CDOverlayAnimating = YES;
  [UIView animateWithDuration:0.32 delay:0
      options:UIViewAnimationOptionCurveEaseInOut
      animations:^{
        CDOverlayNav.view.transform = CGAffineTransformIdentity;
      }
      completion:^(__unused BOOL done) {
        CDOverlayAnimating = NO;
        UIViewController *top = CDOverlayNav.topViewController;
        while (top.presentedViewController)
          top = top.presentedViewController;
        [CDMenuViewController presentWhatsNewIfNeededFrom:top];
      }];
  return YES;
}

@implementation CDMenuViewController (CDClose)
- (void)cdCloseMenu {
  CDMenuWindow.hidden = YES;
  CDFeaturesMenuClosed();
  // Keep the window/pages alive for an instant next open; each page
  // rebuilds on appear, so theme/settings changes still show.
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
  @try { CDFeaturesInstallThemeEarly(); }
  @catch (NSException *e) {
    NSLog(@"[Cordz] theme early failed: %@ %@", e.name, e.reason);
  }
  dispatch_async(dispatch_get_main_queue(), ^{
    [[NSNotificationCenter defaultCenter]
        addObserverForName:@"cordz.openMenu" object:nil
                     queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *note) {
      NSString *page = note.userInfo[@"page"];
      @try {
        if ([note.object isKindOfClass:UIView.class] &&
            CDPresentInSettings(page, (UIView *)note.object))
          return;
      } @catch (NSException *e) {
        NSLog(@"[Cordz] in-settings present failed: %@ %@", e.name,
              e.reason);
        CDCloseOverlay(NO);
      }
      CDPresentMenuPage(page);
    }];
    [[NSNotificationCenter defaultCenter]
        addObserverForName:@"cordz.closeMenuOverlay" object:nil
                     queue:NSOperationQueue.mainQueue
                usingBlock:^(__unused NSNotification *note) {
      CDCloseOverlay(YES);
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
