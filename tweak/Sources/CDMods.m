#import "CDModsInternal.h"
#import <objc/runtime.h>

// Beta 2 engine core. Defensive throughout: shape guards on every Discord
// payload, try/catch around every ingest, counters in Diagnostics, and a
// silent no-op (with a counter) whenever a surface is absent. Mods default
// OFF; nothing here runs a mod the user did not enable.

static NSMutableDictionary *CDUsers, *CDGuilds, *CDChannels, *CDMembers;
static NSMutableDictionary *CDMessages, *CDPresences, *CDVoiceStates;
static NSMutableDictionary *CDTyping, *CDReactions, *CDNickToUser;
static NSMutableArray *CDMessageLogEntries, *CDRelationshipsList;
static NSDictionary *CDMeUser;
static NSString *CDCurrentChannel;
static NSMutableURLRequest *CDAPITemplate; // in-memory only, headers unread
static NSMutableArray *CDEventListeners;   // {name, owner, block}
static NSMutableArray *CDMessageHooks;     // {owner, send, receive}
static NSMutableDictionary *CDCommands;    // name -> {owner, desc, block}
static NSMutableDictionary *CDImageCache;
static NSMutableSet *CDMutedGuilds, *CDIgnoredUsers;
static NSDate *CDLastTypingBlock;
static NSMutableDictionary *CDPresenceSent;
// Beta 10 rewrite-engine state (all local, default-off mods only).
static NSMutableSet *CDHiddenMediaIDs, *CDPronounPending, *CDDearrowPending;
static NSMutableDictionary *CDPronouns, *CDDearrowTitles, *CDLastToastAt;
static NSMutableArray *CDRecentReactors, *CDFolders;
static NSMutableSet *CDReadyGuildIDs;
static BOOL CDReadySeen;
static NSString *CDCustomStatus, *CDLastSendChannel;
static NSDictionary *CDLastPresenceActivity;
static NSDate *CDLastSendAt, *CDCallStartedAt;
static NSTimer *CDCallTimer;
static BOOL CDTransformMessage(NSMutableDictionary *message,
                               NSMutableSet *fired);
static void CDTransformGuild(NSMutableDictionary *guild, NSMutableSet *fired);
static void CDTransformChannel(NSMutableDictionary *channel,
                               NSMutableSet *fired);
static void CDTransformRole(NSMutableDictionary *role, NSMutableSet *fired);
static void CDTransformProfile(NSMutableDictionary *profile,
                               NSMutableSet *fired);
static BOOL CDServerHidden(NSDictionary *guild);
static void CDRegisterCordzCommands(void);
static void CDLoadingQuote(void);
static void CDNoteRecentChannel(NSString *channelID);
static NSString *CDHandleSplit(NSString *content, NSString *channelID);
static BOOL CDIsGifURL(NSString *content);
static void CDRecordSend(NSString *channelID);
static void CDGatewaySideEffects(NSString *type, NSDictionary *data,
                                 BOOL guildWasKnown);
static BOOL CDSendMergedPresence(void);
static NSString *CDGearTextExtra(NSString *modID);
static void CDBumpFired(NSSet *fired);
static id CDDeepCopyJSON(id value);
static BOOL CDAnyModOn(NSArray *modIDs);
static void CDStoreUserSettings(NSDictionary *settings);
extern void CDModsUIRefreshOverlays(void);
extern void CDModsUIPickAttachmentForMessage(NSDictionary *message);

BOOL CDModOn(NSString *modID) {
  return !CDFeaturesSafeMode() && [CDSettings.shared modEnabled:modID];
}
void CDModBump(NSString *modID) {
  [CDSettings.shared bumpCounter:[modID stringByAppendingString:@".fired"]];
}
void CDModLog(NSString *line) { NSLog(@"[Cordz] %@", line); }

static void CDEnsureStores(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    CDUsers = [NSMutableDictionary dictionary];
    CDGuilds = [NSMutableDictionary dictionary];
    CDChannels = [NSMutableDictionary dictionary];
    CDMembers = [NSMutableDictionary dictionary];
    CDMessages = [NSMutableDictionary dictionary];
    CDPresences = [NSMutableDictionary dictionary];
    CDVoiceStates = [NSMutableDictionary dictionary];
    CDTyping = [NSMutableDictionary dictionary];
    CDReactions = [NSMutableDictionary dictionary];
    CDNickToUser = [NSMutableDictionary dictionary];
    CDMessageLogEntries = [NSMutableArray array];
    CDRelationshipsList = [NSMutableArray array];
    CDEventListeners = [NSMutableArray array];
    CDMessageHooks = [NSMutableArray array];
    CDCommands = [NSMutableDictionary dictionary];
    CDImageCache = [NSMutableDictionary dictionary];
    CDMutedGuilds = [NSMutableSet set];
    CDIgnoredUsers = [NSMutableSet set];
    CDPresenceSent = [NSMutableDictionary dictionary];
  });
}
NSMutableDictionary *CDStoreUsers(void) { CDEnsureStores(); return CDUsers; }
NSMutableDictionary *CDStoreGuilds(void) { CDEnsureStores(); return CDGuilds; }
NSMutableDictionary *CDStoreChannels(void) { CDEnsureStores(); return CDChannels; }
NSMutableDictionary *CDStoreMembers(void) { CDEnsureStores(); return CDMembers; }
NSMutableDictionary *CDStoreMessages(void) { CDEnsureStores(); return CDMessages; }
NSMutableDictionary *CDStorePresences(void) { CDEnsureStores(); return CDPresences; }
NSMutableDictionary *CDStoreVoiceStates(void) { CDEnsureStores(); return CDVoiceStates; }
NSMutableDictionary *CDStoreTyping(void) { CDEnsureStores(); return CDTyping; }
NSMutableDictionary *CDStoreReactions(void) { CDEnsureStores(); return CDReactions; }
NSMutableArray *CDStoreMessageLog(void) { CDEnsureStores(); return CDMessageLogEntries; }

UIWindow *CDModKeyWindow(void) {
  for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
    if ([scene isKindOfClass:UIWindowScene.class] &&
        scene.activationState == UISceneActivationStateForegroundActive) {
      for (UIWindow *window in ((UIWindowScene *)scene).windows)
        if (!window.hidden && window.windowLevel == UIWindowLevelNormal)
          return window;
    }
  }
  return nil;
}
UIViewController *CDModTopViewController(void) {
  UIViewController *vc = CDModKeyWindow().rootViewController;
  while (vc.presentedViewController) vc = vc.presentedViewController;
  return vc;
}
void CDModWalkViews(UIView *view, NSInteger depth, void (^block)(UIView *)) {
  if (!view || depth > 16) return;
  block(view);
  for (UIView *sub in view.subviews) CDModWalkViews(sub, depth + 1, block);
}

static const void *CDAssocKey = &CDAssocKey;
id CDAssociated(UIView *view, NSString *key) {
  NSDictionary *dict = objc_getAssociatedObject(view, CDAssocKey);
  return dict[key];
}
void CDSetAssociated(UIView *view, NSString *key, id value) {
  NSMutableDictionary *dict =
      [objc_getAssociatedObject(view, CDAssocKey) mutableCopy]
          ?: [NSMutableDictionary dictionary];
  if (value) dict[key] = value; else [dict removeObjectForKey:key];
  objc_setAssociatedObject(view, CDAssocKey, dict,
                           OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

NSString *CDCDNURL(NSString *path) {
  return [@"https://cdn.discordapp.com" stringByAppendingString:path];
}
NSDate *CDDateFromSnowflake(NSString *snowflake) {
  long long value = snowflake.longLongValue;
  if (value <= 0) return nil;
  long long ms = (value >> 22) + 1420070400000LL;
  return [NSDate dateWithTimeIntervalSince1970:ms / 1000.0];
}
NSString *CDRelativeTime(NSDate *date) {
  NSTimeInterval delta = -date.timeIntervalSinceNow;
  if (delta < 60) return @"just now";
  if (delta < 3600) return [NSString stringWithFormat:@"%dm ago", (int)(delta / 60)];
  if (delta < 86400) return [NSString stringWithFormat:@"%dh ago", (int)(delta / 3600)];
  return [NSString stringWithFormat:@"%dd ago", (int)(delta / 86400)];
}

// ------------------------------------------------------------------- cache

void CDCacheStoreUser(NSDictionary *user) {
  CDEnsureStores();
  if (![user isKindOfClass:NSDictionary.class]) return;
  NSString *uid = user[@"id"];
  if (![uid isKindOfClass:NSString.class]) return;
  NSMutableDictionary *merged = [CDUsers[uid] mutableCopy]
      ?: [NSMutableDictionary dictionary];
  [merged addEntriesFromDictionary:user];
  CDUsers[uid] = merged;
  if ([user[@"username"] isKindOfClass:NSString.class])
    CDNickToUser[[user[@"username"] lowercaseString]] = uid;
  if (CDUsers.count > 4000) [CDUsers removeAllObjects];
}
void CDCacheStoreGuild(NSDictionary *guild) {
  CDEnsureStores();
  if (![guild isKindOfClass:NSDictionary.class]) return;
  NSString *gid = guild[@"id"];
  if (![gid isKindOfClass:NSString.class]) return;
  NSMutableDictionary *merged = [CDGuilds[gid] mutableCopy]
      ?: [NSMutableDictionary dictionary];
  [merged addEntriesFromDictionary:guild];
  CDGuilds[gid] = merged;
  for (NSDictionary *channel in guild[@"channels"] ?: @[])
    if ([channel isKindOfClass:NSDictionary.class] && channel[@"id"]) {
      NSMutableDictionary *copy = [channel mutableCopy];
      copy[@"guild_id"] = gid;
      CDCacheStoreChannel(copy);
    }
  for (NSDictionary *member in guild[@"members"] ?: @[]) {
    if (![member isKindOfClass:NSDictionary.class]) continue;
    CDCacheStoreUser(member[@"user"]);
    NSString *uid = member[@"user"][@"id"];
    if (uid) {
      CDMembers[[NSString stringWithFormat:@"%@:%@", gid, uid]] = member;
      if ([member[@"nick"] isKindOfClass:NSString.class])
        CDNickToUser[[member[@"nick"] lowercaseString]] = uid;
    }
  }
  for (NSDictionary *presence in guild[@"presences"] ?: @[])
    if ([presence isKindOfClass:NSDictionary.class] && presence[@"user"][@"id"])
      CDPresences[presence[@"user"][@"id"]] = presence;
  for (NSDictionary *voice in guild[@"voice_states"] ?: @[])
    if ([voice isKindOfClass:NSDictionary.class] && voice[@"user_id"])
      CDVoiceStates[voice[@"user_id"]] = voice;
}
void CDCacheStoreChannel(NSDictionary *channel) {
  CDEnsureStores();
  if (![channel isKindOfClass:NSDictionary.class] || !channel[@"id"]) return;
  NSMutableDictionary *merged = [CDChannels[channel[@"id"]] mutableCopy]
      ?: [NSMutableDictionary dictionary];
  [merged addEntriesFromDictionary:channel];
  CDChannels[channel[@"id"]] = merged;
  for (NSDictionary *recipient in channel[@"recipients"] ?: @[])
    CDCacheStoreUser(recipient);
}
void CDCacheStoreMessage(NSDictionary *message) {
  CDEnsureStores();
  if (![message isKindOfClass:NSDictionary.class] || !message[@"id"]) return;
  NSString *channelID = message[@"channel_id"] ?: @"";
  CDMessages[[NSString stringWithFormat:@"%@:%@", channelID, message[@"id"]]] =
      message;
  if (CDMessages.count > 3000) [CDMessages removeAllObjects];
  CDCacheStoreUser(message[@"author"]);
  for (NSDictionary *mention in message[@"mentions"] ?: @[])
    CDCacheStoreUser(mention);
  if ([message[@"referenced_message"] isKindOfClass:NSDictionary.class])
    CDCacheStoreMessage(message[@"referenced_message"]);
}

NSDictionary *CDCacheMe(void) { CDEnsureStores(); return CDMeUser; }
NSDictionary *CDCacheUser(NSString *userID) {
  CDEnsureStores(); return userID ? CDUsers[userID] : nil;
}
NSDictionary *CDCacheGuild(NSString *guildID) {
  CDEnsureStores(); return guildID ? CDGuilds[guildID] : nil;
}
NSArray<NSDictionary *> *CDCacheGuilds(void) {
  CDEnsureStores(); return CDGuilds.allValues;
}
NSString *CDCacheChannelGuild(NSString *channelID) {
  CDEnsureStores(); return CDChannels[channelID][@"guild_id"];
}
NSDictionary *CDCacheMember(NSString *guildID, NSString *userID) {
  CDEnsureStores();
  if (!guildID || !userID) return nil;
  return CDMembers[[NSString stringWithFormat:@"%@:%@", guildID, userID]];
}
NSDictionary *CDCacheMessage(NSString *channelID, NSString *messageID) {
  CDEnsureStores();
  if (!messageID) return nil;
  NSDictionary *hit = CDMessages[[NSString stringWithFormat:@"%@:%@",
                                     channelID ?: @"", messageID]];
  if (hit) return hit;
  for (NSString *key in CDMessages)
    if ([key hasSuffix:[@":" stringByAppendingString:messageID]])
      return CDMessages[key];
  return nil;
}
NSDictionary *CDCacheChannel(NSString *channelID) {
  CDEnsureStores(); return channelID ? CDChannels[channelID] : nil;
}
NSArray<NSDictionary *> *CDCacheRelationships(void) {
  CDEnsureStores(); return [CDRelationshipsList copy];
}
NSDictionary *CDCachePresence(NSString *userID) {
  CDEnsureStores(); return userID ? CDPresences[userID] : nil;
}
BOOL CDCacheIsMuted(NSString *guildID, NSString *channelID) {
  CDEnsureStores();
  return (guildID && [CDMutedGuilds containsObject:guildID]) ||
         (channelID && [CDMutedGuilds containsObject:channelID]);
}
BOOL CDCacheIsIgnored(NSString *userID) {
  CDEnsureStores(); return userID && [CDIgnoredUsers containsObject:userID];
}
NSString *CDCacheCurrentChannelID(void) { return CDCurrentChannel; }
NSString *CDUsernameForID(NSString *userID) {
  return CDCacheUser(userID)[@"username"];
}
NSString *CDUserIDForUsername(NSString *username) {
  CDEnsureStores();
  return username ? CDNickToUser[username.lowercaseString] : nil;
}
UIColor *CDRoleColorForUser(NSString *userID) {
  CDEnsureStores();
  for (NSString *key in CDMembers) {
    if (![key hasSuffix:[@":" stringByAppendingString:userID ?: @""]]) continue;
    NSDictionary *member = CDMembers[key];
    NSString *guildID = [key componentsSeparatedByString:@":"][0];
    NSDictionary *guild = CDGuilds[guildID];
    NSInteger bestPosition = -1;
    NSNumber *bestColor = nil;
    for (NSDictionary *role in guild[@"roles"] ?: @[]) {
      if (![member[@"roles"] containsObject:role[@"id"]]) continue;
      NSInteger position = [role[@"position"] integerValue];
      NSNumber *color = role[@"color"];
      if (color.integerValue != 0 && position > bestPosition) {
        bestPosition = position;
        bestColor = color;
      }
    }
    if (bestColor) {
      unsigned int value = bestColor.unsignedIntValue;
      return [UIColor colorWithRed:((value >> 16) & 0xff) / 255.0
                             green:((value >> 8) & 0xff) / 255.0
                              blue:(value & 0xff) / 255.0 alpha:1];
    }
  }
  return nil;
}
BOOL CDHasPermissionBits(NSString *guildID, NSString *userID,
                         unsigned long long bits) {
  NSDictionary *guild = CDCacheGuild(guildID);
  NSDictionary *member = CDCacheMember(guildID, userID);
  if (!guild || !member) return NO;
  if ([guild[@"owner_id"] isEqualToString:userID]) return YES;
  unsigned long long total = 0;
  for (NSDictionary *role in guild[@"roles"] ?: @[]) {
    if ([role[@"id"] isEqualToString:guildID] ||
        [member[@"roles"] containsObject:role[@"id"]])
      total |= strtoull([role[@"permissions"] UTF8String] ?: "0", NULL, 10);
  }
  if (total & 0x8ULL) return YES; // ADMINISTRATOR
  return (total & bits) == bits;
}

// ------------------------------------------------------------- event bridge

void CDAddEventListener(NSString *eventName,
                        void (^block)(NSDictionary *), NSString *ownerID) {
  CDEnsureStores();
  [CDEventListeners addObject:@{@"name" : eventName ?: @"",
                                 @"owner" : ownerID ?: @"",
                                 @"block" : [block copy]}];
}
void CDRemoveEventListeners(NSString *ownerID) {
  CDEnsureStores();
  [CDEventListeners removeObjectsAtIndexes:
      [CDEventListeners indexesOfObjectsPassingTest:
          ^BOOL(NSDictionary *entry, NSUInteger idx, BOOL *stop) {
            return [entry[@"owner"] isEqualToString:ownerID];
          }]];
}
void CDDispatchLocalEvent(NSString *eventName, NSDictionary *data) {
  CDEnsureStores();
  NSDictionary *event = @{@"type" : eventName ?: @"", @"data" : data ?: @{}};
  for (NSDictionary *entry in [CDEventListeners copy]) {
    if ([entry[@"name"] isEqualToString:eventName] ||
        [entry[@"name"] isEqualToString:@"Gateway"] ||
        [entry[@"name"] isEqualToString:@"*"]) {
      void (^block)(NSDictionary *) = entry[@"block"];
      dispatch_async(dispatch_get_main_queue(), ^{
        @try { block(event); }
        @catch (NSException *e) {
          CDModLog([NSString stringWithFormat:@"event listener failed: %@",
                      e.reason]);
        }
      });
    }
  }
}
void CDAddMessageHook(NSString *ownerID,
                      NSString *(^sendHook)(NSString *, NSString *),
                      void (^receiveHook)(NSDictionary *, NSString *)) {
  CDEnsureStores();
  NSMutableDictionary *entry = [NSMutableDictionary dictionary];
  entry[@"owner"] = ownerID ?: @"";
  if (sendHook) entry[@"send"] = [sendHook copy];
  if (receiveHook) entry[@"receive"] = [receiveHook copy];
  [CDMessageHooks addObject:entry];
}
void CDRemoveMessageHooks(NSString *ownerID) {
  CDEnsureStores();
  [CDMessageHooks removeObjectsAtIndexes:
      [CDMessageHooks indexesOfObjectsPassingTest:
          ^BOOL(NSDictionary *entry, NSUInteger idx, BOOL *stop) {
            return [entry[@"owner"] isEqualToString:ownerID];
          }]];
}
void CDRegisterCommand(NSString *ownerID, NSString *name, NSString *description,
                       void (^execute)(NSString *)) {
  CDEnsureStores();
  CDCommands[name.lowercaseString] = @{@"owner" : ownerID ?: @"",
                                        @"description" : description ?: @"",
                                        @"block" : [execute copy]};
}
void CDUnregisterCommands(NSString *ownerID) {
  CDEnsureStores();
  for (NSString *name in [CDCommands.allKeys copy])
    if ([CDCommands[name][@"owner"] isEqualToString:ownerID])
      [CDCommands removeObjectForKey:name];
}
NSArray<NSString *> *CDRegisteredCommandNames(void) {
  CDEnsureStores(); return CDCommands.allKeys;
}

// --------------------------------------------------------------- API access

static NSString *CDAPIOrigin(NSURL *url) {
  return [NSString stringWithFormat:@"%@://%@", url.scheme ?: @"https",
          url.host ?: @"discord.com"];
}

void CDDiscordAPIRequest(NSString *method, NSString *path,
                         NSDictionary *body,
                         void (^completion)(id, NSString *)) {
  CDEnsureStores();
  if (!CDAPITemplate) {
    [CDSettings.shared bumpCounter:@"api.noTemplate"];
    if (completion)
      completion(nil, @"Cordz has not seen a Discord API request yet; "
                      @"use Discord for a moment, then retry.");
    return;
  }
  NSMutableURLRequest *request = [CDAPITemplate mutableCopy];
  NSString *cleanPath = [path hasPrefix:@"/"] ? path
                                               : [@"/" stringByAppendingString:path];
  if (![cleanPath hasPrefix:@"/api/"])
    cleanPath = [@"/api/v10" stringByAppendingString:cleanPath];
  request.URL = [NSURL URLWithString:
      [CDAPIOrigin(CDAPITemplate.URL) stringByAppendingString:cleanPath]];
  request.HTTPMethod = method ?: @"GET";
  if (body) {
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body
                                                        options:0 error:nil];
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
  } else {
    request.HTTPBody = nil;
  }
  request.timeoutInterval = 20;
  [[[NSURLSession sharedSession]
      dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response,
                            NSError *error) {
          dispatch_async(dispatch_get_main_queue(), ^{
            if (error) {
              if (completion) completion(nil, error.localizedDescription);
              return;
            }
            id json = data.length
                ? [NSJSONSerialization JSONObjectWithData:data options:0
                                                    error:nil]
                : nil;
            NSInteger status = [(NSHTTPURLResponse *)response statusCode];
            if (status >= 400) {
              if (completion)
                completion(json, [NSString stringWithFormat:
                    @"Discord API answered %ld", (long)status]);
              return;
            }
            if (completion) completion(json, nil);
          });
        }] resume];
  [CDSettings.shared bumpCounter:@"api.requests"];
}

