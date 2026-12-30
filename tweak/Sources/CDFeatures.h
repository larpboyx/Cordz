#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// Feature layer. Everything is defensive runtime discovery: guarded
// swizzles and hierarchy scans that silently no-op when a Discord class,
// label, or view is absent, so a Discord update can disable a feature but
// never crash the app. Clean-built; no astral or Vencord code.

#ifdef __cplusplus
extern "C" {
#endif

// Arm crash-loop safe mode. Called from the constructor, installs nothing.
void CDFeaturesArmSafeMode(void);
// Install hooks once, after the app is active (staged launch).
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
