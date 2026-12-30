#import "CDMods.h"
#import "CDSettings.h"
#import "CDFeatures.h"

// Shared internals between CDMods.m (cache/network/gateway/bridge) and
// CDModsUI.m (hierarchy-scan mod apply paths).

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

BOOL CDModOn(NSString *modID);
void CDModBump(NSString *modID);
void CDModLog(NSString *line);
UIWindow *_Nullable CDModKeyWindow(void);
void CDModWalkViews(UIView *view, NSInteger depth, void (^block)(UIView *view));
UIViewController *_Nullable CDModTopViewController(void);

// Cache stores (mutable, main-queue confined after install).
NSMutableDictionary *CDStoreUsers(void);
NSMutableDictionary *CDStoreGuilds(void);
NSMutableDictionary *CDStoreChannels(void);
NSMutableDictionary *CDStoreMembers(void);      // "guild:user" -> member
NSMutableDictionary *CDStoreMessages(void);     // "channel:message" -> msg
NSMutableDictionary *CDStorePresences(void);    // user -> presence
NSMutableDictionary *CDStoreVoiceStates(void);  // user -> voice state
NSMutableDictionary *CDStoreTyping(void);       // channel -> {user: date}
NSMutableDictionary *CDStoreReactions(void);    // "channel:message:emoji" -> [userIDs]
NSMutableArray *CDStoreMessageLog(void);        // deleted/edited entries
void CDCacheStoreMessage(NSDictionary *message);
void CDCacheStoreUser(NSDictionary *user);
void CDCacheStoreGuild(NSDictionary *guild);
void CDCacheStoreChannel(NSDictionary *channel);
NSString *_Nullable CDUsernameForID(NSString *userID);
NSString *_Nullable CDUserIDForUsername(NSString *username);
UIColor *_Nullable CDRoleColorForUser(NSString *userID);
NSString *CDCDNURL(NSString *path);

// Overlay helpers for scan mods. Every overlay is tagged, capped, and
// removed when its mod turns off (restore-originals rule).
UIView *_Nullable CDOverlayPill(UIView *host, NSString *modID, NSString *text,
                                NSString *_Nullable icon);
void CDRemoveOverlays(NSString *modID);
void CDAttachTap(UIView *view, NSString *modID,
                 void (^block)(UIView *view));
id _Nullable CDAssociated(UIView *view, NSString *key);
void CDSetAssociated(UIView *view, NSString *key, id _Nullable value);
UIImage *_Nullable CDCachedImage(NSString *url, void (^_Nullable loaded)(UIImage *image));
void CDShowImageViewer(UIImage *_Nullable image, NSString *_Nullable url,
                       NSString *title);
NSDate *_Nullable CDDateFromSnowflake(NSString *snowflake);
NSString *CDRelativeTime(NSDate *date);
NSString *CDNowPlayingText(void);

// Beta 10 UI entry points (CDModsUI.m), called from CDMods.m data/command
// paths. All are main-queue, safe-mode no-ops, and default-off gated by
// their mod ids (preview-message, favorite-emoji-first, add-attachments,
// jump-to-top). CDModsUIComposerChanged with empty text is also the
// keyboard-hidden signal: it clears the preview pill and favorites bar.
void CDModsUIPickAttachmentForMessage(NSDictionary *message);
void CDModsUIComposerChanged(NSString *text);
void CDModsUIRefreshOverlays(void);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