void CDNetRequest(NSString *method, NSString *url,
                  NSDictionary *headers, NSString *body,
                  void (^completion)(NSString *, NSInteger, id, NSString *)) {
  NSURL *target = [NSURL URLWithString:url ?: @""];
  if (!target) {
    if (completion) completion(nil, 0, nil, @"bad URL");
    return;
  }
  NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:target];
  request.HTTPMethod = method ?: @"GET";
  request.timeoutInterval = 20;
  for (NSString *key in headers ?: @{})
    [request setValue:[headers[key] description] forHTTPHeaderField:key];
  if (body) request.HTTPBody = [body dataUsingEncoding:NSUTF8StringEncoding];
  [[[NSURLSession sharedSession]
      dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response,
                            NSError *error) {
          dispatch_async(dispatch_get_main_queue(), ^{
            NSString *text = data
                ? [[NSString alloc] initWithData:data
                                        encoding:NSUTF8StringEncoding]
                : nil;
            id json = data.length
                ? [NSJSONSerialization JSONObjectWithData:data options:0
                                                    error:nil]
                : nil;
            if (completion)
              completion(text, [(NSHTTPURLResponse *)response statusCode],
                         json, error.localizedDescription);
          });
        }] resume];
}

UIImage *CDCachedImage(NSString *url, void (^loaded)(UIImage *)) {
  CDEnsureStores();
  if (!url.length) return nil;
  UIImage *hit = CDImageCache[url];
  if (hit) return hit;
  // Binary fetch; CDNetRequest is text-shaped, so a direct data task here.
  [[[NSURLSession sharedSession]
      dataTaskWithURL:[NSURL URLWithString:url]
      completionHandler:^(NSData *data, NSURLResponse *response,
                          NSError *error) {
        if (!data || error) return;
        UIImage *image = [UIImage imageWithData:data];
        if (!image) return;
        dispatch_async(dispatch_get_main_queue(), ^{
          if (CDImageCache.count > 300) [CDImageCache removeAllObjects];
          CDImageCache[url] = image;
          if (loaded) loaded(image);
          CDModsApply();
        });
      }] resume];
  return nil;
}

// ------------------------------------------------------------------ gateway

static NSURLSessionWebSocketTask *CDGatewayTask;
void CDModsCaptureGatewayTask(NSURLSessionWebSocketTask *task) {
  CDGatewayTask = task;
}
BOOL CDGatewaySendPayload(NSDictionary *payload) {
  if (!CDGatewayTask) {
    [CDSettings.shared bumpCounter:@"gateway.noSocket"];
    return NO;
  }
  NSData *data = [NSJSONSerialization dataWithJSONObject:payload
                                                  options:0 error:nil];
  if (!data) return NO;
  NSString *text = [[NSString alloc] initWithData:data
                                         encoding:NSUTF8StringEncoding];
  [CDGatewayTask sendMessage:
      [[NSURLSessionWebSocketMessage alloc] initWithString:text]
           completionHandler:^(NSError *error) {
             if (error)
               CDModLog([NSString stringWithFormat:@"gateway send failed: %@",
                           error.localizedDescription]);
           }];
  [CDSettings.shared bumpCounter:@"gateway.sent"];
  return YES;
}

static void CDIngestDispatch(NSString *type, NSDictionary *data) {
  CDEnsureStores();
  if (![data isKindOfClass:NSDictionary.class]) data = @{};
  @try {
    if ([type isEqualToString:@"READY"]) {
      if ([data[@"user"] isKindOfClass:NSDictionary.class]) {
        CDMeUser = data[@"user"];
        CDCacheStoreUser(CDMeUser);
      }
      for (NSDictionary *guild in data[@"guilds"] ?: @[])
        CDCacheStoreGuild(guild);
      for (NSDictionary *rel in data[@"relationships"] ?: @[])
        if ([rel isKindOfClass:NSDictionary.class]) {
          [CDRelationshipsList addObject:rel];
          CDCacheStoreUser(rel[@"user"]);
          if ([rel[@"type"] integerValue] == 2 && rel[@"user"][@"id"])
            [CDIgnoredUsers addObject:rel[@"user"][@"id"]];
        }
      for (NSDictionary *channel in data[@"private_channels"] ?: @[])
        CDCacheStoreChannel(channel);
      if (!CDReadyGuildIDs) CDReadyGuildIDs = [NSMutableSet set];
      [CDReadyGuildIDs removeAllObjects];
      for (NSDictionary *guild in data[@"guilds"] ?: @[])
        if ([guild[@"id"] isKindOfClass:NSString.class])
          [CDReadyGuildIDs addObject:guild[@"id"]];
      CDReadySeen = YES;
      CDStoreUserSettings(data[@"user_settings"]);
      for (NSDictionary *presence in data[@"presences"] ?: @[])
        if ([presence isKindOfClass:NSDictionary.class] &&
            presence[@"user"][@"id"])
          CDPresences[presence[@"user"][@"id"]] = presence;
    } else if ([type isEqualToString:@"GUILD_CREATE"] ||
               [type isEqualToString:@"GUILD_UPDATE"]) {
      CDCacheStoreGuild(data);
    } else if ([type isEqualToString:@"GUILD_DELETE"]) {
      if (data[@"id"] && !data[@"unavailable"]) {
        [CDGuilds removeObjectForKey:data[@"id"]];
        if (CDModOn(@"relationship-notifier")) {
          CDShowToast(@"You were removed from a server, or it was deleted.");
          CDModBump(@"relationship-notifier");
        }
      }
    } else if ([type isEqualToString:@"CHANNEL_CREATE"] ||
               [type isEqualToString:@"CHANNEL_UPDATE"]) {
      CDCacheStoreChannel(data);
    } else if ([type isEqualToString:@"CHANNEL_DELETE"]) {
      if (data[@"id"]) [CDChannels removeObjectForKey:data[@"id"]];
    } else if ([type isEqualToString:@"MESSAGE_CREATE"] ||
               [type isEqualToString:@"MESSAGE_UPDATE"]) {
      NSDictionary *before = CDCacheMessage(data[@"channel_id"], data[@"id"]);
      CDCacheStoreMessage(data);
      if ([type isEqualToString:@"MESSAGE_UPDATE"] && before &&
          CDModOn(@"message-logger") &&
          ![before[@"content"] isEqualToString:data[@"content"] ?: @""]) {
        [CDMessageLogEntries insertObject:
            @{@"kind" : @"edited", @"before" : before[@"content"] ?: @"",
              @"after" : data[@"content"] ?: @"",
              @"author" : data[@"author"][@"username"] ?: @"unknown",
              @"channel" : data[@"channel_id"] ?: @"",
              @"at" : NSDate.date} atIndex:0];
        if (CDMessageLogEntries.count > 200)
          [CDMessageLogEntries removeLastObject];
        CDModBump(@"message-logger");
      }
      for (NSDictionary *hook in [CDMessageHooks copy]) {
        void (^receive)(NSDictionary *, NSString *) = hook[@"receive"];
        if (receive) {
          dispatch_async(dispatch_get_main_queue(), ^{
            @try { receive(data, data[@"channel_id"]); }
            @catch (NSException *e) { CDModLog(e.reason ?: @"hook failed"); }
          });
        }
      }
    } else if ([type isEqualToString:@"MESSAGE_DELETE"]) {
      NSDictionary *before = CDCacheMessage(data[@"channel_id"], data[@"id"]);
      if (before && CDModOn(@"message-logger")) {
        [CDMessageLogEntries insertObject:
            @{@"kind" : @"deleted", @"before" : before[@"content"] ?: @"",
              @"after" : @"",
              @"author" : before[@"author"][@"username"] ?: @"unknown",
              @"channel" : data[@"channel_id"] ?: @"",
              @"at" : NSDate.date} atIndex:0];
        if (CDMessageLogEntries.count > 200)
          [CDMessageLogEntries removeLastObject];
        CDModBump(@"message-logger");
      }
    } else if ([type isEqualToString:@"TYPING_START"]) {
      NSString *channelID = data[@"channel_id"];
      NSString *userID = data[@"user_id"];
      if (channelID && userID) {
        NSMutableDictionary *typing = CDTyping[channelID]
            ?: [NSMutableDictionary dictionary];
        typing[userID] = NSDate.date;
        CDTyping[channelID] = typing;
        CDCacheStoreUser(data[@"member"][@"user"]);
      }
    } else if ([type isEqualToString:@"PRESENCE_UPDATE"]) {
      if (data[@"user"][@"id"]) {
        CDPresences[data[@"user"][@"id"]] = data;
        CDCacheStoreUser(data[@"user"]);
      }
    } else if ([type isEqualToString:@"VOICE_STATE_UPDATE"]) {
      if (data[@"user_id"]) {
        if (data[@"channel_id"] == NSNull.null || !data[@"channel_id"])
          [CDVoiceStates removeObjectForKey:data[@"user_id"]];
        else
          CDVoiceStates[data[@"user_id"]] = data;
      }
    } else if ([type isEqualToString:@"MESSAGE_REACTION_ADD"] ||
               [type isEqualToString:@"MESSAGE_REACTION_REMOVE"]) {
      NSString *key = [NSString stringWithFormat:@"%@:%@:%@",
          data[@"channel_id"] ?: @"", data[@"message_id"] ?: @"",
          data[@"emoji"][@"name"] ?: @""];
      NSMutableArray *users = [CDReactions[key] mutableCopy]
          ?: [NSMutableArray array];
      if ([type hasSuffix:@"ADD"]) {
        if (data[@"user_id"] && ![users containsObject:data[@"user_id"]])
          [users addObject:data[@"user_id"]];
      } else {
        [users removeObject:data[@"user_id"] ?: @""];
      }
      CDReactions[key] = users;
    } else if ([type isEqualToString:@"RELATIONSHIP_REMOVE"]) {
      CDCacheStoreUser(data[@"user"]);
      if (CDModOn(@"relationship-notifier")) {
        CDShowToast([NSString stringWithFormat:@"%@ removed you.",
                     data[@"user"][@"username"] ?: @"Someone"]);
        CDModBump(@"relationship-notifier");
      }
      [CDRelationshipsList removeObjectsAtIndexes:
          [CDRelationshipsList indexesOfObjectsPassingTest:
              ^BOOL(NSDictionary *rel, NSUInteger idx, BOOL *stop) {
                return [rel[@"user"][@"id"] isEqualToString:data[@"id"]];
              }]];
    } else if ([type isEqualToString:@"RELATIONSHIP_ADD"] ||
               [type isEqualToString:@"RELATIONSHIP_UPDATE"]) {
      CDCacheStoreUser(data[@"user"]);
    } else if ([type isEqualToString:@"GUILD_MEMBER_ADD"] ||
               [type isEqualToString:@"GUILD_MEMBER_UPDATE"]) {
      CDCacheStoreUser(data[@"user"]);
      if (data[@"guild_id"] && data[@"user"][@"id"])
        CDMembers[[NSString stringWithFormat:@"%@:%@", data[@"guild_id"],
                     data[@"user"][@"id"]]] = data;
    } else if ([type isEqualToString:@"READY_SUPPLEMENTAL"]) {
      for (NSDictionary *presence in data[@"merged_presences"][@"friends"]
               ?: @[])
        if ([presence isKindOfClass:NSDictionary.class] &&
            presence[@"user"][@"id"])
          CDPresences[presence[@"user"][@"id"]] = presence;
      for (NSArray *guildPresences in
           data[@"merged_presences"][@"guilds"] ?: @[])
        for (NSDictionary *presence in guildPresences ?: @[])
          if ([presence isKindOfClass:NSDictionary.class] &&
              presence[@"user"][@"id"])
            CDPresences[presence[@"user"][@"id"]] = presence;
      for (NSArray *guildVoices in data[@"merged_voice_states"] ?: @[])
        for (NSDictionary *voice in guildVoices ?: @[])
          if ([voice isKindOfClass:NSDictionary.class] && voice[@"user_id"] &&
              voice[@"channel_id"] != NSNull.null)
            CDVoiceStates[voice[@"user_id"]] = voice;
    } else if ([type isEqualToString:@"GUILD_MEMBERS_CHUNK"]) {
      for (NSDictionary *member in data[@"members"] ?: @[]) {
        if (![member isKindOfClass:NSDictionary.class]) continue;
        CDCacheStoreUser(member[@"user"]);
        if (data[@"guild_id"] && member[@"user"][@"id"])
          CDMembers[[NSString stringWithFormat:@"%@:%@", data[@"guild_id"],
                       member[@"user"][@"id"]]] = member;
      }
      for (NSDictionary *presence in data[@"presences"] ?: @[])
        if ([presence isKindOfClass:NSDictionary.class] &&
            presence[@"user"][@"id"])
          CDPresences[presence[@"user"][@"id"]] = presence;
    } else if ([type isEqualToString:@"USER_SETTINGS_UPDATE"]) {
      CDStoreUserSettings(data);
    } else if ([type isEqualToString:@"USER_UPDATE"]) {
      CDMeUser = data;
      CDCacheStoreUser(data);
    }
  } @catch (NSException *e) {
    CDModLog([NSString stringWithFormat:@"dispatch ingest %@ failed: %@",
                type, e.reason]);
  }
  CDDispatchLocalEvent(type, data);
  CDDispatchLocalEvent(@"Gateway", @{@"type" : type, @"data" : data});
}

void CDModsObserveGatewayReceive(NSString *text) {
  // Kept for compatibility; the network layer now calls the rewrite
  // entry point, which ingests the original dispatch itself.
  (void)CDModsRewriteGatewayReceive(text);
}

// --------------------------------------------------------- outgoing + network

static NSString *CDSpotifyShare(NSString *content) {
  // SpotifyShareCommands: /track /album /artist expand from Now Playing.
  if (!CDModOn(@"spotify-share-commands")) return content;
  NSString *lower = content.lowercaseString;
  if (!([lower isEqualToString:@"/track"] || [lower isEqualToString:@"/album"] ||
        [lower isEqualToString:@"/artist"]))
    return content;
  NSString *info = CDNowPlayingText();
  if (!info.length) return content;
  CDModBump(@"spotify-share-commands");
  return info;
}

NSString *CDModsTransformOutgoing(NSString *content, NSString *channelID) {
  CDEnsureStores();
  NSString *result = CDSpotifyShare(content);
  // Registered commands (astral plugins): exact /name [args] executes and
  // the command message itself is replaced by a zero-width space so Discord
  // still accepts the send; plugins reply via their own API calls/toasts.
  if ([result hasPrefix:@"/"]) {
    NSString *name =
        ((NSString *)[[result substringFromIndex:1]
            componentsSeparatedByString:@" "][0])
            .lowercaseString;
    NSDictionary *command = CDCommands[name];
    if (command) {
      NSString *args = result.length > name.length + 1
          ? [result substringFromIndex:name.length + 2] : @"";
      void (^execute)(NSString *) = command[@"block"];
      dispatch_async(dispatch_get_main_queue(), ^{
        @try { execute(args); }
        @catch (NSException *e) { CDModLog(e.reason ?: @"command failed"); }
      });
      [CDSettings.shared bumpCounter:@"astral.commands"];
      return @"\u200b";
    }
  }
  for (NSDictionary *hook in [CDMessageHooks copy]) {
    NSString *(^send)(NSString *, NSString *) = hook[@"send"];
    if (!send) continue;
    @try {
      NSString *next = send(result, channelID);
      if ([next isKindOfClass:NSString.class]) result = next;
    } @catch (NSException *e) {
      CDModLog([NSString stringWithFormat:@"send hook failed: %@", e.reason]);
    }
  }
  // GifPaste (partial, honest): a lone GIF link goes back to the composer
  // for Discord's own paste flow instead of sending as a bare link.
  if (CDModOn(@"gif-paste") && CDIsGifURL(result)) {
    CDComposerSetText(result);
    CDShowToast(@"GIF link kept in the composer; paste it to attach.");
    CDModBump(@"gif-paste");
    return @"\u200b";
  }
  if (CDModOn(@"split-large-messages") && result.length > 2000) {
    NSString *first = CDHandleSplit(result, channelID);
    if (first) {
      CDRecordSend(channelID);
      return first;
    }
  }
  if (![result isEqualToString:@"\u200b"]) CDRecordSend(channelID);
  return result;
}

static BOOL CDIsAnalyticsURL(NSString *url) {
  return [url containsString:@"/science"] ||
         [url containsString:@"sentry"] ||
         [url containsString:@"/analytics"] ||
         [url containsString:@"crash-report"] ||
         [url containsString:@"crashpad"] ||
         [url containsString:@"telemetry"] ||
         [url containsString:@"/metrics"] ||
         [url containsString:@"/track"];
}

NSURLRequest *CDModsRewriteRequest(NSURLRequest *request) {
  CDEnsureStores();
  NSString *url = request.URL.absoluteString ?: @"";
  NSString *method = request.HTTPMethod ?: @"GET";
  // Remember a Discord API request template (in memory only; headers are
  // never read, logged, or persisted) so mods/plugins can make API calls
  // in Discord's own traffic context.
  if (([url containsString:@"discord.com/api"] ||
       [url containsString:@"discordapp.com/api"]) &&
      [method isEqualToString:@"GET"]) {
    CDAPITemplate = [request mutableCopy];
  }
  if (CDModOn(@"no-track") && CDIsAnalyticsURL(url)) {
    NSMutableURLRequest *blocked = [request mutableCopy];
    blocked.URL = [NSURL URLWithString:
        @"https://discord.com/api/v10/cordz-no-track"];
    blocked.HTTPBody = nil;
    CDModBump(@"no-track");
    return blocked;
  }
  if (CDModOn(@"silent-typing") && [method isEqualToString:@"POST"] &&
      [url containsString:@"/typing"]) {
    NSMutableURLRequest *blocked = [request mutableCopy];
    blocked.URL = [NSURL URLWithString:
        @"https://discord.com/api/v10/cordz-silent-typing"];
    blocked.HTTPBody = nil;
    CDLastTypingBlock = NSDate.date;
    CDModBump(@"silent-typing");
    return blocked;
  }
  // Track the channel Discord is talking to (keep-current-channel, headers).
  NSRegularExpression *channelRegex = [NSRegularExpression
      regularExpressionWithPattern:@"/channels/(\\d+)" options:0 error:nil];
  NSTextCheckingResult *match = [channelRegex firstMatchInString:url options:0
      range:NSMakeRange(0, url.length)];
  if (match) {
    NSString *channelID = [url substringWithRange:[match rangeAtIndex:1]];
    if (![channelID isEqualToString:CDCurrentChannel]) {
      CDCurrentChannel = channelID;
      CDNoteRecentChannel(channelID);
      if (CDModOn(@"keep-current-channel"))
        [CDSettings.shared setString:channelID
                              forKey:@"cordz.mod.keep-current-channel.last"];
    }
  }
  return request;
}

