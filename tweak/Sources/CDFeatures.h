#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// Feature layer. Everything is defensive runtime discovery: guarded
// swizzles and hierarchy scans that silently no-op when a Discord class,
// label, or view is absent, so a Discord update can disable a feature but
// never crash the app. Clean-built; no astral or Vencord code.

#ifdef __cplusplus
extern "C" {
#endif

// Arm crash-loop safe mode. Called first from the constructor.
void CDFeaturesArmSafeMode(void);
// Install the network layer (NSURLSession swizzles + CDNetworkProtocol)
// from the constructor, right after safe mode is armed, so Discord's
// first sessions/requests are covered. Skipped entirely in safe mode;
// guarded so CDFeaturesInstall calling it again is a no-op.
void CDFeaturesInstallNetworkEarly(void);
// Install theme color interception from the constructor when a theme
// is active, so surfaces are themed as Discord builds them.
void CDFeaturesInstallThemeEarly(void);
// Apply the selected theme live right now (Design Apply), even while
// the menu is open. Incremental; no exit/relaunch needed.
void CDFeaturesApplyThemeNow(void);
// Install the remaining hooks once, after the app is active (staged).
void CDFeaturesInstall(void);
// Re-apply scan-based features. Cheap when nothing scan-based is enabled.
void CDFeaturesApply(void);
BOOL CDFeaturesSafeMode(void);
NSInteger CDFeaturesStage(void);
void CDFeaturesMenuOpened(void);
void CDFeaturesMenuClosed(void);
// Human-readable firing state for Cordz > Diagnostics.
NSString *CDFeaturesDiagnostics(void);
// Toast helper shared with the astral compat layer.
void CDShowToast(NSString *message);
// Bracket Cordz's own view construction so the theme engine never
// remaps menu / What's New / injected-section colors.
void CDThemeSuppressBegin(void);
void CDThemeSuppressEnd(void);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
