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

BOOL CDModsObserveGatewaySend(NSString *text) {
  CDEnsureStores();
  [CDSettings.shared bumpCounter:@"gateway.framesSent"];
  if (!text.length) return YES;
  NSDictionary *frame = [NSJSONSerialization
      JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding]
                 options:0 error:nil];
  if (![frame isKindOfClass:NSDictionary.class]) return YES;
  CDDispatchLocalEvent(@"GatewaySend", frame);
  return YES;
}
void CDModsObserveGatewayReceive(NSString *text) {
  CDEnsureStores();
  if (!text.length) return;
  [CDSettings.shared bumpCounter:@"gateway.framesReceived"];
  NSDictionary *frame = [NSJSONSerialization
      JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding]
                 options:0 error:nil];
  if (![frame isKindOfClass:NSDictionary.class]) return;
  if ([frame[@"op"] integerValue] == 0 && [frame[@"t"] isKindOfClass:NSString.class])
    CDIngestDispatch(frame[@"t"], frame[@"d"]);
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
  return result;
}

static BOOL CDIsAnalyticsURL(NSString *url) {
  return [url containsString:@"/science"] ||
         [url containsString:@"sentry"] ||
         [url containsString:@"/analytics"] ||
         [url containsString:@"crash-report"] ||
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
  NSDictionary *payload = @{@"op" : @3,
      @"d" : @{@"since" : NSNull.null, @"activities" : @[ activity ],
               @"status" : @"online", @"afk" : @NO}};
  NSString *signature = [NSString stringWithFormat:@"%@|%@|%@", name, state,
                           details];
  if ([CDPresenceSent[modID] isEqualToString:signature]) return;
  if (CDGatewaySendPayload(payload)) {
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

void CDModsInstall(void) {
  CDEnsureStores();
  [[NSNotificationCenter defaultCenter]
      addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
                   queue:NSOperationQueue.mainQueue
              usingBlock:^(__unused NSNotification *note) {
    CDDispatchLocalEvent(@"AppForeground", @{});
    CDPresenceTick();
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