void CDModsObserveResponse(NSURLRequest *request, NSData *data,
                           NSURLResponse *response, NSError *error,
                           NSTimeInterval startedAt) {
  CDEnsureStores();
  NSString *url = request.URL.absoluteString ?: @"";
  NSString *method = request.HTTPMethod ?: @"GET";
  if (CDModOn(@"message-latency") &&
      [method isEqualToString:@"POST"] && [url containsString:@"/messages"]) {
    NSTimeInterval took = NSDate.date.timeIntervalSince1970 - startedAt;
    if (took > 1.0) {
      CDShowToast([NSString stringWithFormat:@"Message took %.1fs to send.",
                     took]);
      CDModBump(@"message-latency");
    }
  }
  if (error || !data.length || data.length > 4 * 1024 * 1024) return;
  if (![url containsString:@"discord"]) return;
  @try {
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if ([url containsString:@"/users/@me"] &&
        [json isKindOfClass:NSDictionary.class] && json[@"id"] &&
        ![url containsString:@"/guilds"]) {
      CDMeUser = json;
      CDCacheStoreUser(json);
    }
    if ([url containsString:@"/users/@me/guilds"] &&
        [json isKindOfClass:NSArray.class]) {
      for (NSDictionary *guild in json) CDCacheStoreGuild(guild);
    }
    if ([url containsString:@"/users/@me/relationships"] &&
        [json isKindOfClass:NSArray.class]) {
      [CDRelationshipsList removeAllObjects];
      for (NSDictionary *rel in json)
        if ([rel isKindOfClass:NSDictionary.class]) {
          [CDRelationshipsList addObject:rel];
          CDCacheStoreUser(rel[@"user"]);
          if ([rel[@"type"] integerValue] == 2 && rel[@"user"][@"id"])
            [CDIgnoredUsers addObject:rel[@"user"][@"id"]];
        }
    }
    if ([url containsString:@"/messages"] &&
        [json isKindOfClass:NSArray.class]) {
      for (NSDictionary *message in json) CDCacheStoreMessage(message);
    }
    if ([url containsString:@"/messages"] &&
        [json isKindOfClass:NSDictionary.class] && json[@"id"]) {
      CDCacheStoreMessage(json);
      if ([method isEqualToString:@"POST"])
        CDIngestDispatch(@"MESSAGE_CREATE", json);
    }
    if ([method isEqualToString:@"DELETE"] &&
        [url containsString:@"/messages/"]) {
      NSString *messageID = url.lastPathComponent;
      NSDictionary *before = CDCacheMessage(nil, messageID);
      if (before) CDIngestDispatch(@"MESSAGE_DELETE",
          @{@"id" : messageID, @"channel_id" : before[@"channel_id"] ?: @""});
    }
    // NewGuildSettings: a join just succeeded; mute the new server.
    if (CDModOn(@"new-guild-settings") &&
        ([url containsString:@"/members/@me"] ||
         [url containsString:@"/invites/"]) &&
        [json isKindOfClass:NSDictionary.class] && json[@"guild"][@"id"]) {
      NSString *guildID = json[@"guild"][@"id"];
      CDDiscordAPIRequest(@"PATCH",
          [NSString stringWithFormat:@"/users/@me/guilds/%@/settings", guildID],
          @{@"muted" : @YES, @"suppress_everyone" : @YES,
            @"suppress_roles" : @YES},
          ^(id result, NSString *apiError) {
            if (!apiError) {
              CDShowToast(@"New server muted by Cordz.");
              CDModBump(@"new-guild-settings");
            }
          });
    }
    // UnsuppressEmbeds: own message came back with suppressed embeds.
    if (CDModOn(@"unsuppress-embeds") &&
        [json isKindOfClass:NSDictionary.class] && json[@"id"] &&
        ([json[@"flags"] integerValue] & 4) &&
        [json[@"author"][@"id"] isEqualToString:CDMeUser[@"id"]]) {
      CDDiscordAPIRequest(@"PATCH",
          [NSString stringWithFormat:@"/channels/%@/messages/%@",
              json[@"channel_id"], json[@"id"]],
          @{@"flags" : @([json[@"flags"] integerValue] & ~4)},
          ^(id result, NSString *apiError) {
            if (!apiError) CDModBump(@"unsuppress-embeds");
          });
    }
  } @catch (NSException *e) {
    CDModLog([NSString stringWithFormat:@"response ingest failed: %@", e.reason]);
  }
}

// ------------------------------------------------------------------ presence

static NSDictionary *CDParseRules(NSString *text) {
  NSMutableDictionary *rules = [NSMutableDictionary dictionary];
  for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
    NSRange eq = [line rangeOfString:@"="];
    if (eq.location == NSNotFound) continue;
    NSString *key = [[line substringToIndex:eq.location]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    rules[key.lowercaseString] = [[line substringFromIndex:eq.location + 1]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  }
  return rules;
}

static void CDSetPresence(NSString *name, NSString *state, NSString *details,
                          NSString *appID, NSString *modID) {
  NSMutableDictionary *activity = [NSMutableDictionary dictionary];
  activity[@"name"] = name ?: @"Cordz";
  activity[@"type"] = @0;
  if (state.length) activity[@"state"] = state;
  if (details.length) activity[@"details"] = details;
  if (appID.length) activity[@"application_id"] = appID;
  NSString *signature = [NSString stringWithFormat:@"%@|%@|%@", name, state,
                           details];
  if ([CDPresenceSent[modID] isEqualToString:signature]) return;
  CDLastPresenceActivity = [activity copy];
  if (CDSendMergedPresence()) {
    CDPresenceSent[modID] = signature;
    CDModBump(modID);
  }
}

static void CDPresenceTick(void) {
  if (CDModOn(@"custom-rpc")) {
    NSDictionary *rules = CDParseRules(
        [CDSettings.shared stringForKey:@"cordz.mod.custom-rpc.rules"]);
    CDSetPresence(rules[@"name"] ?: @"Cordz", rules[@"state"],
                  rules[@"details"], rules[@"app_id"], @"custom-rpc");
  }
  if (CDModOn(@"music-rich-presence")) {
    NSDictionary *rules = CDParseRules([CDSettings.shared
        stringForKey:@"cordz.mod.music-rich-presence.rules"]);
    NSString *user = rules[@"user"];
    NSString *key = rules[@"key"];
    if (user.length && key.length) {
      NSString *url = [NSString stringWithFormat:
          @"https://ws.audioscrobbler.com/2.0/?method=user.getrecenttracks"
          @"&user=%@&api_key=%@&format=json&limit=1", user, key];
      CDNetRequest(@"GET", url, nil, nil,
          ^(NSString *text, NSInteger status, id json, NSString *error) {
            NSDictionary *track = json[@"recenttracks"][@"track"];
            if ([track isKindOfClass:NSArray.class])
              track = [(NSArray *)track firstObject];
            if (![track isKindOfClass:NSDictionary.class]) return;
            BOOL playing = [track[@"@attr"][@"nowplaying"]
                               isEqualToString:@"true"];
            if (!playing) return;
            CDSetPresence(@"Last.fm", track[@"name"],
                [NSString stringWithFormat:@"by %@", track[@"artist"][@"#text"]
                    ?: @"unknown"], rules[@"app_id"], @"music-rich-presence");
          });
    }
  }
  if (CDModOn(@"spotify-controls")) {
    NSString *info = CDNowPlayingText();
    if (info.length) CDSetPresence(@"Spotify", info, nil, nil,
                                   @"spotify-controls");
  }
}

// ------------------------------------------------------------------- install

void CDModsRegisterCommandsEarly(void) {
  static BOOL registered;
  if (registered) return;
  registered = YES;
  CDEnsureStores();
  CDRegisterCordzCommands();
}

void CDModsInstall(void) {
  static BOOL installed;
  if (installed) return;
  installed = YES;
  CDEnsureStores();
  CDModsRegisterCommandsEarly();
  [[NSNotificationCenter defaultCenter]
      addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
                   queue:NSOperationQueue.mainQueue
              usingBlock:^(__unused NSNotification *note) {
    CDDispatchLocalEvent(@"AppForeground", @{});
    CDPresenceTick();
    CDLoadingQuote();
  }];
  [[NSNotificationCenter defaultCenter]
      addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil
                   queue:NSOperationQueue.mainQueue
              usingBlock:^(__unused NSNotification *note) {
    CDDispatchLocalEvent(@"AppBackground", @{});
  }];
  [NSTimer scheduledTimerWithTimeInterval:30 repeats:YES
                                    block:^(__unused NSTimer *timer) {
    CDPresenceTick();
  }];
  if (CDModOn(@"keep-current-channel")) {
    NSString *last = [CDSettings.shared
        stringForKey:@"cordz.mod.keep-current-channel.last"];
    if (last.length) {
      NSString *guildID = CDCacheChannelGuild(last) ?: @"@me";
      NSURL *deep = [NSURL URLWithString:[NSString stringWithFormat:
          @"discord://channels/%@/%@", guildID, last]];
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC),
                     dispatch_get_main_queue(), ^{
        if (deep) [UIApplication.sharedApplication openURL:deep
                                                   options:@{}
                                         completionHandler:nil];
        CDModBump(@"keep-current-channel");
      });
    }
  }
}

void CDModsApply(void) {
  UIWindow *window = CDModKeyWindow();
  if (window) CDModsScan(window);
}

void CDModsOnToggle(NSString *modID, BOOL on) {
  if (!on) CDRemoveOverlays(modID);
  CDModsApply();
}

NSString *CDModsDiagnostics(void) {
  CDEnsureStores();
  NSMutableString *out = [NSMutableString string];
  [out appendFormat:@"Cache: %lu users, %lu guilds, %lu channels, "
                    @"%lu messages, me=%@, channel=%@\n",
       (unsigned long)CDUsers.count, (unsigned long)CDGuilds.count,
       (unsigned long)CDChannels.count, (unsigned long)CDMessages.count,
       CDMeUser[@"username"] ?: @"unknown",
       CDCurrentChannel ?: @"unknown"];
  [out appendFormat:@"API template: %@  Gateway socket: %@\n",
       CDAPITemplate ? @"captured (in memory)" : @"not seen yet",
       CDGatewayTask ? @"captured" : @"not captured"];
  [out appendFormat:@"Event listeners: %lu  Message hooks: %lu  "
                    @"Commands: %@\n",
       (unsigned long)CDEventListeners.count,
       (unsigned long)CDMessageHooks.count,
       CDCommands.count ? [CDCommands.allKeys componentsJoinedByString:@", "]
                        : @"none"];
  [out appendFormat:@"Message log entries: %lu\n",
       (unsigned long)CDMessageLogEntries.count];
  NSDictionary *counters = CDSettings.shared.counters;
  [out appendFormat:@"Gateway data needed: %@  Rewrites: %@ response, "
                    @"%@ gateway  Hidden media: %lu  Custom status: %@\n",
       CDModsNeedsGatewayData() ? @"yes" : @"no",
       counters[@"rewrite.response"] ?: @0,
       counters[@"rewrite.gateway"] ?: @0,
       (unsigned long)CDHiddenMediaIDs.count,
       CDCustomStatus.length ? @"set" : @"none"];
  return out;
}

// --------------------------------------------------------------- gear viewer

NSString *CDModsGearText(NSString *modID) {
  CDEnsureStores();
  if ([modID isEqualToString:@"message-logger"]) {
    if (!CDMessageLogEntries.count)
      return @"No deleted or edited messages logged yet this session. "
             @"The log is local-only and clears when Discord restarts.";
    NSMutableString *out = [NSMutableString string];
    for (NSDictionary *entry in CDMessageLogEntries) {
      [out appendFormat:@"[%@] %@ (%@)\n%@\n",
           entry[@"kind"], entry[@"author"],
           CDRelativeTime(entry[@"at"]), entry[@"before"]];
      if ([entry[@"after"] length])
        [out appendFormat:@"-> %@\n", entry[@"after"]];
      [out appendString:@"\n"];
    }
    return out;
  }
  if ([modID isEqualToString:@"server-info"] ||
      [modID isEqualToString:@"member-count"]) {
    NSString *guildID = CDCacheChannelGuild(CDCurrentChannel);
    NSDictionary *guild = CDCacheGuild(guildID);
    if (!guild)
      return @"No server data cached yet. Open a server channel, use "
             @"Discord for a moment, then come back.";
    NSUInteger voice = 0;
    for (NSString *uid in CDVoiceStates)
      if ([CDVoiceStates[uid][@"guild_id"] isEqualToString:guildID]) voice++;
    return [NSString stringWithFormat:
        @"%@\nID: %@\nOwner: %@\nMembers: %@  Online: %@  In voice: %lu\n"
        @"Channels cached: %lu  Roles: %lu\nBoost tier: %@",
        guild[@"name"] ?: @"Server", guildID,
        CDUsernameForID(guild[@"owner_id"]) ?: guild[@"owner_id"] ?: @"?",
        guild[@"member_count"] ?: @"?", guild[@"presence_count"] ?: @"?",
        (unsigned long)voice,
        (unsigned long)[guild[@"channels"] count],
        (unsigned long)[guild[@"roles"] count],
        guild[@"premium_tier"] ?: @0];
  }
  if ([modID isEqualToString:@"permissions-viewer"]) {
    NSString *guildID = CDCacheChannelGuild(CDCurrentChannel);
    NSDictionary *member = CDCacheMember(guildID, CDMeUser[@"id"]);
    NSDictionary *guild = CDCacheGuild(guildID);
    if (!guild)
      return @"No server data cached yet. Open a server channel first.";
    NSMutableString *out = [NSMutableString stringWithFormat:
        @"Your roles in %@:\n", guild[@"name"] ?: @"this server"];
    unsigned long long total = 0;
    for (NSDictionary *role in guild[@"roles"] ?: @[]) {
      BOOL mine = [role[@"id"] isEqualToString:guildID] ||
                  [member[@"roles"] containsObject:role[@"id"]];
      if (!mine) continue;
      total |= strtoull([role[@"permissions"] UTF8String] ?: "0", NULL, 10);
      [out appendFormat:@"- %@ (%@)\n", role[@"name"], role[@"permissions"]];
    }
    [out appendFormat:@"\nCombined bitfield: %llu\nAdministrator: %@",
         total, (total & 0x8ULL) ? @"yes" : @"no"];
    return out;
  }
  if ([modID isEqualToString:@"show-hidden-channels"]) {
    NSString *guildID = CDCacheChannelGuild(CDCurrentChannel);
    NSDictionary *guild = CDCacheGuild(guildID);
    if (!guild) return @"No server data cached yet.";
    NSMutableString *out = [NSMutableString stringWithString:
        @"Channels in this server Cordz knows about (Discord limits what "
        @"clients can see, so this is partial):\n\n"];
    for (NSDictionary *channel in guild[@"channels"] ?: @[]) {
      BOOL hidden = NO;
      for (NSDictionary *overwrite in channel[@"permission_overwrites"] ?: @[])
        if ([overwrite[@"id"] isEqualToString:guildID] &&
            (strtoull([overwrite[@"deny"] UTF8String] ?: "0", NULL, 10) &
             0x400ULL))
          hidden = YES;
      [out appendFormat:@"%@ %@\n", hidden ? @"[hidden]" : @"[visible]",
           channel[@"name"] ?: channel[@"id"]];
    }
    return out;
  }
  if ([modID isEqualToString:@"implicit-relationships"] ||
      [modID isEqualToString:@"mutual-group-dms"] ||
      [modID isEqualToString:@"show-connections"]) {
    NSMutableString *out = [NSMutableString stringWithFormat:
        @"Friends/relationships cached: %lu\n\n",
        (unsigned long)CDRelationshipsList.count];
    for (NSDictionary *rel in CDRelationshipsList)
      [out appendFormat:@"- %@ (type %@)\n",
           rel[@"user"][@"username"] ?: rel[@"id"], rel[@"type"]];
    if ([modID isEqualToString:@"mutual-group-dms"]) {
      [out appendString:@"\nGroup DMs cached:\n"];
      for (NSString *cid in CDChannels)
        if ([CDChannels[cid][@"type"] integerValue] == 3)
          [out appendFormat:@"- %@ (%lu people)\n",
               CDChannels[cid][@"name"] ?: cid,
               (unsigned long)[CDChannels[cid][@"recipients"] count]];
    }
    return out;
  }
  NSString *extra = CDGearTextExtra(modID);
  if (extra) return extra;
  if ([modID isEqualToString:@"pin-dms"]) {
    NSString *pinned = [CDSettings.shared
        stringForKey:@"cordz.mod.pin-dms.rules"];
    return pinned.length ? pinned
        : @"Long-press a DM name in Discord to pin it, or list usernames "
          @"in the gear editor, one per line.";
  }
  return nil;
}

// ------------------------------------------------------------ composer/sheets

