#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// Beta 2 feature engine: every Tier 1 + Tier 2 mod apply path, the Discord
// data cache fed by defensive API/gateway observation, and the bridge the
// astral compat layer builds on. Clean-built original code.
//
// Credential rule: Cordz never reads, stores, logs, or prints Discord
// tokens. API calls made for mods/plugins clone a Discord-originated
// request template kept only in memory (headers untouched and unread) and
// change the URL/method/body. If no template has been seen yet, the call
// fails with a named reason in Diagnostics instead of guessing.

// C linkage: CDAstralRuntime.mm (ObjC++) calls these; without extern "C"
// the declarations get C++ mangling and fail to link against the .m
// definitions.
#ifdef __cplusplus
extern "C" {
#endif

void CDModsInstall(void);
void CDModsRegisterCommandsEarly(void);
void CDModsCaptureGatewayTask(NSURLSessionWebSocketTask *task);
void CDModsScan(UIWindow *window);
void CDModsApply(void);
NSString *CDModsDiagnostics(void);
// Outgoing message content transforms (Spotify share commands, astral
// registered commands, message hooks). Returns possibly-new content.
NSString *CDModsTransformOutgoing(NSString *content, NSString *_Nullable channelID);
// Request rewrite stage run before Discord's request leaves. May return a
// rewritten request (silent typing, no-track, always-trust helpers).
NSURLRequest *CDModsRewriteRequest(NSURLRequest *request);
// Response observation stage: feeds the cache, message logger, latency,
// relationship diffs, and astral gateway-style event subscribers.
void CDModsObserveResponse(NSURLRequest *request, NSData *_Nullable data,
                           NSURLResponse *_Nullable response,
                           NSError *_Nullable error, NSTimeInterval startedAt);
// Beta 10 data-rewrite engine. Response/gateway payloads are rewritten
// (mutable JSON, shape-guarded, per-mod try/catch) so mods land in
// Discord's own rendering instead of label scans. Originals are ingested
// into the cache before any rewrite, so the cache stays clean.
NSData *CDModsRewriteResponseData(NSURLRequest *request, NSData *data);
BOOL CDModsWantsResponseRewrite(NSURLRequest *request);
// Returns the frame text to deliver (possibly rewritten, or a heartbeat
// ack {"op":11} when a dispatch must be dropped). Ingests the original.
NSString *CDModsRewriteGatewayReceive(NSString *text);
// Returns the frame text to send (presence merges); nil suppresses it.
NSString *_Nullable CDModsRewriteGatewaySend(NSString *text);
// YES when an enabled mod needs uncompressed gateway frames / cache data;
// the network layer drops compress= from the gateway URL then.
BOOL CDModsNeedsGatewayData(void);
void CDModsObserveGatewayReceive(NSString *text);
// Gear-button viewer text for mods with a local viewer (message logger,
// server info, permissions, hidden channels, relationships). Nil = the
// menu falls back to its text editor / action sheet.
NSString *_Nullable CDModsGearText(NSString *modID);
void CDModsOnToggle(NSString *modID, BOOL on);

// ---- Discord data cache (populated only from traffic Discord itself made)
NSDictionary *_Nullable CDCacheMe(void);
NSDictionary *_Nullable CDCacheUser(NSString *userID);
NSDictionary *_Nullable CDCacheGuild(NSString *guildID);
NSArray<NSDictionary *> *CDCacheGuilds(void);
NSString *_Nullable CDCacheChannelGuild(NSString *channelID);
NSDictionary *_Nullable CDCacheMember(NSString *guildID, NSString *userID);
NSDictionary *_Nullable CDCacheMessage(NSString *channelID, NSString *messageID);
NSDictionary *_Nullable CDCacheChannel(NSString *channelID);
NSArray<NSDictionary *> *CDCacheRelationships(void);
NSDictionary *_Nullable CDCachePresence(NSString *userID);
BOOL CDCacheIsMuted(NSString *guildID, NSString *_Nullable channelID);
BOOL CDCacheIsIgnored(NSString *userID);
NSString *_Nullable CDCacheCurrentChannelID(void);

// ---- Bridge used by the astral compat layer and Tier 2 mods
// Discord API call via the in-memory request template. Completion receives
// parsed JSON (or nil) plus an error string; never hangs.
void CDDiscordAPIRequest(NSString *method, NSString *path,
                         NSDictionary *_Nullable body,
                         void (^completion)(id _Nullable json,
                                            NSString *_Nullable error));
// Generic network fetch for plugin net.request (host allowlist enforced by
// the caller). Completion: body text, status, parsed JSON, error.
void CDNetRequest(NSString *method, NSString *url,
                  NSDictionary *_Nullable headers, NSString *_Nullable body,
                  void (^completion)(NSString *_Nullable text, NSInteger status,
                                     id _Nullable json,
                                     NSString *_Nullable error));
// Gateway-style events: name is a DispatchType string ("MESSAGE_CREATE")
// or an app event ("AppForeground"). Blocks run on the main queue.
void CDAddEventListener(NSString *eventName,
                        void (^block)(NSDictionary *event), NSString *ownerID);
void CDRemoveEventListeners(NSString *ownerID);
void CDDispatchLocalEvent(NSString *eventName, NSDictionary *data);
// Send a raw gateway payload if Discord's socket was captured.
BOOL CDGatewaySendPayload(NSDictionary *payload);
// Message hooks (astral messages.hook + Cordz mods). Send hooks may return
// replacement content; receive hooks observe message dictionaries.
void CDAddMessageHook(NSString *ownerID,
                      NSString *_Nullable (^_Nullable sendHook)(NSString *content,
                                                                 NSString *_Nullable channelID),
                      void (^_Nullable receiveHook)(NSDictionary *message,
                                                    NSString *_Nullable channelID));
void CDRemoveMessageHooks(NSString *ownerID);
// Registered slash-style commands (astral commands.register + CustomCommands
// share the outgoing intercept). Execute block receives the argument text.
void CDRegisterCommand(NSString *ownerID, NSString *name, NSString *description,
                       void (^execute)(NSString *arguments));
void CDUnregisterCommands(NSString *ownerID);
NSArray<NSString *> *CDRegisteredCommandNames(void);
// Composer + navigation helpers (shape-guarded scans, no-op when absent).
NSString *CDComposerText(void);
void CDComposerSetText(NSString *text);
void CDComposerInsertText(NSString *text);
void CDComposerFocus(void);
void CDOpenChannel(NSString *channelID);
void CDCopyToPasteboard(NSString *text);
void CDShowInfoSheet(NSString *title, NSString *body);
void CDShowActionSheet(NSString *title, NSArray<NSString *> *actions,
                       void (^picked)(NSInteger index));
BOOL CDHasPermissionBits(NSString *guildID, NSString *userID,
                         unsigned long long bits);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