static UITextView *CDComposerTextView(void) {
  UIWindow *window = CDModKeyWindow();
  __block UITextView *found = nil;
  __block CGFloat bestY = 0;
  CDModWalkViews(window, 0, ^(UIView *view) {
    if ([view isKindOfClass:UITextView.class] && view.window &&
        !view.hidden && view.frame.size.height < 160) {
      CGFloat y = [view convertPoint:CGPointZero toView:nil].y;
      if (y > bestY) { bestY = y; found = (UITextView *)view; }
    }
  });
  return found;
}
NSString *CDComposerText(void) { return CDComposerTextView().text ?: @""; }
void CDComposerSetText(NSString *text) {
  UITextView *view = CDComposerTextView();
  if (view) {
    view.text = text;
    [[NSNotificationCenter defaultCenter]
        postNotificationName:UITextViewTextDidChangeNotification object:view];
  }
}
void CDComposerInsertText(NSString *text) {
  UITextView *view = CDComposerTextView();
  if (!view) return;
  NSString *current = view.text ?: @"";
  view.text = current.length
      ? [current stringByAppendingFormat:@" %@", text] : text;
  [[NSNotificationCenter defaultCenter]
      postNotificationName:UITextViewTextDidChangeNotification object:view];
  [view becomeFirstResponder];
}
void CDComposerFocus(void) { [CDComposerTextView() becomeFirstResponder]; }
void CDOpenChannel(NSString *channelID) {
  NSString *guildID = CDCacheChannelGuild(channelID) ?: @"@me";
  NSURL *deep = [NSURL URLWithString:[NSString stringWithFormat:
      @"discord://channels/%@/%@", guildID, channelID]];
  if (deep) [UIApplication.sharedApplication openURL:deep options:@{}
                                    completionHandler:nil];
}
void CDCopyToPasteboard(NSString *text) {
  UIPasteboard.generalPasteboard.string = text ?: @"";
}
void CDShowInfoSheet(NSString *title, NSString *body) {
  dispatch_async(dispatch_get_main_queue(), ^{
    UIViewController *top = CDModTopViewController();
    if (!top) return;
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:title message:body
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                                              style:UIAlertActionStyleDefault
                                            handler:nil]];
    [top presentViewController:alert animated:YES completion:nil];
  });
}
void CDShowActionSheet(NSString *title, NSArray<NSString *> *actions,
                       void (^picked)(NSInteger)) {
  dispatch_async(dispatch_get_main_queue(), ^{
    UIViewController *top = CDModTopViewController();
    if (!top) return;
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:title message:nil
                  preferredStyle:UIAlertControllerStyleActionSheet];
    NSInteger index = 0;
    for (NSString *action in actions) {
      NSInteger captured = index++;
      [alert addAction:[UIAlertAction actionWithTitle:action
          style:UIAlertActionStyleDefault
        handler:^(__unused UIAlertAction *a) { if (picked) picked(captured); }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    alert.popoverPresentationController.sourceView = top.view;
    alert.popoverPresentationController.sourceRect =
        CGRectMake(top.view.bounds.size.width / 2,
                   top.view.bounds.size.height / 2, 1, 1);
    [top presentViewController:alert animated:YES completion:nil];
  });
}

// ------------------------------------------------------------------ overlays

static NSMutableDictionary *CDOverlays; // modID -> [views]
static NSMutableDictionary *CDTapBlocks; // view pointer -> block

UIView *CDOverlayPill(UIView *host, NSString *modID, NSString *text,
                      NSString *icon) {
  if (!host || !host.window) return nil;
  if (!CDOverlays) CDOverlays = [NSMutableDictionary dictionary];
  NSString *key = [NSString stringWithFormat:@"overlay.%@", modID];
  UIView *existing = CDAssociated(host, key);
  if (existing && existing.superview) {
    if ([existing isKindOfClass:UIButton.class] && text.length)
      [(UIButton *)existing setTitle:text forState:UIControlStateNormal];
    return existing;
  }
  // UIButtonConfiguration (iOS 15+, the deployment target) instead of the
  // deprecated contentEdgeInsets, which configuration-based buttons ignore.
  // Everything the old setup set is carried over: title, icon, white
  // tint/title, accent background at 0.92, radius 14, bold 12, 4/10 insets.
  UIButtonConfiguration *config =
      [UIButtonConfiguration plainButtonConfiguration];
  config.title = text;
  if (icon.length)
    config.image = [UIImage systemImageNamed:icon];
  config.imagePadding = 0;
  config.baseForegroundColor = UIColor.whiteColor;
  config.background.backgroundColor = [CDSettings.shared.accentColor
      colorWithAlphaComponent:0.92];
  config.background.cornerRadius = 14;
  config.contentInsets = NSDirectionalEdgeInsetsMake(4, 10, 4, 10);
  config.titleTextAttributesTransformer =
      ^NSDictionary<NSAttributedStringKey, id> *(
          NSDictionary<NSAttributedStringKey, id> *attrs) {
        NSMutableDictionary *out = [attrs mutableCopy];
        out[NSFontAttributeName] =
            [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
        return out;
      };
  UIButton *pill = [UIButton buttonWithConfiguration:config
                                       primaryAction:nil];
  pill.tintColor = UIColor.whiteColor;
  [pill sizeToFit];
  CGRect hostFrame = [host convertRect:host.bounds toView:host.window];
  pill.frame = CGRectMake(
      MIN(hostFrame.origin.x + 8,
          host.window.bounds.size.width - pill.frame.size.width - 8),
      MAX(hostFrame.origin.y - pill.frame.size.height - 4, 44),
      pill.frame.size.width, pill.frame.size.height);
  pill.tag = 0xC04D3;
  [host.window addSubview:pill];
  CDSetAssociated(host, key, pill);
  NSMutableArray *list = CDOverlays[modID] ?: [NSMutableArray array];
  [list addObject:pill];
  if (list.count > 60) {
    [list[0] removeFromSuperview];
    [list removeObjectAtIndex:0];
  }
  CDOverlays[modID] = list;
  return pill;
}
void CDRemoveOverlays(NSString *modID) {
  for (UIView *view in CDOverlays[modID] ?: @[]) [view removeFromSuperview];
  [CDOverlays removeObjectForKey:modID];
}

@interface CDTapTarget : NSObject
@property (nonatomic, copy) void (^block)(UIView *);
@property (nonatomic, weak) UIView *view;
- (void)fire:(UIGestureRecognizer *)gesture;
@end
@implementation CDTapTarget
- (void)fire:(UIGestureRecognizer *)gesture {
  if (self.block) self.block(self.view);
}
@end

void CDAttachTap(UIView *view, NSString *modID, void (^block)(UIView *)) {
  NSString *key = [NSString stringWithFormat:@"tap.%@", modID];
  if (CDAssociated(view, key)) return;
  CDTapTarget *target = [CDTapTarget new];
  target.block = block;
  target.view = view;
  UILongPressGestureRecognizer *gesture = [[UILongPressGestureRecognizer alloc]
      initWithTarget:target action:@selector(fire:)];
  gesture.minimumPressDuration = 0.45;
  view.userInteractionEnabled = YES;
  [view addGestureRecognizer:gesture];
  CDSetAssociated(view, key, target);
}

void CDShowImageViewer(UIImage *image, NSString *url, NSString *title) {
  dispatch_async(dispatch_get_main_queue(), ^{
    UIViewController *top = CDModTopViewController();
    if (!top) return;
    UIViewController *sheet = [UIViewController new];
    sheet.view.backgroundColor = UIColor.blackColor;
    UIImageView *imageView = [[UIImageView alloc] initWithImage:image];
    imageView.contentMode = UIViewContentModeScaleAspectFit;
    imageView.frame = sheet.view.bounds;
    imageView.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                 UIViewAutoresizingFlexibleHeight;
    [sheet.view addSubview:imageView];
    UILabel *caption = [UILabel new];
    caption.text = [title stringByAppendingString:@"  (long-press to close)"];
    caption.textColor = UIColor.whiteColor;
    caption.textAlignment = NSTextAlignmentCenter;
    caption.frame = CGRectMake(16, 54, sheet.view.bounds.size.width - 32, 24);
    caption.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [sheet.view addSubview:caption];
    if (!image && url.length) {
      CDCachedImage(url, ^(UIImage *loaded) { imageView.image = loaded; });
    }
    sheet.modalPresentationStyle = UIModalPresentationFullScreen;
    CDAttachTap(sheet.view, @"image-viewer", ^(UIView *view) {
      [sheet dismissViewControllerAnimated:YES completion:nil];
    });
    [top presentViewController:sheet animated:YES completion:nil];
  });
}

// ============================================================ beta 10 engine
// Data-rewrite engine + built-in commands. Every transform is
// shape-guarded, wrapped per mod group, default-off (CDModOn also covers
// safe mode), and bumps its counter only when it actually changed a
// payload. Suffixes are idempotent so a re-rewrite never doubles them.

static NSString *CDStr(id value) {
  return [value isKindOfClass:NSString.class] ? value : nil;
}
static NSMutableDictionary *CDMDict(id value) {
  return [value isKindOfClass:NSMutableDictionary.class] ? value : nil;
}
static NSMutableArray *CDMArr(id value) {
  return [value isKindOfClass:NSMutableArray.class] ? value : nil;
}
static id CDDeepCopyJSON(id value) {
  if (!value) return nil;
  NSData *data = [NSJSONSerialization dataWithJSONObject:value options:0
                                                   error:nil];
  if (!data) return nil;
  return [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
}
static BOOL CDAnyModOn(NSArray *modIDs) {
  for (NSString *modID in modIDs)
    if (CDModOn(modID)) return YES;
  return NO;
}
static void CDBumpFired(NSSet *fired) {
  for (NSString *modID in fired) CDModBump(modID);
}
static BOOL CDThrottle(NSString *key, NSTimeInterval seconds) {
  CDEnsureStores();
  if (!CDLastToastAt) CDLastToastAt = [NSMutableDictionary dictionary];
  NSDate *last = CDLastToastAt[key];
  if (last && -last.timeIntervalSinceNow < seconds) return NO;
  CDLastToastAt[key] = NSDate.date;
  return YES;
}
static NSDictionary *CDRulesFor(NSString *modID) {
  return CDParseRules([CDSettings.shared
      stringForKey:[NSString stringWithFormat:@"cordz.mod.%@.rules", modID]]);
}
static NSArray<NSString *> *CDRuleLines(NSString *modID) {
  NSString *text = [CDSettings.shared
      stringForKey:[NSString stringWithFormat:@"cordz.mod.%@.rules", modID]];
  NSMutableArray *lines = [NSMutableArray array];
  for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
    NSString *trimmed = [line stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceCharacterSet];
    if (trimmed.length) [lines addObject:trimmed];
  }
  return lines;
}
static NSMutableSet *CDHiddenMedia(void) {
  CDEnsureStores();
  if (!CDHiddenMediaIDs) {
    CDHiddenMediaIDs = [NSMutableSet set];
    NSString *saved = [CDSettings.shared stringForKey:@"cordz.hiddenMedia"];
    id parsed = saved.length
        ? [NSJSONSerialization JSONObjectWithData:
              [saved dataUsingEncoding:NSUTF8StringEncoding] options:0
                                            error:nil]
        : nil;
    if ([parsed isKindOfClass:NSArray.class])
      [CDHiddenMediaIDs addObjectsFromArray:parsed];
  }
  return CDHiddenMediaIDs;
}
static void CDSaveHiddenMedia(void) {
  NSData *data = [NSJSONSerialization
      dataWithJSONObject:CDHiddenMedia().allObjects options:0 error:nil];
  if (data)
    [CDSettings.shared setString:[[NSString alloc] initWithData:data
        encoding:NSUTF8StringEncoding] forKey:@"cordz.hiddenMedia"];
}
static void CDStoreUserSettings(NSDictionary *settings) {
  CDEnsureStores();
  if (![settings isKindOfClass:NSDictionary.class]) return;
  id folders = settings[@"guild_folders"];
  if ([folders isKindOfClass:NSArray.class]) CDFolders = [folders mutableCopy];
}
static unsigned long long CDPermBits(id value) {
  return strtoull([CDStr(value) UTF8String] ?: "0", NULL, 10);
}
static BOOL CDIsSyntheticRole(NSDictionary *role) {
  return [CDStr(role[@"name"]) isEqualToString:@"cordz-color"];
}
static NSString *CDSyntheticRoleID(NSString *userID) {
  unsigned long long hash = 1469598103934665603ULL;
  for (NSUInteger i = 0; i < userID.length; i++) {
    hash ^= [userID characterAtIndex:i];
    hash *= 1099511628211ULL;
  }
  return [NSString stringWithFormat:@"9%017llu", hash % 100000000000000000ULL];
}
static NSInteger CDDeterministicColor(NSString *seed) {
  static const NSInteger palette[] = {
      0xff6fb5, 0x5865f2, 0x57f287, 0xfee75c, 0xeb459e, 0xed4245,
      0x3ba55d, 0xfaa81a, 0x9b59b6, 0x1abc9c, 0xe67e22, 0x3498db};
  unsigned long hash = 5381;
  for (NSUInteger i = 0; i < seed.length; i++)
    hash = hash * 33 + [seed characterAtIndex:i];
  return palette[hash % 12];
}
// Top colored role color for a member in a guild, 0 when none.
static NSInteger CDMemberRoleColor(NSDictionary *guild, NSDictionary *member) {
  NSInteger bestPosition = -1, bestColor = 0;
  for (NSDictionary *role in guild[@"roles"] ?: @[]) {
    if (![role isKindOfClass:NSDictionary.class] || CDIsSyntheticRole(role))
      continue;
    if (![member[@"roles"] containsObject:role[@"id"]]) continue;
    NSInteger color = [role[@"color"] integerValue];
    NSInteger position = [role[@"position"] integerValue];
    if (color != 0 && position > bestPosition) {
      bestPosition = position;
      bestColor = color;
    }
  }
  return bestColor;
}
// Color the color-mods want injected for this user, 0 = none.
static NSInteger CDInjectedColor(NSDictionary *guild, NSDictionary *member,
                                 NSString *userID, NSString *username) {
  BOOL irc = CDModOn(@"irc-colors");
  BOOL everywhere = CDModOn(@"role-color-everywhere");
  BOOL more = CDModOn(@"more-role-colors");
  if (!irc && !everywhere && !more) return 0;
  if (irc) return CDDeterministicColor(username ?: userID ?: @"");
  NSInteger existing = guild && member ? CDMemberRoleColor(guild, member) : 0;
  if (existing) return existing;
  if (more) return CDDeterministicColor(username ?: userID ?: @"");
  return 0;
}
static void CDFireColorMods(NSMutableSet *fired) {
  for (NSString *modID in @[ @"irc-colors", @"role-color-everywhere",
                             @"more-role-colors" ])
    if (CDModOn(modID)) [fired addObject:modID];
}
static NSDictionary *CDSyntheticRole(NSString *userID, NSInteger color) {
  return @{@"id" : CDSyntheticRoleID(userID), @"name" : @"cordz-color",
           @"color" : @(color), @"hoist" : @NO, @"position" : @9999,
           @"permissions" : @"0", @"managed" : @NO, @"mentionable" : @NO,
           @"flags" : @0, @"icon" : NSNull.null,
           @"unicode_emoji" : NSNull.null};
}
static void CDFetchPronouns(NSString *userID) {
  CDEnsureStores();
  if (!CDPronouns) CDPronouns = [NSMutableDictionary dictionary];
  if (!CDPronounPending) CDPronounPending = [NSMutableSet set];
  if (CDPronouns[userID] || [CDPronounPending containsObject:userID]) return;
  [CDPronounPending addObject:userID];
  NSString *url = [NSString stringWithFormat:
      @"https://pronoundb.org/api/v2/lookup?platform=discord&ids=%@", userID];
  CDNetRequest(@"GET", url, nil, nil,
      ^(NSString *text, NSInteger status, id json, NSString *error) {
        [CDPronounPending removeObject:userID];
        id sets = [json isKindOfClass:NSDictionary.class]
            ? json[userID][@"sets"][@"en"] : nil;
        CDPronouns[userID] = [sets isKindOfClass:NSArray.class] &&
                [sets count]
            ? [sets componentsJoinedByString:@"/"] : @"";
      });
}
static void CDFetchDearrow(NSString *videoID) {
  CDEnsureStores();
  if (!CDDearrowTitles) CDDearrowTitles = [NSMutableDictionary dictionary];
  if (!CDDearrowPending) CDDearrowPending = [NSMutableSet set];
  if (CDDearrowTitles[videoID] ||
      [CDDearrowPending containsObject:videoID])
    return;
  [CDDearrowPending addObject:videoID];
  NSString *url = [NSString stringWithFormat:
      @"https://sponsor.ajay.app/api/branding?videoID=%@", videoID];
  CDNetRequest(@"GET", url, nil, nil,
      ^(NSString *text, NSInteger status, id json, NSString *error) {
        [CDDearrowPending removeObject:videoID];
        id titles = [json isKindOfClass:NSDictionary.class]
            ? json[@"titles"] : nil;
        NSString *title = nil;
        if ([titles isKindOfClass:NSArray.class] && [titles count])
          title = CDStr(titles[0][@"title"]);
        CDDearrowTitles[videoID] = title ?: @"";
      });
}
static NSString *CDYouTubeID(NSString *url) {
  NSRegularExpression *regex = [NSRegularExpression
      regularExpressionWithPattern:
          @"(?:youtube\\.com/(?:watch\\?v=|shorts/)|youtu\\.be/)([A-Za-z0-9_-]{6,})"
      options:0 error:nil];
  NSTextCheckingResult *match = [regex firstMatchInString:url ?: @""
      options:0 range:NSMakeRange(0, url.length)];
  return match ? [url substringWithRange:[match rangeAtIndex:1]] : nil;
}
static NSString *CDBadgeSuffix(NSInteger flags) {
  // Real public_flags bits only; nothing is invented.
  NSMutableString *out = [NSMutableString string];
  if (flags & (1 << 0)) [out appendString:@" [staff]"];
  if (flags & (1 << 1)) [out appendString:@" [partner]"];
  if (flags & (1 << 2)) [out appendString:@" [hypesquad]"];
  if (flags & (1 << 3)) [out appendString:@" [bug hunter]"];
  if (flags & (1 << 6)) [out appendString:@" [bravery]"];
  if (flags & (1 << 7)) [out appendString:@" [brilliance]"];
  if (flags & (1 << 8)) [out appendString:@" [balance]"];
  if (flags & (1 << 9)) [out appendString:@" [early supporter]"];
  if (flags & (1 << 14)) [out appendString:@" [bug hunter 2]"];
  if (flags & (1 << 17)) [out appendString:@" [early bot dev]"];
  if (flags & (1 << 18)) [out appendString:@" [mod alumni]"];
  if (flags & (1 << 22)) [out appendString:@" [active developer]"];
  return out;
}
static BOOL CDMemberIsAdmin(NSDictionary *guild, NSDictionary *member,
                            NSString *userID) {
  if (!guild || !member) return NO;
  if ([CDStr(guild[@"owner_id"]) isEqualToString:userID]) return YES;
  unsigned long long total = 0;
  for (NSDictionary *role in guild[@"roles"] ?: @[]) {
    if (![role isKindOfClass:NSDictionary.class] || CDIsSyntheticRole(role))
      continue;
    if ([CDStr(role[@"id"]) isEqualToString:CDStr(guild[@"id"])] ||
        [member[@"roles"] containsObject:role[@"id"]])
      total |= CDPermBits(role[@"permissions"]);
  }
  return (total & 0x8ULL) || (total & 0x20ULL); // administrator / manage guild
}
static NSDictionary *CDTopRole(NSDictionary *guild, NSDictionary *member) {
  NSDictionary *best = nil;
  NSInteger bestPosition = -1;
  for (NSDictionary *role in guild[@"roles"] ?: @[]) {
    if (![role isKindOfClass:NSDictionary.class] || CDIsSyntheticRole(role))
      continue;
    if ([CDStr(role[@"id"]) isEqualToString:CDStr(guild[@"id"])]) continue;
    if (![member[@"roles"] containsObject:role[@"id"]]) continue;
    NSInteger position = [role[@"position"] integerValue];
    if (position > bestPosition) {
      bestPosition = position;
      best = role;
    }
  }
  return best;
}

// ------------------------------------------------------- message transform
// Returns NO when the message must be dropped (no-blocked-messages).
static BOOL CDTransformMessage(NSMutableDictionary *message,
                               NSMutableSet *fired) {
  if (!message) return YES;
  @try {
    NSMutableDictionary *author = CDMDict(message[@"author"]);
    NSString *authorID = CDStr(author[@"id"]);
    NSString *channelID = CDStr(message[@"channel_id"]);
    NSString *guildID = CDStr(message[@"guild_id"]) ?:
        CDCacheChannelGuild(channelID);
    NSDictionary *guild = CDCacheGuild(guildID);
    NSMutableDictionary *member = CDMDict(message[@"member"]);
    if (!member && guildID && authorID) {
      NSDictionary *cached = CDCacheMember(guildID, authorID);
      if (cached) {
        member = [CDDeepCopyJSON(cached) mutableCopy];
        if (member) message[@"member"] = member;
      }
    }
    if (CDModOn(@"no-blocked-messages") && authorID &&
        CDCacheIsIgnored(authorID)) {
      [fired addObject:@"no-blocked-messages"];
      return NO;
    }
    NSString *content = CDStr(message[@"content"]);
    if (content && CDModOn(@"reveal-all-spoilers") &&
        [content containsString:@"||"]) {
      message[@"content"] =
          [content stringByReplacingOccurrencesOfString:@"||" withString:@""];
      content = message[@"content"];
      [fired addObject:@"reveal-all-spoilers"];
    }
    NSMutableArray *attachments = CDMArr(message[@"attachments"]);
    if (CDModOn(@"hide-media") && CDStr(message[@"id"]) &&
        [CDHiddenMedia() containsObject:message[@"id"]]) {
      if (attachments.count || [message[@"embeds"] count]) {
        message[@"attachments"] = [NSMutableArray array];
        message[@"embeds"] = [NSMutableArray array];
        attachments = message[@"attachments"];
        [fired addObject:@"hide-media"];
      }
    }
    if (CDModOn(@"blur-nsfw") && attachments.count) {
      NSDictionary *channel = CDCacheChannel(channelID);
      BOOL nsfw = [channel[@"nsfw"] boolValue] ||
          [CDStr(channel[@"name"]).lowercaseString containsString:@"nsfw"];
      if (nsfw) {
        for (NSMutableDictionary *attachment in attachments)
          if (CDMDict(attachment) &&
              ![attachment[@"spoiler"] boolValue]) {
            attachment[@"spoiler"] = @YES;
            [fired addObject:@"blur-nsfw"];
          }
      }
    }
    NSInteger flags = [message[@"flags"] integerValue];
    if (CDModOn(@"unsuppress-embeds") && (flags & 4)) {
      message[@"flags"] = @(flags & ~4);
      flags &= ~4;
      [fired addObject:@"unsuppress-embeds"];
    }
    NSMutableArray *embeds = CDMArr(message[@"embeds"]);
    if (CDModOn(@"hide-embed-link") && embeds.count && !(flags & 4) &&
        content.length) {
      NSString *trimmed = [content stringByTrimmingCharactersInSet:
          NSCharacterSet.whitespaceAndNewlineCharacterSet];
      if (([trimmed hasPrefix:@"http://"] || [trimmed hasPrefix:@"https://"]) &&
          ![trimmed containsString:@" "] && ![trimmed containsString:@"\n"]) {
        message[@"flags"] = @(flags | 4);
        [fired addObject:@"hide-embed-link"];
      }
    }
    if (CDModOn(@"dearrow")) {
      for (NSMutableDictionary *embed in embeds ?: @[]) {
        if (!CDMDict(embed)) continue;
        NSString *videoID = CDYouTubeID(CDStr(embed[@"url"]));
        if (!videoID) continue;
        NSString *title = CDDearrowTitles[videoID];
        if (title.length && ![CDStr(embed[@"title"]) isEqualToString:title]) {
          embed[@"title"] = title;
          [fired addObject:@"dearrow"];
        } else if (!title) {
          CDFetchDearrow(videoID);
        }
      }
    }
    if (CDModOn(@"valid-user") && content.length) {
      NSRegularExpression *regex = [NSRegularExpression
          regularExpressionWithPattern:@"<@!?(\\d+)>" options:0 error:nil];
      NSMutableArray *mentions = CDMArr(message[@"mentions"]);
      if (!mentions) {
        mentions = [NSMutableArray array];
        message[@"mentions"] = mentions;
      }
      for (NSTextCheckingResult *match in
           [regex matchesInString:content options:0
                            range:NSMakeRange(0, content.length)]) {
        NSString *uid = [content substringWithRange:[match rangeAtIndex:1]];
        BOOL present = NO;
        for (NSDictionary *mention in mentions)
          if ([CDStr(mention[@"id"]) isEqualToString:uid]) present = YES;
        NSDictionary *cached = present ? nil : CDCacheUser(uid);
        if (cached) {
          [mentions addObject:CDDeepCopyJSON(cached)];
          [fired addObject:@"valid-user"];
        }
      }
    }
    NSMutableDictionary *referenced = CDMDict(message[@"referenced_message"]);
    if (CDModOn(@"valid-reply") && !referenced) {
      NSString *refID = CDStr(message[@"message_reference"][@"message_id"]);
      NSDictionary *cached = refID ? CDCacheMessage(channelID, refID) : nil;
      if (cached) {
        message[@"referenced_message"] =
            [NSJSONSerialization JSONObjectWithData:
                [NSJSONSerialization dataWithJSONObject:cached options:0
                                                  error:nil]
                options:NSJSONReadingMutableContainers error:nil];
        referenced = CDMDict(message[@"referenced_message"]);
        [fired addObject:@"valid-reply"];
      }
    }
    if (referenced && CDModOn(@"reveal-all-spoilers")) {
      NSString *refContent = CDStr(referenced[@"content"]);
      if ([refContent containsString:@"||"]) {
        referenced[@"content"] = [refContent
            stringByReplacingOccurrencesOfString:@"||" withString:@""];
        [fired addObject:@"reveal-all-spoilers"];
      }
    }
    if (referenced && CDModOn(@"reply-timestamp")) {
      NSString *refContent = CDStr(referenced[@"content"]) ?: @"";
      if (![refContent containsString:@"\n[original "]) {
        NSDate *when = CDDateFromSnowflake(CDStr(referenced[@"id"]));
        NSDateFormatter *formatter = [NSDateFormatter new];
        formatter.dateFormat = @"MMM d, HH:mm";
        referenced[@"content"] = [refContent stringByAppendingFormat:
            @"\n[original %@]",
            when ? [formatter stringFromDate:when] : @"time unknown"];
        [fired addObject:@"reply-timestamp"];
      }
    }
    if (!author || !authorID) return YES;
    // EditUsers: username-or-id = new name rules.
    if (CDModOn(@"edit-users")) {
      NSDictionary *rules = CDRulesFor(@"edit-users");
      NSString *replacement = rules[CDStr(author[@"username"]).lowercaseString]
          ?: rules[authorID];
      if (replacement.length &&
          ![CDStr(author[@"global_name"]) isEqualToString:replacement]) {
        author[@"global_name"] = replacement;
        author[@"username"] = replacement;
        [fired addObject:@"edit-users"];
      }
    }
    // Suffix mods, collected then applied once (idempotent markers).
    NSMutableString *suffix = [NSMutableString string];
    NSMutableSet *suffixMods = [NSMutableSet set];
    BOOL isOwner = guild &&
        [CDStr(guild[@"owner_id"]) isEqualToString:authorID];
    if (CDModOn(@"force-owner-crown") && isOwner) {
      [suffix appendString:@" [owner]"];
      [suffixMods addObject:@"force-owner-crown"];
    }
    if (CDModOn(@"staff-tag") &&
        (isOwner || CDMemberIsAdmin(guild, member, authorID))) {
      NSString *tag = isOwner ? @" [owner]" : @" [admin]";
      if (![suffix containsString:tag]) [suffix appendString:tag];
      [suffixMods addObject:@"staff-tag"];
    }
    if (CDModOn(@"show-badges-in-chat")) {
      NSString *badges = CDBadgeSuffix([author[@"public_flags"] integerValue]);
      if (badges.length) {
        [suffix appendString:badges];
        [suffixMods addObject:@"show-badges-in-chat"];
      }
    }
    if (CDModOn(@"top-role-everywhere") && guild && member) {
      NSDictionary *top = CDTopRole(guild, member);
      if (CDStr(top[@"name"]).length) {
        [suffix appendFormat:@" [%@]", top[@"name"]];
        [suffixMods addObject:@"top-role-everywhere"];
      }
    }
    if (CDModOn(@"show-me-your-name")) {
      NSString *nick = CDStr(member[@"nick"]);
      NSString *username = CDStr(author[@"username"]);
      if (nick.length && username.length &&
          ![nick isEqualToString:username] &&
          ![nick isEqualToString:CDStr(author[@"global_name"])]) {
        [suffix appendFormat:@" [@%@]", username];
        [suffixMods addObject:@"show-me-your-name"];
      }
    }
    if (CDModOn(@"platform-indicators")) {
      NSDictionary *client = CDCachePresence(authorID)[@"client_status"];
      for (NSString *platform in @[ @"desktop", @"mobile", @"web" ])
        if (client[platform] &&
            ![client[platform] isEqualToString:@"offline"]) {
          [suffix appendFormat:@" [%@]", platform];
          [suffixMods addObject:@"platform-indicators"];
          break;
        }
    }
    if (CDModOn(@"user-voice-show")) {
      NSDictionary *voice = CDStoreVoiceStates()[authorID];
      if (voice && voice[@"channel_id"] != NSNull.null &&
          CDStr(voice[@"channel_id"])) {
        [suffix appendString:@" [in voice]"];
        [suffixMods addObject:@"user-voice-show"];
      }
    }
    if (CDModOn(@"show-timeout-duration")) {
      NSString *until = CDStr(member[@"communication_disabled_until"]);
      if (until.length) {
        NSDateFormatter *parser = [NSDateFormatter new];
        parser.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        parser.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss.SSSSSSZZZZZ";
        NSDate *date = [parser dateFromString:until];
        if (!date) {
          parser.dateFormat = @"yyyy-MM-dd'T'HH:mm:ssZZZZZ";
          date = [parser dateFromString:until];
        }
        NSTimeInterval left = date.timeIntervalSinceNow;
        if (left > 0) {
          NSString *label = left >= 86400
              ? [NSString stringWithFormat:@"timeout %dd", (int)(left / 86400)]
              : left >= 3600
                  ? [NSString stringWithFormat:@"timeout %dh",
                        (int)(left / 3600)]
                  : [NSString stringWithFormat:@"timeout %dm",
                        MAX(1, (int)(left / 60))];
          [suffix appendFormat:@" [%@]", label];
          [suffixMods addObject:@"show-timeout-duration"];
        }
      }
    }
    if (CDModOn(@"user-messages-pronouns")) {
      NSString *pronouns = CDPronouns[authorID];
      if (pronouns.length) {
        [suffix appendFormat:@" [%@]", pronouns];
        [suffixMods addObject:@"user-messages-pronouns"];
      } else if (!pronouns) {
        CDFetchPronouns(authorID);
      }
    }
    if (suffix.length) {
      NSString *display = CDStr(member[@"nick"]) ?:
          CDStr(author[@"global_name"]) ?: CDStr(author[@"username"]) ?: @"";
      if (![display hasSuffix:suffix] && ![display containsString:suffix]) {
        NSString *renamed = [display stringByAppendingString:suffix];
        if (member) member[@"nick"] = renamed;
        else author[@"global_name"] = renamed;
        [fired unionSet:suffixMods];
      }
    }
    // Role-color injection: synthetic colored role on the member; the
    // matching role definition rides guild payloads (CDTransformGuild).
    if (member && guildID) {
      NSInteger color = CDInjectedColor(guild, member, authorID,
                                        CDStr(author[@"username"]));
      if (color != 0) {
        NSMutableArray *roles = CDMArr(member[@"roles"]);
        if (!roles) {
          roles = [NSMutableArray array];
          member[@"roles"] = roles;
        }
        NSString *roleID = CDSyntheticRoleID(authorID);
        if (![roles containsObject:roleID]) {
          [roles addObject:roleID];
          CDFireColorMods(fired);
        }
      }
    }
  } @catch (NSException *e) {
    CDModLog([NSString stringWithFormat:@"message rewrite failed: %@",
                e.reason]);
  }
  return YES;
}

// ---------------------------------------------- guild/channel/role/profile
static BOOL CDServerHidden(NSDictionary *guild) {
  if (!CDModOn(@"server-hider") || !guild) return NO;
  NSString *name = CDStr(guild[@"name"]).lowercaseString;
  NSString *gid = CDStr(guild[@"id"]);
  for (NSString *line in CDRuleLines(@"server-hider")) {
    NSString *needle = line.lowercaseString;
    NSRange eq = [needle rangeOfString:@"="];
    if (eq.location != NSNotFound)
      needle = [[needle substringFromIndex:eq.location + 1]
          stringByTrimmingCharactersInSet:
              NSCharacterSet.whitespaceCharacterSet];
    if ([needle isEqualToString:name] || [needle isEqualToString:gid])
      return YES;
  }
  return NO;
}
static void CDTransformChannel(NSMutableDictionary *channel,
                               NSMutableSet *fired) {
  if (!channel) return;
  @try {
    NSString *name = CDStr(channel[@"name"]);
    if (!name.length) return;
    NSString *next = name;
    if (CDModOn(@"edit-channels")) {
      NSDictionary *rules = CDRulesFor(@"edit-channels");
      NSString *replacement = rules[CDStr(channel[@"id"])] ?:
          rules[name.lowercaseString];
      if (replacement.length) next = replacement;
    }
    if ([next isEqualToString:name] && CDModOn(@"better-chat-names")) {
      next = [[name stringByReplacingOccurrencesOfString:@"-" withString:@" "]
          stringByReplacingOccurrencesOfString:@"_" withString:@" "];
      if (![next isEqualToString:name]) [fired addObject:@"better-chat-names"];
    } else if (![next isEqualToString:name]) {
      [fired addObject:@"edit-channels"];
    }
    if (CDModOn(@"better-nsfw-tag") && [channel[@"nsfw"] boolValue] &&
        ![next.lowercaseString containsString:@"[nsfw]"]) {
      next = [next stringByAppendingString:@" [nsfw]"];
      [fired addObject:@"better-nsfw-tag"];
    }
    if (![next isEqualToString:name]) channel[@"name"] = next;
  } @catch (NSException *e) {
    CDModLog([NSString stringWithFormat:@"channel rewrite failed: %@",
                e.reason]);
  }
}
static void CDTransformRole(NSMutableDictionary *role, NSMutableSet *fired) {
  if (!role || CDIsSyntheticRole(role)) return;
  @try {
    if (!CDModOn(@"edit-roles")) return;
    NSDictionary *rules = CDRulesFor(@"edit-roles");
    NSString *name = CDStr(role[@"name"]);
    NSString *replacement = rules[CDStr(role[@"id"])] ?:
        rules[name.lowercaseString];
    if (replacement.length && ![replacement isEqualToString:name]) {
      role[@"name"] = replacement;
      [fired addObject:@"edit-roles"];
    }
  } @catch (NSException *e) {
    CDModLog([NSString stringWithFormat:@"role rewrite failed: %@", e.reason]);
  }
}
static void CDTransformGuild(NSMutableDictionary *guild, NSMutableSet *fired) {
  if (!guild) return;
  @try {
    for (NSMutableDictionary *channel in CDMArr(guild[@"channels"]) ?: @[])
      CDTransformChannel(CDMDict(channel), fired);
    NSMutableArray *roles = CDMArr(guild[@"roles"]);
    for (NSMutableDictionary *role in roles ?: @[])
      CDTransformRole(CDMDict(role), fired);
    if (CDModOn(@"hide-disabled-emojis")) {
      NSMutableArray *emojis = CDMArr(guild[@"emojis"]);
      if (emojis.count) {
        NSMutableArray *kept = [NSMutableArray array];
        for (NSDictionary *emoji in emojis) {
          BOOL unavailable = [emoji isKindOfClass:NSDictionary.class] &&
              emoji[@"available"] && ![emoji[@"available"] boolValue];
          BOOL restricted = [emoji[@"roles"] count] > 0;
          if (!unavailable && !restricted) [kept addObject:emoji];
        }
        if (kept.count != emojis.count) {
          guild[@"emojis"] = kept;
          [fired addObject:@"hide-disabled-emojis"];
        }
      }
    }
    // Synthetic colored roles so message-member role ids resolve.
    if (CDAnyModOn(@[ @"irc-colors", @"role-color-everywhere",
                      @"more-role-colors" ])) {
      if (!roles) {
        roles = [NSMutableArray array];
        guild[@"roles"] = roles;
      }
      NSMutableDictionary *membersByID = [NSMutableDictionary dictionary];
      for (NSDictionary *member in guild[@"members"] ?: @[])
        if ([member isKindOfClass:NSDictionary.class] &&
            CDStr(member[@"user"][@"id"]))
          membersByID[member[@"user"][@"id"]] = member;
      NSString *gid = CDStr(guild[@"id"]);
      if (gid) {
        NSString *prefix = [gid stringByAppendingString:@":"];
        for (NSString *key in CDStoreMembers())
          if ([key hasPrefix:prefix]) {
            NSDictionary *member = CDStoreMembers()[key];
            NSString *uid = [key substringFromIndex:prefix.length];
            if (!membersByID[uid]) membersByID[uid] = member;
          }
      }
      NSUInteger added = 0;
      for (NSString *uid in membersByID) {
        if (added >= 500) break;
        NSDictionary *member = membersByID[uid];
        NSInteger color = CDInjectedColor(guild, member, uid,
            CDStr(member[@"user"][@"username"]) ?:
                CDUsernameForID(uid));
        if (color == 0) continue;
        NSString *roleID = CDSyntheticRoleID(uid);
        BOOL present = NO;
        for (NSMutableDictionary *role in roles)
          if ([CDStr(role[@"id"]) isEqualToString:roleID]) {
            present = YES;
            if ([role[@"color"] integerValue] != color)
              role[@"color"] = @(color);
          }
        if (!present) {
          [roles addObject:[CDSyntheticRole(uid, color) mutableCopy]];
          added++;
          CDFireColorMods(fired);
        }
      }
    }
  } @catch (NSException *e) {
    CDModLog([NSString stringWithFormat:@"guild rewrite failed: %@", e.reason]);
  }
}
static void CDTransformProfile(NSMutableDictionary *profile,
                               NSMutableSet *fired) {
  if (!profile || !CDModOn(@"fake-profile-themes")) return;
  @try {
    NSMutableDictionary *userProfile = CDMDict(profile[@"user_profile"]);
    NSMutableArray *holders = [NSMutableArray array];
    if (userProfile) [holders addObject:userProfile];
    [holders addObject:profile];
    NSRegularExpression *regex = [NSRegularExpression
        regularExpressionWithPattern:@"cordz-theme:#([0-9a-fA-F]{6})"
        options:0 error:nil];
    for (NSMutableDictionary *holder in holders) {
      NSString *bio = CDStr(holder[@"bio"]);
      if (!bio.length) continue;
      NSTextCheckingResult *match = [regex firstMatchInString:bio options:0
          range:NSMakeRange(0, bio.length)];
      if (!match) continue;
      unsigned int value = 0;
      [[NSScanner scannerWithString:
          [bio substringWithRange:[match rangeAtIndex:1]]]
          scanHexInt:&value];
      holder[@"theme_colors"] = @[ @(value), @(value) ];
      if (userProfile) userProfile[@"theme_colors"] = @[ @(value), @(value) ];
      holder[@"bio"] = [[bio stringByReplacingCharactersInRange:match.range
          withString:@""]
          stringByTrimmingCharactersInSet:
              NSCharacterSet.whitespaceAndNewlineCharacterSet];
      [fired addObject:@"fake-profile-themes"];
    }
  } @catch (NSException *e) {
    CDModLog([NSString stringWithFormat:@"profile rewrite failed: %@",
                e.reason]);
  }
}
static NSMutableArray *CDFilterHiddenGuilds(NSMutableArray *guilds,
                                            NSMutableSet *fired) {
  if (!CDModOn(@"server-hider")) return guilds;
  NSMutableArray *kept = [NSMutableArray array];
  for (NSDictionary *guild in guilds)
    if ([guild isKindOfClass:NSDictionary.class] && CDServerHidden(guild))
      [fired addObject:@"server-hider"];
    else
      [kept addObject:guild];
  return kept;
}

// ------------------------------------------------------------ route parsing
static NSArray<NSString *> *CDPathParts(NSURLRequest *request) {
  NSString *path = request.URL.path ?: @"";
  NSMutableArray *parts = [NSMutableArray array];
  for (NSString *part in [path componentsSeparatedByString:@"/"])
    if (part.length) [parts addObject:part];
  // Drop api/vN prefix.
  if (parts.count > 1 && [parts[0] isEqualToString:@"api"] &&
      [parts[1] hasPrefix:@"v"])
    [parts removeObjectsInRange:NSMakeRange(0, 2)];
  return parts;
}
static BOOL CDIsDiscordAPI(NSURLRequest *request) {
  NSString *host = request.URL.host.lowercaseString ?: @"";
  return [host containsString:@"discord.com"] ||
         [host containsString:@"discordapp.com"];
}
static NSArray *CDMessageModIDs(void) {
  return @[ @"reveal-all-spoilers", @"blur-nsfw", @"hide-media",
            @"unsuppress-embeds", @"no-blocked-messages", @"force-owner-crown",
            @"staff-tag", @"show-badges-in-chat", @"top-role-everywhere",
            @"show-me-your-name", @"platform-indicators", @"user-voice-show",
            @"show-timeout-duration", @"user-messages-pronouns", @"edit-users",
            @"valid-user", @"reply-timestamp", @"valid-reply", @"dearrow",
            @"hide-embed-link", @"role-color-everywhere", @"irc-colors",
            @"more-role-colors" ];
}
static NSArray *CDGuildModIDs(void) {
  return @[ @"better-chat-names", @"better-nsfw-tag", @"edit-channels",
            @"edit-roles", @"server-hider", @"hide-disabled-emojis",
            @"role-color-everywhere", @"irc-colors", @"more-role-colors" ];
}
BOOL CDModsWantsResponseRewrite(NSURLRequest *request) {
  if (CDFeaturesSafeMode() || !request || !CDIsDiscordAPI(request)) return NO;
  if (![(request.HTTPMethod ?: @"GET") isEqualToString:@"GET"]) return NO;
  NSArray *parts = CDPathParts(request);
  if (parts.count >= 3 && [parts[0] isEqualToString:@"channels"] &&
      [parts[2] isEqualToString:@"messages"])
    return CDAnyModOn(CDMessageModIDs());
  if (parts.count == 3 && [parts[0] isEqualToString:@"users"] &&
      [parts[1] isEqualToString:@"@me"] &&
      [parts[2] isEqualToString:@"guilds"])
    return CDAnyModOn(CDGuildModIDs());
  if (parts.count == 3 && [parts[0] isEqualToString:@"users"] &&
      [parts[1] isEqualToString:@"@me"] &&
      [parts[2] isEqualToString:@"relationships"])
    return CDAnyModOn(@[ @"no-blocked-messages", @"relationship-notifier",
                         @"implicit-relationships", @"online-friend-count" ]);
  if (parts.count == 3 && [parts[0] isEqualToString:@"users"] &&
      [parts[1] isEqualToString:@"@me"] &&
      [parts[2] isEqualToString:@"settings"])
    return CDModOn(@"better-folders");
  if (parts.count >= 2 && [parts[0] isEqualToString:@"guilds"]) {
    if (parts.count == 2) return CDAnyModOn(CDGuildModIDs());
    if (parts.count == 3 && [parts[2] isEqualToString:@"channels"])
      return CDAnyModOn(@[ @"better-chat-names", @"better-nsfw-tag",
                           @"edit-channels" ]);
    if (parts.count == 3 && [parts[2] isEqualToString:@"roles"])
      return CDModOn(@"edit-roles");
  }
  if (parts.count == 2 && [parts[0] isEqualToString:@"channels"])
    return CDAnyModOn(@[ @"better-chat-names", @"better-nsfw-tag",
                         @"edit-channels" ]);
  if (parts.count == 3 && [parts[0] isEqualToString:@"users"] &&
      [parts[2] isEqualToString:@"profile"])
    return CDModOn(@"fake-profile-themes");
  return NO;
}
NSData *CDModsRewriteResponseData(NSURLRequest *request, NSData *data) {
  CDEnsureStores();
  if (CDFeaturesSafeMode() || !data.length ||
      data.length > 4 * 1024 * 1024 || !CDIsDiscordAPI(request))
    return data;
  if (![(request.HTTPMethod ?: @"GET") isEqualToString:@"GET"]) return data;
  NSArray *parts = CDPathParts(request);
  @try {
    id json = [NSJSONSerialization JSONObjectWithData:data
        options:NSJSONReadingMutableContainers error:nil];
    if (!json) return data;
    // Ingest the clean original first so the cache never sees suffixes.
    id clean = CDDeepCopyJSON(json);
    NSMutableSet *fired = [NSMutableSet set];
    if (parts.count >= 3 && [parts[0] isEqualToString:@"channels"] &&
        [parts[2] isEqualToString:@"messages"]) {
      if ([clean isKindOfClass:NSArray.class])
        for (NSDictionary *message in clean) CDCacheStoreMessage(message);
      else if ([clean isKindOfClass:NSDictionary.class])
        CDCacheStoreMessage(clean);
      if ([json isKindOfClass:NSMutableArray.class]) {
        NSMutableArray *kept = [NSMutableArray array];
        for (NSMutableDictionary *message in json)
          if (CDTransformMessage(CDMDict(message), fired))
            [kept addObject:message];
        json = kept;
      } else {
        CDTransformMessage(CDMDict(json), fired);
      }
    } else if (parts.count == 3 && [parts[0] isEqualToString:@"users"] &&
               [parts[1] isEqualToString:@"@me"] &&
               [parts[2] isEqualToString:@"guilds"] &&
               [json isKindOfClass:NSMutableArray.class]) {
      for (NSDictionary *guild in clean) CDCacheStoreGuild(guild);
      for (NSMutableDictionary *guild in json)
        CDTransformGuild(CDMDict(guild), fired);
      json = CDFilterHiddenGuilds(json, fired);
    } else if (parts.count == 3 && [parts[0] isEqualToString:@"users"] &&
               [parts[1] isEqualToString:@"@me"] &&
               [parts[2] isEqualToString:@"relationships"] &&
               [clean isKindOfClass:NSArray.class]) {
      [CDRelationshipsList removeAllObjects];
      for (NSDictionary *rel in clean)
        if ([rel isKindOfClass:NSDictionary.class]) {
          [CDRelationshipsList addObject:rel];
          CDCacheStoreUser(rel[@"user"]);
          if ([rel[@"type"] integerValue] == 2 && rel[@"user"][@"id"])
            [CDIgnoredUsers addObject:rel[@"user"][@"id"]];
        }
      return data; // ingest only
    } else if (parts.count == 3 && [parts[0] isEqualToString:@"users"] &&
               [parts[1] isEqualToString:@"@me"] &&
               [parts[2] isEqualToString:@"settings"]) {
      CDStoreUserSettings(clean);
      return data; // ingest only
    } else if (parts.count >= 2 && [parts[0] isEqualToString:@"guilds"] &&
               parts.count == 2) {
      CDCacheStoreGuild(clean);
      CDTransformGuild(CDMDict(json), fired);
    } else if (parts.count == 3 && [parts[0] isEqualToString:@"guilds"] &&
               [parts[2] isEqualToString:@"channels"] &&
               [json isKindOfClass:NSMutableArray.class]) {
      for (NSMutableDictionary *channel in json)
        CDTransformChannel(CDMDict(channel), fired);
    } else if (parts.count == 3 && [parts[0] isEqualToString:@"guilds"] &&
               [parts[2] isEqualToString:@"roles"] &&
               [json isKindOfClass:NSMutableArray.class]) {
      for (NSMutableDictionary *role in json)
        CDTransformRole(CDMDict(role), fired);
    } else if (parts.count == 2 && [parts[0] isEqualToString:@"channels"]) {
      CDCacheStoreChannel(clean);
      CDTransformChannel(CDMDict(json), fired);
    } else if (parts.count == 3 && [parts[0] isEqualToString:@"users"] &&
               [parts[2] isEqualToString:@"profile"]) {
      CDCacheStoreUser(clean[@"user"]);
      CDTransformProfile(CDMDict(json), fired);
    } else {
      return data;
    }
    if (!fired.count) return data;
    NSData *out = [NSJSONSerialization dataWithJSONObject:json options:0
                                                    error:nil];
    if (!out) return data;
    CDBumpFired(fired);
    [CDSettings.shared bumpCounter:@"rewrite.response"];
    return out;
  } @catch (NSException *e) {
    CDModLog([NSString stringWithFormat:@"response rewrite failed: %@",
                e.reason]);
    return data;
  }
}
BOOL CDModsNeedsGatewayData(void) {
  if (CDFeaturesSafeMode()) return NO;
  NSMutableArray *ids = [NSMutableArray array];
  [ids addObjectsFromArray:CDMessageModIDs()];
  [ids addObjectsFromArray:CDGuildModIDs()];
  [ids addObjectsFromArray:@[
      @"message-logger", @"relationship-notifier", @"no-typing-animation",
      @"typing-tweaks", @"typing-indicator", @"who-reacted", @"call-timer",
      @"new-guild-settings", @"message-latency", @"custom-rpc",
      @"music-rich-presence", @"spotify-controls",
      @"custom-status-presets", @"game-activity-toggle", @"personal-pins",
      @"read-all-notifications-button", @"online-friend-count",
      @"server-counter", @"role-members", @"better-folders",
      @"channel-tabs", @"member-count", @"server-info",
      @"permissions-viewer", @"pin-dms", @"hide-media" ]];
  return CDAnyModOn(ids);
}

// ------------------------------------------------------------- gateway side
static void CDCallTimerTick(void) {
  if (!CDCallStartedAt || !CDModOn(@"call-timer")) return;
  UIWindow *window = CDModKeyWindow();
  if (!window) return;
  NSTimeInterval elapsed = -CDCallStartedAt.timeIntervalSinceNow;
  int total = (int)elapsed;
  NSString *label = total >= 3600
      ? [NSString stringWithFormat:@"Call %d:%02d:%02d", total / 3600,
            (total / 60) % 60, total % 60]
      : [NSString stringWithFormat:@"Call %d:%02d", total / 60, total % 60];
  CDOverlayPill(window, @"call-timer", label, @"phone.fill");
}
static void CDGatewaySideEffects(NSString *type, NSDictionary *data,
                                 BOOL guildWasKnown) {
  @try {
    NSString *me = CDStr(CDMeUser[@"id"]);
    if ([type isEqualToString:@"TYPING_START"]) {
      NSString *channelID = CDStr(data[@"channel_id"]);
      NSString *userID = CDStr(data[@"user_id"]);
      if (!userID || [userID isEqualToString:me]) return;
      NSString *name = CDStr(data[@"member"][@"user"][@"username"]) ?:
          CDUsernameForID(userID) ?: @"Someone";
      BOOL current = [channelID isEqualToString:CDCurrentChannel];
      if (current && CDModOn(@"typing-tweaks") &&
          CDThrottle([@"typing." stringByAppendingString:channelID ?: @""], 10)) {
        CDShowToast([NSString stringWithFormat:@"%@ is typing", name]);
        CDModBump(@"typing-tweaks");
      }
      if (!current && CDModOn(@"typing-indicator") &&
          CDThrottle([NSString stringWithFormat:@"typing-ind.%@.%@",
                         channelID, userID], 15)) {
        NSString *channelName =
            CDStr(CDCacheChannel(channelID)[@"name"]) ?: @"another channel";
        CDShowToast([NSString stringWithFormat:@"%@ is typing in #%@",
                       name, channelName]);
        CDModBump(@"typing-indicator");
      }
    } else if ([type isEqualToString:@"MESSAGE_REACTION_ADD"]) {
      NSString *userID = CDStr(data[@"user_id"]);
      if (!userID || [userID isEqualToString:me]) return;
      NSString *name = CDStr(data[@"member"][@"user"][@"username"]) ?:
          CDUsernameForID(userID) ?: @"Someone";
      NSString *emoji = CDStr(data[@"emoji"][@"name"]) ?: @"a reaction";
      if (!CDRecentReactors) CDRecentReactors = [NSMutableArray array];
      [CDRecentReactors insertObject:
          [NSString stringWithFormat:@"%@ reacted %@ in #%@ (%@)", name, emoji,
              CDStr(CDCacheChannel(CDStr(data[@"channel_id"]))[@"name"]) ?:
                  @"channel",
              CDRelativeTime(NSDate.date)] atIndex:0];
      if (CDRecentReactors.count > 30) [CDRecentReactors removeLastObject];
      if (CDModOn(@"who-reacted") &&
          CDThrottle([NSString stringWithFormat:@"react.%@.%@",
                         data[@"message_id"], userID], 5)) {
        CDShowToast([NSString stringWithFormat:@"%@ reacted %@", name, emoji]);
        CDModBump(@"who-reacted");
      }
    } else if ([type isEqualToString:@"VOICE_STATE_UPDATE"]) {
      if (!me || ![CDStr(data[@"user_id"]) isEqualToString:me]) return;
      BOOL inCall = CDStr(data[@"channel_id"]).length > 0;
      if (inCall && !CDCallStartedAt) {
        CDCallStartedAt = NSDate.date;
        if (CDModOn(@"call-timer")) {
          [CDCallTimer invalidate];
          CDCallTimer = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES
              block:^(__unused NSTimer *timer) { CDCallTimerTick(); }];
          CDCallTimerTick();
          CDModBump(@"call-timer");
        }
      } else if (!inCall && CDCallStartedAt) {
        NSTimeInterval elapsed = -CDCallStartedAt.timeIntervalSinceNow;
        CDCallStartedAt = nil;
        [CDCallTimer invalidate];
        CDCallTimer = nil;
        CDRemoveOverlays(@"call-timer");
        if (CDModOn(@"call-timer") && elapsed > 5)
          CDShowToast([NSString stringWithFormat:@"Call lasted %dm %ds",
                         (int)(elapsed / 60), (int)elapsed % 60]);
      }
    } else if ([type isEqualToString:@"MESSAGE_CREATE"]) {
      if (CDModOn(@"message-latency") && CDLastSendAt &&
          [CDStr(data[@"author"][@"id"]) isEqualToString:me] &&
          [CDStr(data[@"channel_id"]) isEqualToString:CDLastSendChannel]) {
        NSTimeInterval took = -CDLastSendAt.timeIntervalSinceNow;
        CDLastSendAt = nil;
        if (took > 1.0 && took < 30) {
          CDShowToast([NSString stringWithFormat:
              @"Message took %.1fs to appear.", took]);
          CDModBump(@"message-latency");
        }
      }
    } else if ([type isEqualToString:@"GUILD_CREATE"]) {
      // Mute only a genuinely new join: not in the READY guild list and
      // not cached before this dispatch (startup GUILD_CREATEs are known).
      NSString *guildID = CDStr(data[@"id"]);
      if (CDModOn(@"new-guild-settings") && CDReadySeen && !guildWasKnown &&
          guildID && ![data[@"unavailable"] boolValue]) {
        CDDiscordAPIRequest(@"PATCH",
            [NSString stringWithFormat:@"/users/@me/guilds/%@/settings",
                guildID],
            @{@"muted" : @YES, @"suppress_everyone" : @YES,
              @"suppress_roles" : @YES},
            ^(id result, NSString *apiError) {
              if (!apiError) {
                CDShowToast(@"New server muted by Cordz.");
                CDModBump(@"new-guild-settings");
              }
            });
      }
    }
  } @catch (NSException *e) {
    CDModLog([NSString stringWithFormat:@"gateway side effect failed: %@",
                e.reason]);
  }
}
NSString *CDModsRewriteGatewayReceive(NSString *text) {
  CDEnsureStores();
  if (!text.length) return text;
  [CDSettings.shared bumpCounter:@"gateway.framesReceived"];
  @try {
    NSMutableDictionary *frame = [NSJSONSerialization
        JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding]
        options:NSJSONReadingMutableContainers error:nil];
    if (![frame isKindOfClass:NSMutableDictionary.class]) return text;
    if ([frame[@"op"] integerValue] != 0 ||
        ![frame[@"t"] isKindOfClass:NSString.class])
      return text;
    NSString *type = frame[@"t"];
    NSMutableDictionary *data = CDMDict(frame[@"d"]);
    NSDictionary *clean = CDDeepCopyJSON(data) ?: @{};
    BOOL guildWasKnown = NO;
    if ([type isEqualToString:@"GUILD_CREATE"]) {
      NSString *gid = CDStr(clean[@"id"]);
      guildWasKnown = (gid && CDCacheGuild(gid) != nil) ||
          (gid && [CDReadyGuildIDs containsObject:gid]);
    }
    CDIngestDispatch(type, clean);
    CDGatewaySideEffects(type, clean, guildWasKnown);
    if (CDFeaturesSafeMode() || !data) return text;
    NSMutableSet *fired = [NSMutableSet set];
    if ([type isEqualToString:@"MESSAGE_CREATE"] ||
        [type isEqualToString:@"MESSAGE_UPDATE"]) {
      if (!CDTransformMessage(data, fired)) {
        CDBumpFired(fired);
        [CDSettings.shared bumpCounter:@"rewrite.gateway"];
        return @"{\"op\":11}";
      }
    } else if ([type isEqualToString:@"TYPING_START"]) {
      NSString *userID = CDStr(clean[@"user_id"]);
      if (CDModOn(@"no-typing-animation") &&
          ![userID isEqualToString:CDStr(CDMeUser[@"id"])]) {
        CDModBump(@"no-typing-animation");
        [CDSettings.shared bumpCounter:@"rewrite.gateway"];
        return @"{\"op\":11}";
      }
      return text;
    } else if ([type isEqualToString:@"READY"]) {
      NSMutableArray *guilds = CDMArr(data[@"guilds"]);
      if (guilds) {
        for (NSMutableDictionary *guild in guilds)
          CDTransformGuild(CDMDict(guild), fired);
        data[@"guilds"] = CDFilterHiddenGuilds(guilds, fired);
      }
    } else if ([type isEqualToString:@"GUILD_CREATE"] ||
               [type isEqualToString:@"GUILD_UPDATE"]) {
      CDTransformGuild(data, fired);
    } else if ([type isEqualToString:@"CHANNEL_CREATE"] ||
               [type isEqualToString:@"CHANNEL_UPDATE"]) {
      CDTransformChannel(data, fired);
    } else if ([type isEqualToString:@"GUILD_ROLE_CREATE"] ||
               [type isEqualToString:@"GUILD_ROLE_UPDATE"]) {
      CDTransformRole(CDMDict(data[@"role"]), fired);
    } else if ([type isEqualToString:@"GUILD_EMOJIS_UPDATE"] &&
               CDModOn(@"hide-disabled-emojis")) {
      NSMutableDictionary *holder =
          [NSMutableDictionary dictionaryWithObject:
              CDMArr(data[@"emojis"]) ?: [NSMutableArray array]
                                             forKey:@"emojis"];
      CDTransformGuild(holder, fired);
      if ([fired containsObject:@"hide-disabled-emojis"])
        data[@"emojis"] = holder[@"emojis"];
    } else {
      return text;
    }
    if (!fired.count) return text;
    NSData *out = [NSJSONSerialization dataWithJSONObject:frame options:0
                                                    error:nil];
    if (!out) return text;
    CDBumpFired(fired);
    [CDSettings.shared bumpCounter:@"rewrite.gateway"];
    return [[NSString alloc] initWithData:out encoding:NSUTF8StringEncoding];
  } @catch (NSException *e) {
    CDModLog([NSString stringWithFormat:@"gateway rewrite failed: %@",
                e.reason]);
    return text;
  }
}
static BOOL CDSendMergedPresence(void) {
  NSMutableArray *activities = [NSMutableArray array];
  if (CDLastPresenceActivity &&
      CDAnyModOn(@[ @"custom-rpc", @"music-rich-presence",
                    @"spotify-controls" ]))
    [activities addObject:CDLastPresenceActivity];
  if (CDCustomStatus.length && CDModOn(@"custom-status-presets"))
    [activities addObject:@{@"name" : @"Custom Status", @"type" : @4,
                            @"state" : CDCustomStatus}];
  if (!activities.count) return NO;
  return CDGatewaySendPayload(@{@"op" : @3,
      @"d" : @{@"since" : NSNull.null, @"activities" : activities,
               @"status" : @"online", @"afk" : @NO}});
}
NSString *_Nullable CDModsRewriteGatewaySend(NSString *text) {
  CDEnsureStores();
  [CDSettings.shared bumpCounter:@"gateway.framesSent"];
  if (!text.length || CDFeaturesSafeMode()) return text;
  @try {
    NSMutableDictionary *frame = [NSJSONSerialization
        JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding]
        options:NSJSONReadingMutableContainers error:nil];
    if (![frame isKindOfClass:NSMutableDictionary.class]) return text;
    CDDispatchLocalEvent(@"GatewaySend", CDDeepCopyJSON(frame) ?: @{});
    if ([frame[@"op"] integerValue] != 3) return text;
    NSMutableDictionary *data = CDMDict(frame[@"d"]);
    if (!data) return text;
    NSMutableArray *activities = CDMArr(data[@"activities"]);
    if (!activities) {
      activities = [NSMutableArray array];
      data[@"activities"] = activities;
    }
    NSMutableSet *fired = [NSMutableSet set];
    if (CDModOn(@"game-activity-toggle")) {
      NSMutableArray *kept = [NSMutableArray array];
      for (NSDictionary *activity in activities)
        if ([activity[@"type"] integerValue] == 0)
          [fired addObject:@"game-activity-toggle"];
        else
          [kept addObject:activity];
      activities = kept;
      data[@"activities"] = activities;
    }
    if (CDLastPresenceActivity &&
        CDAnyModOn(@[ @"custom-rpc", @"music-rich-presence",
                      @"spotify-controls" ])) {
      NSMutableArray *kept = [NSMutableArray array];
      for (NSDictionary *activity in activities)
        if (![CDStr(activity[@"name"])
                isEqualToString:CDStr(CDLastPresenceActivity[@"name"])])
          [kept addObject:activity];
      [kept addObject:[CDLastPresenceActivity mutableCopy]];
      activities = kept;
      data[@"activities"] = activities;
      for (NSString *modID in @[ @"custom-rpc", @"music-rich-presence",
                                 @"spotify-controls" ])
        if (CDModOn(modID)) [fired addObject:modID];
    }
    if (CDCustomStatus.length && CDModOn(@"custom-status-presets")) {
      NSMutableArray *kept = [NSMutableArray array];
      for (NSDictionary *activity in activities)
        if ([activity[@"type"] integerValue] != 4) [kept addObject:activity];
      [kept addObject:[@{@"name" : @"Custom Status", @"type" : @4,
                          @"state" : CDCustomStatus} mutableCopy]];
      data[@"activities"] = kept;
      [fired addObject:@"custom-status-presets"];
    }
    if (!fired.count) return text;
    NSData *out = [NSJSONSerialization dataWithJSONObject:frame options:0
                                                    error:nil];
    if (!out) return text;
    CDBumpFired(fired);
    return [[NSString alloc] initWithData:out encoding:NSUTF8StringEncoding];
  } @catch (NSException *e) {
    CDModLog([NSString stringWithFormat:@"gateway send rewrite failed: %@",
                e.reason]);
    return text;
  }
}

// ------------------------------------------------------------ send helpers
static void CDRecordSend(NSString *channelID) {
  if (!channelID.length) return;
  CDLastSendAt = NSDate.date;
  CDLastSendChannel = channelID;
}
static BOOL CDIsGifURL(NSString *content) {
  NSString *trimmed = [content stringByTrimmingCharactersInSet:
      NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if (![trimmed hasPrefix:@"http"] || [trimmed containsString:@" "] ||
      [trimmed containsString:@"\n"])
    return NO;
  NSString *lower = trimmed.lowercaseString;
  return [lower containsString:@"tenor.com"] ||
         [lower containsString:@"giphy.com"] ||
         [lower containsString:@".gif"];
}
static NSArray<NSString *> *CDSplitChunks(NSString *content) {
  NSMutableArray *chunks = [NSMutableArray array];
  NSString *rest = content;
  while (rest.length > 2000) {
    NSString *window = [rest substringToIndex:2000];
    NSRange cut = [window rangeOfString:@"\n" options:NSBackwardsSearch];
    if (cut.location == NSNotFound || cut.location < 1000)
      cut = [window rangeOfString:@" " options:NSBackwardsSearch];
    NSUInteger at = (cut.location == NSNotFound || cut.location < 1000)
        ? 2000 : cut.location;
    [chunks addObject:[rest substringToIndex:at]];
    rest = [[rest substringFromIndex:at]
        stringByTrimmingCharactersInSet:
            [NSCharacterSet characterSetWithCharactersInString:@" \n"]];
  }
  if (rest.length) [chunks addObject:rest];
  return chunks;
}
static void CDSendChunk(NSArray<NSString *> *chunks, NSUInteger index,
                        NSString *channelID) {
  if (index >= chunks.count) return;
  CDDiscordAPIRequest(@"POST",
      [NSString stringWithFormat:@"/channels/%@/messages", channelID],
      @{@"content" : chunks[index],
        @"nonce" : [NSString stringWithFormat:@"%lld%lu",
            (long long)(NSDate.date.timeIntervalSince1970 * 1000),
            (unsigned long)index]},
      ^(id json, NSString *error) {
        if (error) {
          CDShowToast([NSString stringWithFormat:
              @"Split message part %lu failed: %@",
              (unsigned long)index + 1, error]);
          return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                      (int64_t)(0.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
          CDSendChunk(chunks, index + 1, channelID);
        });
      });
}
static NSString *CDHandleSplit(NSString *content, NSString *channelID) {
  NSArray<NSString *> *chunks = CDSplitChunks(content);
  if (chunks.count < 2) return nil;
  if (!channelID.length) {
    CDShowToast(@"SplitLargeMessages needs a known channel; sending part 1.");
    return chunks[0];
  }
  CDSendChunk(chunks, 1, channelID);
  CDShowToast([NSString stringWithFormat:@"Sending in %lu parts.",
                 (unsigned long)chunks.count]);
  CDModBump(@"split-large-messages");
  return chunks[0];
}
static void CDNoteRecentChannel(NSString *channelID) {
  if (!channelID.length) return;
  @try {
    NSString *saved = [CDSettings.shared stringForKey:@"cordz.recentChannels"];
    id parsed = saved.length
        ? [NSJSONSerialization JSONObjectWithData:
              [saved dataUsingEncoding:NSUTF8StringEncoding] options:0
                                            error:nil]
        : nil;
    NSMutableArray *recent = [parsed isKindOfClass:NSArray.class]
        ? [parsed mutableCopy] : [NSMutableArray array];
    NSMutableArray *kept = [NSMutableArray array];
    for (NSDictionary *entry in recent)
      if (![CDStr(entry[@"id"]) isEqualToString:channelID])
        [kept addObject:entry];
    NSString *name = CDStr(CDCacheChannel(channelID)[@"name"]) ?: @"";
    [kept insertObject:@{@"id" : channelID, @"name" : name} atIndex:0];
    while (kept.count > 8) [kept removeLastObject];
    NSData *data = [NSJSONSerialization dataWithJSONObject:kept options:0
                                                     error:nil];
    if (data)
      [CDSettings.shared setString:[[NSString alloc] initWithData:data
          encoding:NSUTF8StringEncoding] forKey:@"cordz.recentChannels"];
  } @catch (NSException *e) {
    CDModLog([NSString stringWithFormat:@"recent channel failed: %@",
                e.reason]);
  }
}
static NSArray *CDRecentChannels(void) {
  NSString *saved = [CDSettings.shared stringForKey:@"cordz.recentChannels"];
  id parsed = saved.length
      ? [NSJSONSerialization JSONObjectWithData:
            [saved dataUsingEncoding:NSUTF8StringEncoding] options:0
                                          error:nil]
      : nil;
  return [parsed isKindOfClass:NSArray.class] ? parsed : @[];
}
static void CDLoadingQuote(void) {
  if (!CDModOn(@"loading-quotes")) return;
  NSArray<NSString *> *quotes = CDRuleLines(@"loading-quotes");
  if (!quotes.count)
    quotes = @[ @"Loading your servers...", @"Warming up the gateway...",
                @"Fetching fresh messages...", @"Polishing the pink...",
                @"Almost there..." ];
  NSInteger index = [[CDSettings.shared
      stringForKey:@"cordz.loadingQuote.index"] integerValue];
  [CDSettings.shared setString:[NSString stringWithFormat:@"%ld",
      (long)index + 1] forKey:@"cordz.loadingQuote.index"];
  CDShowToast(quotes[index % (NSInteger)quotes.count]);
  CDModBump(@"loading-quotes");
}

// ---------------------------------------------------------- built-in commands
static BOOL CDCommandGate(NSString *modID, NSString *displayName) {
  if (CDModOn(modID)) return YES;
  CDShowToast([NSString stringWithFormat:
      @"Enable %@ in Cordz plugins first.", displayName]);
  return NO;
}
static NSDictionary *CDResolveUser(NSString *argument) {
  NSString *name = [[argument stringByTrimmingCharactersInSet:
      NSCharacterSet.whitespaceCharacterSet]
      stringByReplacingOccurrencesOfString:@"@" withString:@""];
  if (!name.length) return nil;
  NSString *uid = CDUserIDForUsername(name);
  if (uid) return CDCacheUser(uid);
  if ([name rangeOfCharacterFromSet:
          NSCharacterSet.decimalDigitCharacterSet.invertedSet].location ==
      NSNotFound)
    return CDCacheUser(name) ?: @{@"id" : name, @"username" : name};
  for (NSDictionary *user in CDStoreUsers().allValues)
    if ([CDStr(user[@"global_name"]).lowercaseString
            isEqualToString:name.lowercaseString])
      return user;
  return nil;
}
static NSDictionary *CDLastMessage(NSString *channelID,
                                   BOOL (^match)(NSDictionary *message)) {
  NSDictionary *best = nil;
  for (NSDictionary *message in CDStoreMessages().allValues) {
    if (channelID && ![CDStr(message[@"channel_id"]) isEqualToString:channelID])
      continue;
    if (match && !match(message)) continue;
    NSString *mid = CDStr(message[@"id"]) ?: @"";
    NSString *bestID = CDStr(best[@"id"]) ?: @"";
    if (!best || mid.length > bestID.length ||
        (mid.length == bestID.length &&
         [mid compare:bestID] == NSOrderedDescending))
      best = message;
  }
  return best;
}
static NSMutableArray *CDLoadJSONList(NSString *key) {
  NSString *saved = [CDSettings.shared stringForKey:key];
  id parsed = saved.length
      ? [NSJSONSerialization JSONObjectWithData:
            [saved dataUsingEncoding:NSUTF8StringEncoding] options:0
                                          error:nil]
      : nil;
  return [parsed isKindOfClass:NSArray.class] ? [parsed mutableCopy]
                                               : [NSMutableArray array];
}
static void CDSaveJSONList(NSString *key, NSArray *list) {
  NSData *data = [NSJSONSerialization dataWithJSONObject:list options:0
                                                   error:nil];
  if (data)
    [CDSettings.shared setString:[[NSString alloc] initWithData:data
        encoding:NSUTF8StringEncoding] forKey:key];
}
static NSString *CDOnlineFriendsText(void) {
  NSMutableArray *names = [NSMutableArray array];
  NSUInteger friends = 0;
  for (NSDictionary *rel in CDRelationshipsList) {
    if ([rel[@"type"] integerValue] != 1) continue;
    friends++;
    NSDictionary *presence = CDCachePresence(CDStr(rel[@"user"][@"id"]));
    NSString *status = CDStr(presence[@"status"]);
    if (status.length && ![status isEqualToString:@"offline"] &&
        ![status isEqualToString:@"invisible"])
      [names addObject:[NSString stringWithFormat:@"%@ (%@)",
          CDStr(rel[@"user"][@"username"]) ?: @"friend", status]];
  }
  return [NSString stringWithFormat:
      @"%lu of %lu friends online (from cached presences).\n\n%@",
      (unsigned long)names.count, (unsigned long)friends,
      names.count ? [names componentsJoinedByString:@"\n"]
                  : @"Nobody cached as online yet."];
}
static NSString *CDServersText(void) {
  NSMutableArray *names = [NSMutableArray array];
  for (NSDictionary *guild in CDCacheGuilds())
    [names addObject:CDStr(guild[@"name"]) ?: CDStr(guild[@"id"]) ?: @"?"];
  [names sortUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
  return [NSString stringWithFormat:@"You are in %lu servers.\n\n%@",
      (unsigned long)names.count,
      names.count ? [names componentsJoinedByString:@"\n"]
                  : @"No servers cached yet."];
}
static NSString *CDRoleMembersText(NSDictionary *guild, NSArray *members) {
  if (!guild) return @"Open a server channel first.";
  NSMutableDictionary *byRole = [NSMutableDictionary dictionary];
  for (NSDictionary *member in members ?: @[]) {
    NSString *name = CDStr(member[@"nick"]) ?:
        CDStr(member[@"user"][@"username"]) ?: @"?";
    for (NSString *roleID in member[@"roles"] ?: @[]) {
      NSMutableArray *list = byRole[roleID] ?: [NSMutableArray array];
      [list addObject:name];
      byRole[roleID] = list;
    }
  }
  NSMutableString *out = [NSMutableString stringWithFormat:
      @"%@ - %lu members known\n\n", CDStr(guild[@"name"]) ?: @"Server",
      (unsigned long)members.count];
  NSArray *roles = [(guild[@"roles"] ?: @[])
      sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a,
                                                     NSDictionary *b) {
        return [@([b[@"position"] integerValue])
            compare:@([a[@"position"] integerValue])];
      }];
  for (NSDictionary *role in roles) {
    if (CDIsSyntheticRole(role)) continue;
    NSArray *names = byRole[CDStr(role[@"id"])] ?: @[];
    if (!names.count) continue;
    NSArray *shown = names.count > 20
        ? [names subarrayWithRange:NSMakeRange(0, 20)] : names;
    [out appendFormat:@"%@ (%lu): %@%@\n", CDStr(role[@"name"]) ?: @"role",
         (unsigned long)names.count, [shown componentsJoinedByString:@", "],
         names.count > 20 ? @", ..." : @""];
    if (out.length > 6000) break;
  }
  return out;
}
static NSArray *CDCachedGuildMembers(NSString *guildID) {
  NSMutableArray *members = [NSMutableArray array];
  NSString *prefix = [guildID stringByAppendingString:@":"];
  for (NSString *key in CDStoreMembers())
    if ([key hasPrefix:prefix]) [members addObject:CDStoreMembers()[key]];
  return members;
}
static void CDRegisterCordzCommands(void) {
  // Built-ins register under owner "cordz" at install; an astral plugin
  // registering the same name later overwrites the built-in (plugin wins).
  CDRegisterCommand(@"cordz", @"pin", @"Pin the last message here (local)",
      ^(NSString *args) {
    if (!CDCommandGate(@"personal-pins", @"PersonalPins")) return;
    NSDictionary *message = CDLastMessage(CDCurrentChannel, nil);
    if (!message) {
      CDShowToast(@"No cached message in this channel yet.");
      return;
    }
    NSMutableArray *pins = CDLoadJSONList(@"cordz.personal-pins");
    [pins insertObject:@{@"id" : CDStr(message[@"id"]) ?: @"",
        @"channel" : CDStr(message[@"channel_id"]) ?: @"",
        @"author" : CDStr(message[@"author"][@"username"]) ?: @"unknown",
        @"content" : CDStr(message[@"content"]) ?: @""} atIndex:0];
    while (pins.count > 100) [pins removeLastObject];
    CDSaveJSONList(@"cordz.personal-pins", pins);
    CDShowToast(@"Pinned locally. /pins lists them.");
    CDModBump(@"personal-pins");
  });
  CDRegisterCommand(@"cordz", @"pins", @"List your local pins",
      ^(NSString *args) {
    if (!CDCommandGate(@"personal-pins", @"PersonalPins")) return;
    NSArray *pins = CDLoadJSONList(@"cordz.personal-pins");
    if (!pins.count) {
      CDShowInfoSheet(@"Personal pins", @"No pins yet. /pin saves the last "
                                        @"message in a channel.");
      return;
    }
    NSMutableString *out = [NSMutableString string];
    for (NSDictionary *pin in pins)
      [out appendFormat:@"%@: %@\n\n", pin[@"author"], pin[@"content"]];
    CDShowInfoSheet(@"Personal pins", out);
    CDModBump(@"personal-pins");
  });
  CDRegisterCommand(@"cordz", @"reviews", @"ReviewDB reviews for a user",
      ^(NSString *args) {
    if (!CDCommandGate(@"review-db", @"ReviewDB")) return;
    NSDictionary *user = CDResolveUser(args);
    NSString *uid = CDStr(user[@"id"]);
    if (!uid) {
      CDShowToast(@"Usage: /reviews <username>");
      return;
    }
    NSString *url = [NSString stringWithFormat:
        @"https://manti.vendicated.dev/api/reviewdb/users/%@/reviews", uid];
    CDNetRequest(@"GET", url, nil, nil,
        ^(NSString *text, NSInteger status, id json, NSString *error) {
          NSArray *reviews = [json isKindOfClass:NSDictionary.class]
              ? json[@"reviews"] : nil;
          if (![reviews isKindOfClass:NSArray.class] || !reviews.count) {
            CDShowInfoSheet(@"ReviewDB", error ?:
                @"No reviews found for that user.");
            return;
          }
          NSMutableString *out = [NSMutableString string];
          for (NSDictionary *review in reviews) {
            [out appendFormat:@"%@: %@\n\n",
                CDStr(review[@"sender"][@"username"]) ?: @"someone",
                CDStr(review[@"comment"]) ?: @""];
            if (out.length > 5000) break;
          }
          CDShowInfoSheet([NSString stringWithFormat:@"Reviews for %@",
                              CDStr(user[@"username"]) ?: uid], out);
          CDModBump(@"review-db");
        });
  });
  CDRegisterCommand(@"cordz", @"savevoice", @"Save the last voice message",
      ^(NSString *args) {
    if (!CDCommandGate(@"voice-download", @"VoiceDownload")) return;
    NSDictionary *message = CDLastMessage(CDCurrentChannel,
        ^BOOL(NSDictionary *candidate) {
          for (NSDictionary *attachment in candidate[@"attachments"] ?: @[]) {
            NSString *type = CDStr(attachment[@"content_type"]) ?: @"";
            NSString *name = CDStr(attachment[@"filename"]).lowercaseString
                ?: @"";
            if ([type hasPrefix:@"audio/"] || [name hasSuffix:@".ogg"] ||
                [name hasSuffix:@".mp3"] || [name hasSuffix:@".m4a"] ||
                [name hasSuffix:@".wav"])
              return YES;
          }
          return NO;
        });
    NSDictionary *attachment = nil;
    for (NSDictionary *candidate in message[@"attachments"] ?: @[])
      if ([CDStr(candidate[@"content_type"]) hasPrefix:@"audio/"] ||
          [CDStr(candidate[@"filename"]).lowercaseString hasSuffix:@".ogg"])
        attachment = candidate;
    if (!attachment) attachment = [message[@"attachments"] firstObject];
    NSString *url = CDStr(attachment[@"url"]);
    if (!url.length) {
      CDShowToast(@"No voice message cached in this channel.");
      return;
    }
    NSString *filename = CDStr(attachment[@"filename"]) ?: @"voice.ogg";
    [[[NSURLSession sharedSession] dataTaskWithURL:[NSURL URLWithString:url]
        completionHandler:^(NSData *data, NSURLResponse *response,
                            NSError *error) {
          dispatch_async(dispatch_get_main_queue(), ^{
            if (!data || error) {
              CDShowToast(@"Voice download failed.");
              return;
            }
            NSString *dir = [NSSearchPathForDirectoriesInDomains(
                NSDocumentDirectory, NSUserDomainMask, YES)[0]
                stringByAppendingPathComponent:@"CordzVoice"];
            [NSFileManager.defaultManager createDirectoryAtPath:dir
                withIntermediateDirectories:YES attributes:nil error:nil];
            NSString *path = [dir stringByAppendingPathComponent:filename];
            if ([data writeToFile:path atomically:YES]) {
              CDShowToast([NSString stringWithFormat:
                  @"Saved to Documents/CordzVoice/%@", filename]);
              CDModBump(@"voice-download");
            } else {
              CDShowToast(@"Could not save the voice file.");
            }
          });
        }] resume];
  });
  CDRegisterCommand(@"cordz", @"cloneemoji", @"Clone a custom emoji",
      ^(NSString *args) {
    if (!CDCommandGate(@"expression-manager", @"ExpressionManager")) return;
    NSString *source = args.length ? args
        : CDStr(CDLastMessage(CDCurrentChannel, nil)[@"content"]) ?: @"";
    NSRegularExpression *regex = [NSRegularExpression
        regularExpressionWithPattern:@"<(a?):([A-Za-z0-9_]+):(\\d+)>"
        options:0 error:nil];
    NSTextCheckingResult *match = [regex firstMatchInString:source options:0
        range:NSMakeRange(0, source.length)];
    NSString *rules = [CDSettings.shared
        stringForKey:@"cordz.mod.expression-manager.rules"];
    NSString *guildID = [[rules componentsSeparatedByCharactersInSet:
        NSCharacterSet.decimalDigitCharacterSet.invertedSet]
        componentsJoinedByString:@""];
    if (!match || !guildID.length) {
      CDShowToast(@"Set your server ID in ExpressionManager settings, then "
                  @"/cloneemoji <custom emoji>.");
      return;
    }
    NSString *name = [source substringWithRange:[match rangeAtIndex:2]];
    NSString *emojiID = [source substringWithRange:[match rangeAtIndex:3]];
    BOOL animated = [match rangeAtIndex:1].length > 0;
    NSString *url = [NSString stringWithFormat:
        @"https://cdn.discordapp.com/emojis/%@.%@", emojiID,
        animated ? @"gif" : @"png"];
    [[[NSURLSession sharedSession] dataTaskWithURL:[NSURL URLWithString:url]
        completionHandler:^(NSData *data, NSURLResponse *response,
                            NSError *error) {
          if (!data) {
            dispatch_async(dispatch_get_main_queue(), ^{
              CDShowToast(@"Emoji download failed.");
            });
            return;
          }
          CDDiscordAPIRequest(@"POST",
              [NSString stringWithFormat:@"/guilds/%@/emojis", guildID],
              @{@"name" : name,
                @"image" : [NSString stringWithFormat:@"data:image/%@;base64,%@",
                    animated ? @"gif" : @"png",
                    [data base64EncodedStringWithOptions:0]]},
              ^(id json, NSString *apiError) {
                CDShowToast(apiError ?: @"Emoji cloned to your server.");
                if (!apiError) CDModBump(@"expression-manager");
              });
        }] resume];
  });
  CDRegisterCommand(@"cordz", @"copyemoji", @"Copy emoji markdown",
      ^(NSString *args) {
    if (!CDCommandGate(@"copy-emoji-markdown", @"CopyEmojiMarkdown")) return;
    NSString *source = args.length ? args
        : CDStr(CDLastMessage(CDCurrentChannel, nil)[@"content"]) ?: @"";
    NSRegularExpression *regex = [NSRegularExpression
        regularExpressionWithPattern:@"<a?:[A-Za-z0-9_]+:\\d+>"
        options:0 error:nil];
    NSTextCheckingResult *match = [regex firstMatchInString:source options:0
        range:NSMakeRange(0, source.length)];
    NSString *copied = match ? [source substringWithRange:match.range]
                             : [source stringByTrimmingCharactersInSet:
                                   NSCharacterSet.whitespaceCharacterSet];
    if (!copied.length) {
      CDShowToast(@"Usage: /copyemoji <emoji>");
      return;
    }
    CDCopyToPasteboard(copied);
    CDShowToast(@"Emoji markdown copied.");
    CDModBump(@"copy-emoji-markdown");
  });
  CDRegisterCommand(@"cordz", @"mention", @"Insert a mention",
      ^(NSString *args) {
    if (!CDCommandGate(@"quick-mention", @"QuickMention")) return;
    NSDictionary *user = CDResolveUser(args);
    NSString *uid = CDStr(user[@"id"]);
    if (!uid) {
      CDShowToast(@"Usage: /mention <username> (cached users only)");
      return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                  (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
      CDComposerInsertText([NSString stringWithFormat:@"<@%@>", uid]);
    });
    CDModBump(@"quick-mention");
  });
  CDRegisterCommand(@"cordz", @"status", @"Set a custom status preset",
      ^(NSString *args) {
    if (!CDCommandGate(@"custom-status-presets", @"CustomStatusPresets"))
      return;
    NSString *name = [args stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceCharacterSet];
    if ([name.lowercaseString isEqualToString:@"clear"]) {
      CDCustomStatus = nil;
      CDSendMergedPresence();
      CDShowToast(@"Custom status cleared.");
      CDModBump(@"custom-status-presets");
      return;
    }
    NSDictionary *presets = CDRulesFor(@"custom-status-presets");
    NSString *text = presets[name.lowercaseString];
    if (!text.length) {
      CDShowToast(presets.count
          ? [NSString stringWithFormat:@"Presets: %@",
                [presets.allKeys componentsJoinedByString:@", "]]
          : @"Add presets in the gear editor as name=status text lines.");
      return;
    }
    CDCustomStatus = text;
    CDSendMergedPresence();
    CDShowToast([NSString stringWithFormat:@"Status: %@", text]);
    CDModBump(@"custom-status-presets");
  });
  CDRegisterCommand(@"cordz", @"readall", @"Mark everything read",
      ^(NSString *args) {
    if (!CDCommandGate(@"read-all-notifications-button",
                       @"ReadAllNotificationsButton"))
      return;
    NSMutableArray *states = [NSMutableArray array];
    for (NSString *cid in CDStoreChannels()) {
      NSString *last = CDStr(CDStoreChannels()[cid][@"last_message_id"]);
      if (last.length && states.count < 100)
        [states addObject:@{@"channel_id" : cid, @"message_id" : last,
                            @"read_state_type" : @0}];
    }
    if (!states.count) {
      CDShowToast(@"No cached channels with messages yet.");
      return;
    }
    CDDiscordAPIRequest(@"POST", @"/users/@me/read-states/ack-bulk",
        @{@"read_states" : states}, ^(id json, NSString *error) {
          if (!error) {
            CDShowToast([NSString stringWithFormat:
                @"Marked %lu channels read.", (unsigned long)states.count]);
            CDModBump(@"read-all-notifications-button");
            return;
          }
          // Fallback: per-channel ack, capped.
          __block NSUInteger done = 0;
          NSUInteger cap = MIN(states.count, (NSUInteger)20);
          for (NSUInteger i = 0; i < cap; i++) {
            NSDictionary *state = states[i];
            CDDiscordAPIRequest(@"POST",
                [NSString stringWithFormat:@"/channels/%@/messages/%@/ack",
                    state[@"channel_id"], state[@"message_id"]],
                @{@"token" : NSNull.null}, ^(id result, NSString *ackError) {
                  if (!ackError && ++done == 1) {
                    CDShowToast(@"Marked channels read.");
                    CDModBump(@"read-all-notifications-button");
                  }
                });
          }
        });
  });
  CDRegisterCommand(@"cordz", @"search", @"Search with operators",
      ^(NSString *args) {
    if (!CDCommandGate(@"better-search", @"BetterSearch")) return;
    NSMutableArray *terms = [NSMutableArray array];
    NSString *from = nil, *has = nil, *inChannel = nil;
    for (NSString *token in [args componentsSeparatedByString:@" "]) {
      if ([token hasPrefix:@"from:"]) from = [token substringFromIndex:5];
      else if ([token hasPrefix:@"has:"]) has = [token substringFromIndex:4];
      else if ([token hasPrefix:@"in:"]) inChannel = [token substringFromIndex:3];
      else if (token.length) [terms addObject:token];
    }
    NSString *channelID = CDCurrentChannel;
    if (inChannel.length) {
      if (CDCacheChannel(inChannel)) channelID = inChannel;
      else
        for (NSString *cid in CDStoreChannels())
          if ([CDStr(CDStoreChannels()[cid][@"name"]).lowercaseString
                  isEqualToString:inChannel.lowercaseString])
            channelID = cid;
    }
    NSString *guildID = CDCacheChannelGuild(channelID);
    NSMutableArray *query = [NSMutableArray array];
    if (terms.count)
      [query addObject:[NSString stringWithFormat:@"content=%@",
          [[terms componentsJoinedByString:@" "]
              stringByAddingPercentEncodingWithAllowedCharacters:
                  NSCharacterSet.URLQueryAllowedCharacterSet]]];
    if (from.length) {
      NSString *uid = CDStr(CDResolveUser(from)[@"id"]);
      if (uid) [query addObject:[@"author_id=" stringByAppendingString:uid]];
    }
    if (has.length)
      [query addObject:[@"has=" stringByAppendingString:has]];
    NSString *base = guildID
        ? [NSString stringWithFormat:@"/guilds/%@/messages/search", guildID]
        : [NSString stringWithFormat:@"/channels/%@/messages/search",
              channelID ?: @""];
    NSString *path = query.count
        ? [base stringByAppendingFormat:@"?%@",
              [query componentsJoinedByString:@"&"]]
        : base;
    CDDiscordAPIRequest(@"GET", path, nil, ^(id json, NSString *error) {
      NSArray *groups = [json isKindOfClass:NSDictionary.class]
          ? json[@"messages"] : nil;
      if (error || ![groups isKindOfClass:NSArray.class] || !groups.count) {
        CDShowInfoSheet(@"Search", error ?: @"No results.");
        return;
      }
      NSMutableString *out = [NSMutableString string];
      NSUInteger shown = 0;
      for (NSArray *group in groups)
        for (NSDictionary *message in group ?: @[]) {
          if (![message isKindOfClass:NSDictionary.class]) continue;
          [out appendFormat:@"%@: %@\n\n",
              CDStr(message[@"author"][@"username"]) ?: @"?",
              CDStr(message[@"content"]) ?: @""];
          if (++shown >= 15 || out.length > 5000) break;
        }
      CDShowInfoSheet(@"Search results", out.length ? out : @"No results.");
      CDModBump(@"better-search");
    });
  });
  CDRegisterCommand(@"cordz", @"favmedia", @"Save or insert favorite media",
      ^(NSString *args) {
    if (!CDCommandGate(@"favorite-media", @"FavoriteMedia")) return;
    NSString *url = [args stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceCharacterSet];
    NSMutableArray *favorites = CDLoadJSONList(@"cordz.favorite-media");
    if (url.length) {
      if (![favorites containsObject:url]) [favorites addObject:url];
      CDSaveJSONList(@"cordz.favorite-media", favorites);
      CDShowToast(@"Saved to favorite media.");
      CDModBump(@"favorite-media");
      return;
    }
    if (!favorites.count) {
      CDShowInfoSheet(@"Favorite media", @"Nothing saved. /favmedia <url> "
                                         @"saves one.");
      return;
    }
    NSArray *shown = favorites.count > 20
        ? [favorites subarrayWithRange:NSMakeRange(0, 20)] : favorites;
    CDShowActionSheet(@"Favorite media", shown, ^(NSInteger index) {
      if (index < 0 || index >= (NSInteger)shown.count) return;
      CDComposerInsertText(shown[index]);
      CDModBump(@"favorite-media");
    });
  });
  CDRegisterCommand(@"cordz", @"onlinefriends", @"Who is online",
      ^(NSString *args) {
    if (!CDCommandGate(@"online-friend-count", @"OnlineFriendCount")) return;
    CDShowInfoSheet(@"Online friends", CDOnlineFriendsText());
    CDModBump(@"online-friend-count");
  });
  CDRegisterCommand(@"cordz", @"servers", @"Server count and names",
      ^(NSString *args) {
    if (!CDCommandGate(@"server-counter", @"ServerCounter")) return;
    CDShowInfoSheet(@"Servers", CDServersText());
    CDModBump(@"server-counter");
  });
  CDRegisterCommand(@"cordz", @"avatar", @"View a user's avatar",
      ^(NSString *args) {
    if (!CDCommandGate(@"view-icons", @"ViewIcons")) return;
    NSDictionary *user = CDResolveUser(args);
    NSString *uid = CDStr(user[@"id"]);
    if (!uid) {
      CDShowToast(@"Usage: /avatar <username>");
      return;
    }
    NSString *hash = CDStr(user[@"avatar"]);
    NSString *url = hash.length
        ? [NSString stringWithFormat:
              @"https://cdn.discordapp.com/avatars/%@/%@.%@?size=1024", uid,
              hash, [hash hasPrefix:@"a_"] ? @"gif" : @"png"]
        : [NSString stringWithFormat:
              @"https://cdn.discordapp.com/embed/avatars/%llu.png",
              (uid.longLongValue >> 22) % 6];
    NSString *banner = CDStr(user[@"banner"]);
    NSString *title = CDStr(user[@"username"]) ?: uid;
    if (banner.length)
      title = [title stringByAppendingString:@" (has a banner)"];
    CDShowImageViewer(nil, url, title);
    CDModBump(@"view-icons");
  });
  CDRegisterCommand(@"cordz", @"zoom", @"Zoom the last image here",
      ^(NSString *args) {
    if (!CDCommandGate(@"image-zoom", @"ImageZoom")) return;
    NSDictionary *message = CDLastMessage(CDCurrentChannel,
        ^BOOL(NSDictionary *candidate) {
          for (NSDictionary *attachment in candidate[@"attachments"] ?: @[])
            if ([CDStr(attachment[@"content_type"]) hasPrefix:@"image/"] ||
                attachment[@"width"])
              return YES;
          for (NSDictionary *embed in candidate[@"embeds"] ?: @[])
            if (CDStr(embed[@"image"][@"url"]) ||
                CDStr(embed[@"thumbnail"][@"url"]))
              return YES;
          return NO;
        });
    NSString *url = nil;
    for (NSDictionary *attachment in message[@"attachments"] ?: @[])
      url = CDStr(attachment[@"url"]) ?: url;
    if (!url)
      for (NSDictionary *embed in message[@"embeds"] ?: @[])
        url = CDStr(embed[@"image"][@"url"]) ?:
            CDStr(embed[@"thumbnail"][@"url"]) ?: url;
    if (!url.length) {
      CDShowToast(@"No image cached in this channel.");
      return;
    }
    CDShowImageViewer(nil, url, @"Image");
    CDModBump(@"image-zoom");
  });
  CDRegisterCommand(@"cordz", @"perms", @"Roles and permissions",
      ^(NSString *args) {
    if (!CDCommandGate(@"permissions-viewer", @"PermissionsViewer")) return;
    NSString *guildID = CDCacheChannelGuild(CDCurrentChannel);
    NSDictionary *guild = CDCacheGuild(guildID);
    NSDictionary *user = args.length ? CDResolveUser(args) : CDMeUser;
    NSString *uid = CDStr(user[@"id"]);
    NSDictionary *member = CDCacheMember(guildID, uid);
    if (!guild || !uid) {
      CDShowToast(@"Open a server channel first.");
      return;
    }
    unsigned long long total = 0;
    NSMutableString *out = [NSMutableString stringWithFormat:
        @"%@ in %@\n\nRoles:\n", CDStr(user[@"username"]) ?: uid,
        CDStr(guild[@"name"]) ?: @"server"];
    for (NSDictionary *role in guild[@"roles"] ?: @[]) {
      BOOL mine = [CDStr(role[@"id"]) isEqualToString:guildID] ||
          [member[@"roles"] containsObject:role[@"id"]];
      if (!mine || CDIsSyntheticRole(role)) continue;
      total |= CDPermBits(role[@"permissions"]);
      [out appendFormat:@"- %@\n", CDStr(role[@"name"]) ?: @"role"];
    }
    if ([CDStr(guild[@"owner_id"]) isEqualToString:uid])
      [out appendString:@"\nServer owner.\n"];
    NSDictionary *names = @{
        @0x8 : @"Administrator", @0x20 : @"Manage Server",
        @0x10 : @"Manage Channels", @0x10000000 : @"Manage Roles",
        @0x2000 : @"Manage Messages", @0x2 : @"Kick Members",
        @0x4 : @"Ban Members", @0x100000000LL : @"Moderate Members",
        @0x800 : @"Send Messages", @0x100000 : @"Connect",
        @0x200000 : @"Speak", @0x400 : @"View Channel"};
    [out appendString:@"\nPermissions:\n"];
    for (NSNumber *bit in names)
      if (total & bit.unsignedLongLongValue)
        [out appendFormat:@"- %@\n", names[bit]];
    [out appendFormat:@"\nBitfield: %llu", total];
    CDShowInfoSheet(@"Permissions", out);
    CDModBump(@"permissions-viewer");
  });
  CDRegisterCommand(@"cordz", @"relationships", @"Your relationships",
      ^(NSString *args) {
    if (!CDCommandGate(@"implicit-relationships", @"ImplicitRelationships"))
      return;
    NSMutableString *out = [NSMutableString string];
    NSDictionary *labels = @{@1 : @"Friends", @2 : @"Blocked",
                             @3 : @"Incoming", @4 : @"Outgoing"};
    for (NSNumber *type in @[ @1, @3, @4, @2 ]) {
      NSMutableArray *names = [NSMutableArray array];
      for (NSDictionary *rel in CDRelationshipsList)
        if ([rel[@"type"] integerValue] == type.integerValue)
          [names addObject:CDStr(rel[@"user"][@"username"]) ?: @"?"];
      [out appendFormat:@"%@ (%lu): %@\n\n", labels[type],
           (unsigned long)names.count,
           names.count ? [names componentsJoinedByString:@", "] : @"none"];
    }
    CDShowInfoSheet(@"Relationships",
        CDRelationshipsList.count ? out : @"Nothing cached yet.");
    CDModBump(@"implicit-relationships");
  });
  CDRegisterCommand(@"cordz", @"connections", @"A user's connections",
      ^(NSString *args) {
    if (!CDCommandGate(@"show-connections", @"ShowConnections")) return;
    NSDictionary *user = CDResolveUser(args);
    NSString *uid = CDStr(user[@"id"]);
    if (!uid) {
      CDShowToast(@"Usage: /connections <username>");
      return;
    }
    CDDiscordAPIRequest(@"GET",
        [NSString stringWithFormat:@"/users/%@/profile", uid], nil,
        ^(id json, NSString *error) {
          NSArray *accounts = [json isKindOfClass:NSDictionary.class]
              ? json[@"connected_accounts"] : nil;
          if (error || ![accounts isKindOfClass:NSArray.class] ||
              !accounts.count) {
            CDShowInfoSheet(@"Connections",
                error ?: @"No public connections.");
            return;
          }
          NSMutableString *out = [NSMutableString string];
          for (NSDictionary *account in accounts)
            [out appendFormat:@"- %@: %@\n", CDStr(account[@"type"]) ?: @"?",
                 CDStr(account[@"name"]) ?: @"?"];
          CDShowInfoSheet([NSString stringWithFormat:@"Connections for %@",
                              CDStr(user[@"username"]) ?: uid], out);
          CDModBump(@"show-connections");
        });
  });
  CDRegisterCommand(@"cordz", @"usrbg", @"USRBG banner for a user",
      ^(NSString *args) {
    if (!CDCommandGate(@"usrbg", @"USRBG")) return;
    NSDictionary *user = CDResolveUser(args);
    NSString *uid = CDStr(user[@"id"]);
    if (!uid) {
      CDShowToast(@"Usage: /usrbg <username>");
      return;
    }
    NSString *url = [NSString stringWithFormat:
        @"https://usrbg.is-hardly.online/users/%@", uid];
    CDNetRequest(@"GET", url, nil, nil,
        ^(NSString *text, NSInteger status, id json, NSString *error) {
          NSString *image = nil;
          if ([json isKindOfClass:NSDictionary.class]) {
            image = CDStr(json[@"url"]) ?: CDStr(json[@"image"]);
            NSString *img = CDStr(json[@"img"]);
            if (!image.length && img.length)
              image = [NSString stringWithFormat:
                  @"https://usrbg.is-hardly.online/backgrounds/%@/%@",
                  uid, img];
          }
          if (!image.length) {
            CDShowToast(@"No USRBG banner for that user.");
            return;
          }
          CDShowImageViewer(nil, image,
              [NSString stringWithFormat:@"USRBG - %@",
                  CDStr(user[@"username"]) ?: uid]);
          CDModBump(@"usrbg");
        });
  });
  CDRegisterCommand(@"cordz", @"roles", @"Members grouped by role",
      ^(NSString *args) {
    if (!CDCommandGate(@"role-members", @"RoleMembers")) return;
    NSString *guildID = CDCacheChannelGuild(CDCurrentChannel);
    NSDictionary *guild = CDCacheGuild(guildID);
    if (!guild) {
      CDShowToast(@"Open a server channel first.");
      return;
    }
    CDDiscordAPIRequest(@"GET",
        [NSString stringWithFormat:@"/guilds/%@/members?limit=1000", guildID],
        nil, ^(id json, NSString *error) {
          NSArray *members = [json isKindOfClass:NSArray.class] &&
                  [json count]
              ? json : CDCachedGuildMembers(guildID);
          CDShowInfoSheet(@"Role members",
              CDRoleMembersText(guild, members));
          CDModBump(@"role-members");
        });
  });
  CDRegisterCommand(@"cordz", @"pindm", @"Pin or unpin a DM",
      ^(NSString *args) {
    if (!CDCommandGate(@"pin-dms", @"PinDMs")) return;
    NSString *name = [args stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceCharacterSet];
    if (!name.length) {
      CDShowToast(@"Usage: /pindm <username>");
      return;
    }
    NSMutableArray *lines = [CDRuleLines(@"pin-dms") mutableCopy];
    BOOL removed = NO;
    for (NSString *line in [lines copy])
      if ([line.lowercaseString isEqualToString:name.lowercaseString]) {
        [lines removeObject:line];
        removed = YES;
      }
    if (!removed) [lines addObject:name];
    [CDSettings.shared setString:[lines componentsJoinedByString:@"\n"]
                          forKey:@"cordz.mod.pin-dms.rules"];
    CDShowToast(removed ? @"DM unpinned." : @"DM pinned.");
    CDModsApply();
    CDModBump(@"pin-dms");
  });
  CDRegisterCommand(@"cordz", @"hidemedia", @"Hide media on the last message",
      ^(NSString *args) {
    if (!CDCommandGate(@"hide-media", @"HideMedia")) return;
    NSDictionary *message = CDLastMessage(CDCurrentChannel,
        ^BOOL(NSDictionary *candidate) {
          return [candidate[@"attachments"] count] > 0 ||
                 [candidate[@"embeds"] count] > 0;
        });
    NSString *mid = CDStr(message[@"id"]);
    if (!mid) {
      CDShowToast(@"No media message cached in this channel.");
      return;
    }
    [CDHiddenMedia() addObject:mid];
    CDSaveHiddenMedia();
    CDShowToast(@"Media hidden; it applies when the channel reloads.");
    CDModsApply();
    CDModBump(@"hide-media");
  });
  CDRegisterCommand(@"cordz", @"addattachment",
      @"Add a file to your last message", ^(NSString *args) {
    if (!CDCommandGate(@"add-attachments", @"AddAttachments")) return;
    NSString *me = CDStr(CDMeUser[@"id"]);
    NSDictionary *message = CDLastMessage(CDCurrentChannel,
        ^BOOL(NSDictionary *candidate) {
          return [CDStr(candidate[@"author"][@"id"]) isEqualToString:me];
        });
    if (!message) {
      CDShowToast(@"No message of yours cached in this channel yet.");
      return;
    }
    CDModsUIPickAttachmentForMessage(message);
    CDModBump(@"add-attachments");
  });
  CDRegisterCommand(@"cordz", @"top", @"Jump to the top",
      ^(NSString *args) {
    if (!CDCommandGate(@"jump-to-top", @"JumpToTop")) return;
    CDModsUIRefreshOverlays();
    CDShowToast(@"Jump to top requested.");
    CDModBump(@"jump-to-top");
  });
}

// ------------------------------------------------------------- gear viewers
static NSString *CDGearTextExtra(NSString *modID) {
  CDEnsureStores();
  if ([modID isEqualToString:@"who-reacted"]) {
    return CDRecentReactors.count
        ? [CDRecentReactors componentsJoinedByString:@"\n"]
        : @"No reactions seen yet this session. New reactions toast with "
          @"who reacted.";
  }
  if ([modID isEqualToString:@"personal-pins"]) {
    NSArray *pins = CDLoadJSONList(@"cordz.personal-pins");
    if (!pins.count)
      return @"No pins yet. Send /pin in a channel to save its last "
             @"message locally; /pins lists them.";
    NSMutableString *out = [NSMutableString string];
    for (NSDictionary *pin in pins)
      [out appendFormat:@"%@: %@\n\n", pin[@"author"], pin[@"content"]];
    return out;
  }
  if ([modID isEqualToString:@"better-folders"]) {
    if (!CDFolders.count)
      return @"No server folders cached yet. They load from your Discord "
             @"settings on connect.";
    NSMutableString *out = [NSMutableString stringWithFormat:
        @"%lu folders\n\n", (unsigned long)CDFolders.count];
    for (NSDictionary *folder in CDFolders) {
      if (![folder isKindOfClass:NSDictionary.class]) continue;
      [out appendFormat:@"%@: %lu servers\n",
           CDStr(folder[@"name"]) ?: @"Unnamed folder",
           (unsigned long)[folder[@"guild_ids"] count]];
    }
    return out;
  }
  if ([modID isEqualToString:@"online-friend-count"])
    return CDOnlineFriendsText();
  if ([modID isEqualToString:@"server-counter"]) return CDServersText();
  if ([modID isEqualToString:@"role-members"]) {
    NSString *guildID = CDCacheChannelGuild(CDCurrentChannel);
    return CDRoleMembersText(CDCacheGuild(guildID),
                             CDCachedGuildMembers(guildID ?: @""));
  }
  if ([modID isEqualToString:@"favorite-media"]) {
    NSArray *favorites = CDLoadJSONList(@"cordz.favorite-media");
    return favorites.count
        ? [favorites componentsJoinedByString:@"\n"]
        : @"Nothing saved. /favmedia <url> saves media; /favmedia inserts "
          @"a saved one.";
  }
  if ([modID isEqualToString:@"channel-tabs"]) {
    NSArray *recent = CDRecentChannels();
    if (!recent.count)
      return @"No recent channels tracked yet. Open a few channels and "
             @"they appear here and in the tab bar.";
    NSMutableString *out = [NSMutableString string];
    for (NSDictionary *entry in recent) {
      NSString *name = CDStr(CDCacheChannel(CDStr(entry[@"id"]))[@"name"]) ?:
          CDStr(entry[@"name"]);
      [out appendFormat:@"#%@ (%@)\n", name.length ? name : @"channel",
           entry[@"id"]];
    }
    return out;
  }
  if ([modID isEqualToString:@"custom-status-presets"]) {
    NSDictionary *presets = CDRulesFor(@"custom-status-presets");
    NSMutableString *out = [NSMutableString stringWithFormat:
        @"Current: %@\n\nPresets (name=status text, one per line):\n",
        CDCustomStatus ?: @"none"];
    for (NSString *name in presets)
      [out appendFormat:@"%@ = %@\n", name, presets[name]];
    if (!presets.count) [out appendString:@"(none yet)"];
    [out appendString:@"\nUse /status <name> or /status clear."];
    return out;
  }
  if ([modID isEqualToString:@"read-all-notifications-button"]) {
    NSMutableString *out = [NSMutableString stringWithString:
        @"Send /readall in any channel to mark cached channels read.\n\n"
        @"Channels with a known last message:\n"];
    NSUInteger count = 0;
    for (NSString *cid in CDStoreChannels()) {
      NSDictionary *channel = CDStoreChannels()[cid];
      if (!CDStr(channel[@"last_message_id"]).length) continue;
      count++;
      if (count <= 30)
        [out appendFormat:@"#%@\n",
             CDStr(channel[@"name"]) ?: cid];
    }
    [out appendFormat:@"\n%lu channels total.", (unsigned long)count];
    return out;
  }
  if ([modID isEqualToString:@"typing-indicator"] ||
      [modID isEqualToString:@"typing-tweaks"]) {
    NSMutableString *out = [NSMutableString string];
    for (NSString *channelID in CDTyping) {
      NSDictionary *typing = CDTyping[channelID];
      for (NSString *userID in typing) {
        NSDate *at = typing[userID];
        if (-at.timeIntervalSinceNow > 10) continue;
        [out appendFormat:@"%@ typing in #%@\n",
             CDUsernameForID(userID) ?: userID,
             CDStr(CDCacheChannel(channelID)[@"name"]) ?: @"channel"];
      }
    }
    return out.length ? out : @"Nobody is typing right now.";
  }
  if ([modID isEqualToString:@"call-timer"]) {
    if (!CDCallStartedAt) return @"Not in a call right now.";
    NSTimeInterval elapsed = -CDCallStartedAt.timeIntervalSinceNow;
    return [NSString stringWithFormat:@"In call for %dm %ds.",
              (int)(elapsed / 60), (int)elapsed % 60];
  }
  if ([modID isEqualToString:@"hide-media"])
    return [NSString stringWithFormat:
        @"%lu messages have media hidden locally. Send /hidemedia to hide "
        @"the last media message in a channel; it applies on reload.",
        (unsigned long)CDHiddenMedia().count];
  if ([modID isEqualToString:@"split-large-messages"])
    return @"Messages over 2000 characters are split on line/word "
           @"boundaries and the rest send automatically in order. Enable "
           @"the plugin, then just send a long message.";
  return nil;
}
