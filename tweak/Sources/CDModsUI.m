#import "CDModsInternal.h"
#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

// Hierarchy-scan apply paths for Tier 1 + Tier 2 mods. One capped walk per
// scan tick collects labels/images/buttons, then each enabled mod acts on
// shape-guarded matches only. Originals are stored in associated objects
// and restored when a mod turns off or its match disappears. Nothing here
// touches layout/data-source methods, so scans cannot re-enter layout.

static NSMutableSet *CDFetchedKeys;
static NSDate *CDCallStarted;
static NSString *CDLastPasteboard;
static NSInteger CDLastPasteboardCount = -1;
static NSMutableSet *CDHiddenMediaKeys;
static NSMutableSet *CDRevealedSpoilers;

NSString *CDNowPlayingText(void) {
  @try {
    MPMediaItem *item =
        MPMusicPlayerController.systemMusicPlayer.nowPlayingItem;
    if (!item) return @"";
    NSString *title = item.title ?: @"";
    NSString *artist = item.artist ?: @"";
    if (!title.length) return @"";
    return artist.length
        ? [NSString stringWithFormat:@"%@ by %@", title, artist] : title;
  } @catch (NSException *e) {
    return @"";
  }
}

static NSString *CDOriginalText(UILabel *label) {
  NSString *original = CDAssociated(label, @"orig.text");
  if (!original) {
    original = label.text ?: @"";
    CDSetAssociated(label, @"orig.text", original);
  }
  return original;
}
static void CDLabelSuffix(UILabel *label, NSString *modID, NSString *suffix) {
  NSString *original = CDOriginalText(label);
  NSString *key = [NSString stringWithFormat:@"suffix.%@", modID];
  if ([CDAssociated(label, key) isEqualToString:suffix]) return;
  // Rebuild from original + every active suffix so mods compose.
  NSMutableDictionary *suffixes =
      [CDAssociated(label, @"suffixes") mutableCopy]
          ?: [NSMutableDictionary dictionary];
  if (suffix.length) suffixes[modID] = suffix;
  else [suffixes removeObjectForKey:modID];
  CDSetAssociated(label, @"suffixes", suffixes);
  CDSetAssociated(label, key, suffix);
  NSMutableString *text = [original mutableCopy];
  for (NSString *active in suffixes.allValues)
    [text appendFormat:@" %@", active];
  if (![label.text isEqualToString:text]) label.text = text;
}
static void CDLabelColor(UILabel *label, NSString *modID, UIColor *color) {
  if (!CDAssociated(label, @"orig.color"))
    CDSetAssociated(label, @"orig.color", label.textColor ?: UIColor.whiteColor);
  if (color) label.textColor = color;
  else label.textColor = CDAssociated(label, @"orig.color");
  (void)modID;
}
static BOOL CDLooksLikeUsername(NSString *text) {
  if (!text.length || text.length > 40) return NO;
  if ([text containsString:@"\n"] || [text containsString:@"  "]) return NO;
  return CDUserIDForUsername(text) != nil;
}
static UIColor *CDHashColor(NSString *text) {
  NSUInteger hash = 5381;
  for (NSUInteger i = 0; i < text.length; i++)
    hash = hash * 33 + [text characterAtIndex:i];
  return [UIColor colorWithHue:(hash % 360) / 360.0 saturation:0.65
                    brightness:0.95 alpha:1];
}
static void CDFetchOnce(NSString *key, void (^work)(void)) {
  if (!CDFetchedKeys) CDFetchedKeys = [NSMutableSet set];
  if ([CDFetchedKeys containsObject:key]) return;
  [CDFetchedKeys addObject:key];
  work();
}

// ------------------------------------------------------------- message sheet

static void CDTranslateText(NSString *text) {
  NSString *target = [CDSettings.shared
      stringForKey:@"cordz.mod.translate.rules"];
  if (!target.length) target = @"en";
  NSString *url = [NSString stringWithFormat:
      @"https://api.mymemory.translated.net/get?q=%@&langpair=autodetect|%@",
      [text stringByAddingPercentEncodingWithAllowedCharacters:
          NSCharacterSet.URLQueryAllowedCharacterSet], target];
  CDNetRequest(@"GET", url, nil, nil,
      ^(NSString *body, NSInteger status, id json, NSString *error) {
        NSString *translated = json[@"responseData"][@"translatedText"];
        CDShowInfoSheet(@"Translate",
            translated.length ? translated
                              : (error ?: @"Translation failed."));
        if (translated.length) CDModBump(@"translate");
      });
}

@interface CDAttachmentPicker : NSObject <UIDocumentPickerDelegate>
@property (nonatomic, copy) NSDictionary *message;
@end
@implementation CDAttachmentPicker
- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
  NSURL *url = urls.firstObject;
  if (!url) return;
  BOOL scoped = [url startAccessingSecurityScopedResource];
  NSData *data = [NSData dataWithContentsOfURL:url];
  if (scoped) [url stopAccessingSecurityScopedResource];
  if (!data.length) {
    CDShowToast(@"Could not read that file.");
    return;
  }
  NSString *channelID = self.message[@"channel_id"];
  NSString *messageID = self.message[@"id"];
  CDDiscordAPIRequest(@"POST",
      [NSString stringWithFormat:@"/channels/%@/attachments", channelID],
      @{@"files" : @[ @{@"id" : @"0",
                        @"filename" : url.lastPathComponent ?: @"file",
                        @"file_size" : @(data.length)} ]},
      ^(id json, NSString *error) {
        NSDictionary *slot = [json[@"attachments"] firstObject];
        NSString *uploadURL = slot[@"upload_url"];
        NSString *uploadName = slot[@"upload_filename"];
        if (!uploadURL.length) {
          CDShowToast(error ?: @"Discord did not offer an upload slot.");
          return;
        }
        NSMutableURLRequest *put =
            [NSMutableURLRequest requestWithURL:[NSURL URLWithString:uploadURL]];
        put.HTTPMethod = @"PUT";
        [put setValue:@"application/octet-stream"
            forHTTPHeaderField:@"Content-Type"];
        [[[NSURLSession sharedSession]
            uploadTaskWithRequest:put fromData:data
            completionHandler:^(NSData *resp, NSURLResponse *response,
                                NSError *putError) {
              if (putError) {
                dispatch_async(dispatch_get_main_queue(), ^{
                  CDShowToast(@"Upload failed.");
                });
                return;
              }
              NSMutableArray *attachments =
                  [self.message[@"attachments"] mutableCopy]
                      ?: [NSMutableArray array];
              [attachments addObject:@{@"id" : @"0",
                                       @"filename" : url.lastPathComponent
                                           ?: @"file",
                                       @"uploaded_filename" : uploadName
                                           ?: @""}];
              CDDiscordAPIRequest(@"PATCH",
                  [NSString stringWithFormat:@"/channels/%@/messages/%@",
                      channelID, messageID],
                  @{@"attachments" : attachments},
                  ^(id result, NSString *patchError) {
                    CDShowToast(patchError ?: @"Attachment added.");
                    if (!patchError) CDModBump(@"add-attachments");
                  });
            }] resume];
      });
}
@end
static CDAttachmentPicker *CDAttachmentPickerInstance;

static void CDMessageActions(UILabel *label) {
  NSString *text = CDOriginalText(label);
  NSMutableArray<NSString *> *actions = [NSMutableArray array];
  NSMutableArray<void (^)(void)> *handlers = [NSMutableArray array];
  if (CDModOn(@"translate")) {
    [actions addObject:@"Translate"];
    [handlers addObject:^{ CDTranslateText(text); }];
  }
  if (CDModOn(@"copy-emoji-markdown")) {
    [actions addObject:@"Copy emoji markdown"];
    [handlers addObject:^{
      NSRegularExpression *regex = [NSRegularExpression
          regularExpressionWithPattern:@"<a?:[A-Za-z0-9_]+:\\d+>"
                               options:0 error:nil];
      NSTextCheckingResult *match = [regex firstMatchInString:text options:0
          range:NSMakeRange(0, text.length)];
      if (match) {
        CDCopyToPasteboard([text substringWithRange:match.range]);
        CDShowToast(@"Emoji markdown copied.");
        CDModBump(@"copy-emoji-markdown");
      } else {
        CDShowToast(@"No custom emoji in that message.");
      }
    }];
  }
  if (CDModOn(@"hide-media")) {
    [actions addObject:@"Hide media here"];
    [handlers addObject:^{
      if (!CDHiddenMediaKeys) CDHiddenMediaKeys = [NSMutableSet set];
      [CDHiddenMediaKeys addObject:text];
      CDModBump(@"hide-media");
      CDModsApply();
    }];
  }
  if (CDModOn(@"add-attachments")) {
    [actions addObject:@"Add attachment (own message)"];
    [handlers addObject:^{
      NSDictionary *message = nil;
      for (NSDictionary *candidate in CDStoreMessages().allValues)
        if ([candidate[@"content"] isEqualToString:text] &&
            [candidate[@"author"][@"id"]
                isEqualToString:CDCacheMe()[@"id"]])
          message = candidate;
      if (!message) {
        CDShowToast(@"Long-press one of your own messages Cordz has seen.");
        return;
      }
      CDAttachmentPickerInstance = [CDAttachmentPicker new];
      CDAttachmentPickerInstance.message = message;
      UIDocumentPickerViewController *picker =
          [[UIDocumentPickerViewController alloc]
              initForOpeningContentTypes:@[ UTTypeData ] asCopy:YES];
      picker.delegate = CDAttachmentPickerInstance;
      [CDModTopViewController() presentViewController:picker animated:YES
                                            completion:nil];
    }];
  }
  if (CDModOn(@"expression-manager")) {
    [actions addObject:@"Clone emoji to my server"];
    [handlers addObject:^{
      NSRegularExpression *regex = [NSRegularExpression
          regularExpressionWithPattern:@"<(a?):([A-Za-z0-9_]+):(\\d+)>"
                               options:0 error:nil];
      NSTextCheckingResult *match = [regex firstMatchInString:text options:0
          range:NSMakeRange(0, text.length)];
      NSString *guildID = [CDSettings.shared
          stringForKey:@"cordz.mod.expression-manager.rules"];
      if (!match || !guildID.length) {
        CDShowToast(@"Set your server ID in ExpressionManager settings, "
                    @"then long-press a custom emoji message.");
        return;
      }
      NSString *name = [text substringWithRange:[match rangeAtIndex:2]];
      NSString *emojiID = [text substringWithRange:[match rangeAtIndex:3]];
      BOOL animated = [match rangeAtIndex:1].length > 0;
      NSString *url = [NSString stringWithFormat:
          @"https://cdn.discordapp.com/emojis/%@.%@", emojiID,
          animated ? @"gif" : @"png"];
      [[[NSURLSession sharedSession]
          dataTaskWithURL:[NSURL URLWithString:url]
          completionHandler:^(NSData *data, NSURLResponse *response,
                              NSError *error) {
            if (!data) return;
            NSString *encoded = [data base64EncodedStringWithOptions:0];
            CDDiscordAPIRequest(@"POST",
                [NSString stringWithFormat:@"/guilds/%@/emojis", guildID],
                @{@"name" : name,
                  @"image" : [NSString stringWithFormat:@"data:image/%@;base64,%@",
                      animated ? @"gif" : @"png", encoded]},
                ^(id json, NSString *apiError) {
                  CDShowToast(apiError ?: @"Emoji cloned to your server.");
                  if (!apiError) CDModBump(@"expression-manager");
                });
          }] resume];
    }];
  }
  if (!actions.count) return;
  CDShowActionSheet(@"Cordz", actions, ^(NSInteger index) {
    if (index >= 0 && index < (NSInteger)handlers.count) handlers[index]();
  });
}

// -------------------------------------------------------------------- scan

static void CDScanLabels(NSArray<UILabel *> *labels, UIWindow *window) {
  NSString *channelID = CDCacheCurrentChannelID();
  NSString *guildID = CDCacheChannelGuild(channelID);
  NSDictionary *guild = CDCacheGuild(guildID);
  for (UILabel *label in labels) {
    NSString *original = CDOriginalText(label);
    NSString *lower = original.lowercaseString;
    BOOL username = CDLooksLikeUsername(original);
    NSString *userID = username ? CDUserIDForUsername(original) : nil;

    // Message long-press actions.
    if (original.length > 2 &&
        (CDModOn(@"translate") || CDModOn(@"copy-emoji-markdown") ||
         CDModOn(@"hide-media") || CDModOn(@"add-attachments") ||
         CDModOn(@"expression-manager")))
      CDAttachTap(label, @"message-actions", ^(UIView *view) {
        CDMessageActions((UILabel *)view);
      });

    if (CDModOn(@"no-blocked-messages") &&
        ([lower containsString:@"blocked message"] ||
         [lower containsString:@"ignored message"])) {
      UIView *container = label.superview ?: label;
      if (!container.hidden) {
        container.hidden = YES;
        CDSetAssociated(container, @"hidden.by", @"no-blocked-messages");
        CDModBump(@"no-blocked-messages");
      }
    }
    if (CDModOn(@"valid-user") && [lower containsString:@"unknown-user"]) {
      for (NSDictionary *message in CDStoreMessages().allValues) {
        for (NSDictionary *mention in message[@"mentions"] ?: @[]) {
          if (mention[@"username"]) {
            label.text = [original stringByReplacingOccurrencesOfString:
                @"unknown-user" withString:mention[@"username"]];
            CDModBump(@"valid-user");
            break;
          }
        }
      }
    }
    if (CDModOn(@"valid-reply") &&
        [lower containsString:@"message could not be loaded"]) {
      for (NSDictionary *message in CDStoreMessages().allValues) {
        NSDictionary *ref = message[@"referenced_message"];
        if ([ref isKindOfClass:NSDictionary.class] && ref[@"content"]) {
          label.text = [NSString stringWithFormat:@"%@: %@",
              ref[@"author"][@"username"] ?: @"", ref[@"content"]];
          CDModBump(@"valid-reply");
          break;
        }
      }
    }
    if (CDModOn(@"dearrow") && [lower containsString:@"youtube"]) {
      for (NSDictionary *message in CDStoreMessages().allValues) {
        NSString *content = message[@"content"] ?: @"";
        NSRegularExpression *regex = [NSRegularExpression
            regularExpressionWithPattern:@"(?:v=|youtu\\.be/)([A-Za-z0-9_-]{6,})"
                                 options:0 error:nil];
        NSTextCheckingResult *match = [regex firstMatchInString:content
            options:0 range:NSMakeRange(0, content.length)];
        if (!match) continue;
        NSString *videoID = [content substringWithRange:[match rangeAtIndex:1]];
        CDFetchOnce([@"dearrow." stringByAppendingString:videoID], ^{
          CDNetRequest(@"GET",
              [NSString stringWithFormat:
                  @"https://sponsor.ajay.app/api/branding?videoID=%@", videoID],
              nil, nil,
              ^(NSString *body, NSInteger status, id json, NSString *error) {
                NSString *title = json[@"titles"][0][@"title"];
                if ([title isKindOfClass:NSString.class] && title.length) {
                  label.text = title;
                  CDModBump(@"dearrow");
                }
              });
        });
        break;
      }
    }
    if (CDModOn(@"edit-users") && username) {
      NSString *rules = [CDSettings.shared
          stringForKey:@"cordz.mod.edit-users.rules"];
      for (NSString *line in [rules componentsSeparatedByString:@"\n"]) {
        NSArray *parts = [line componentsSeparatedByString:@"="];
        if (parts.count == 2 &&
            [((NSString *)parts[0]).lowercaseString isEqualToString:lower]) {
          label.text = parts[1];
          CDModBump(@"edit-users");
        }
      }
    }
    if (!username) {
      // Typing indicator tweaks.
      if ([lower containsString:@"is typing"] ||
          [lower containsString:@"are typing"]) {
        if (CDModOn(@"typing-tweaks")) {
          CDLabelColor(label, @"typing-tweaks", CDSettings.shared.accentColor);
          CDModBump(@"typing-tweaks");
        }
        if (CDModOn(@"typing-indicator") && channelID) {
          NSDictionary *typing = CDStoreTyping()[channelID];
          NSMutableArray *names = [NSMutableArray array];
          for (NSString *uid in typing)
            if (-[typing[uid] timeIntervalSinceNow] < 12)
              [names addObject:CDUsernameForID(uid) ?: uid];
          if (names.count)
            CDOverlayPill(label, @"typing-indicator",
                [NSString stringWithFormat:@"%@ typing",
                    [names componentsJoinedByString:@", "]],
                @"ellipsis.bubble");
        }
      }
      // Reply timestamp: reply previews carry the author; append age from
      // the cached referenced message when Cordz has seen it.
      if (CDModOn(@"reply-timestamp")) {
        for (NSDictionary *message in CDStoreMessages().allValues) {
          NSDictionary *ref = message[@"referenced_message"];
          if (![ref isKindOfClass:NSDictionary.class]) continue;
          NSString *author = ref[@"author"][@"username"] ?: @"";
          if (author.length && [original containsString:author] &&
              original.length < 140) {
            NSDate *when = CDDateFromSnowflake(ref[@"id"]);
            if (when) {
              CDLabelSuffix(label, @"reply-timestamp",
                  [NSString stringWithFormat:@"(%@)", CDRelativeTime(when)]);
              CDModBump(@"reply-timestamp");
            }
            break;
          }
        }
      }
      if (CDModOn(@"show-timeout-duration") &&
          [lower containsString:@"timed out"]) {
        for (NSString *key in CDStoreMembers()) {
          NSDictionary *member = CDStoreMembers()[key];
          NSString *until = member[@"communication_disabled_until"];
          if (![until isKindOfClass:NSString.class]) continue;
          NSDateFormatter *formatter = [NSDateFormatter new];
          formatter.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss.SSSSSSZZZZZ";
          NSDate *date = [formatter dateFromString:until];
          if (date && date.timeIntervalSinceNow > 0) {
            CDLabelSuffix(label, @"show-timeout-duration",
                [NSString stringWithFormat:@"(%dm left)",
                    (int)(date.timeIntervalSinceNow / 60)]);
            CDModBump(@"show-timeout-duration");
          }
          break;
        }
      }
      if (CDModOn(@"always-trust") &&
          ([lower containsString:@"untrusted"] ||
           [lower containsString:@"suspicious file"] ||
           [lower containsString:@"visit site"])) {
        CDModBump(@"always-trust");
      }
      continue;
    }

    // Username-label mods.
    if (CDModOn(@"irc-colors")) {
      CDLabelColor(label, @"irc-colors", CDHashColor(lower));
    } else if (CDModOn(@"role-color-everywhere")) {
      UIColor *color = CDRoleColorForUser(userID);
      if (color) {
        CDLabelColor(label, @"role-color-everywhere", color);
        CDModBump(@"role-color-everywhere");
      }
    }
    if (CDModOn(@"force-owner-crown") && guild &&
        [guild[@"owner_id"] isEqualToString:userID]) {
      CDLabelSuffix(label, @"force-owner-crown", @"[owner]");
      CDModBump(@"force-owner-crown");
    }
    if (CDModOn(@"show-me-your-name")) {
      NSString *realName = CDUsernameForID(userID);
      if (realName && ![realName.lowercaseString isEqualToString:lower]) {
        CDLabelSuffix(label, @"show-me-your-name",
            [NSString stringWithFormat:@"(@%@)", realName]);
        CDModBump(@"show-me-your-name");
      }
    }
    if (CDModOn(@"platform-indicators")) {
      NSDictionary *presence = CDCachePresence(userID);
      NSDictionary *clients = presence[@"client_status"];
      NSMutableArray *platforms = [NSMutableArray array];
      if (clients[@"desktop"]) [platforms addObject:@"desktop"];
      if (clients[@"mobile"]) [platforms addObject:@"mobile"];
      if (clients[@"web"]) [platforms addObject:@"web"];
      if (platforms.count) {
        CDLabelSuffix(label, @"platform-indicators",
            [NSString stringWithFormat:@"[%@]",
                [platforms componentsJoinedByString:@"/"]]);
        CDModBump(@"platform-indicators");
      }
    }
    if (CDModOn(@"user-voice-show") && CDStoreVoiceStates()[userID]) {
      CDLabelSuffix(label, @"user-voice-show", @"[in voice]");
      CDModBump(@"user-voice-show");
    }
    if (CDModOn(@"user-messages-pronouns")) {
      CDFetchOnce([@"pronouns." stringByAppendingString:userID], ^{
        CDNetRequest(@"GET",
            [NSString stringWithFormat:
                @"https://pronoundb.org/api/v2/lookup?platform=discord&ids=%@",
                userID], nil, nil,
            ^(NSString *body, NSInteger status, id json, NSString *error) {
              NSDictionary *sets = json[userID][@"sets"];
              NSArray *pronouns = sets[@"en"];
              if ([pronouns isKindOfClass:NSArray.class] && pronouns.count) {
                [CDSettings.shared
                    setString:[pronouns componentsJoinedByString:@"/"]
                       forKey:[@"cordz.pronouns."
                                  stringByAppendingString:userID]];
                CDModsApply();
              }
            });
      });
      NSString *pronouns = [CDSettings.shared
          stringForKey:[@"cordz.pronouns." stringByAppendingString:userID]];
      if (pronouns.length) {
        CDLabelSuffix(label, @"user-messages-pronouns",
            [NSString stringWithFormat:@"(%@)", pronouns]);
        CDModBump(@"user-messages-pronouns");
      }
    }
    if (CDModOn(@"mention-avatars") || CDModOn(@"typing-tweaks")) {
      // Avatar dot: tint a small leading overlay with the cached avatar.
      NSDictionary *user = CDCacheUser(userID);
      if (user[@"avatar"]) {
        NSString *url = [NSString stringWithFormat:
            @"https://cdn.discordapp.com/avatars/%@/%@.png?size=64",
            userID, user[@"avatar"]];
        UIImage *avatar = CDCachedImage(url, nil);
        if (avatar && CDModOn(@"mention-avatars")) {
          UIView *pill = CDOverlayPill(label, @"mention-avatars", @"",
                                       @"person.crop.circle");
          if (pill) CDModBump(@"mention-avatars");
        }
      }
    }
    if (CDModOn(@"pin-dms")) {
      CDAttachTap(label, @"pin-dms", ^(UIView *view) {
        NSString *name = CDOriginalText((UILabel *)view);
        NSString *pinned = [CDSettings.shared
            stringForKey:@"cordz.mod.pin-dms.rules"];
        NSMutableArray *lines = [[pinned componentsSeparatedByString:@"\n"]
            mutableCopy];
        if ([lines containsObject:name]) [lines removeObject:name];
        else [lines addObject:name];
        [CDSettings.shared setString:[lines componentsJoinedByString:@"\n"]
                              forKey:@"cordz.mod.pin-dms.rules"];
        CDShowToast([NSString stringWithFormat:@"Pinned DMs: %@",
                       [lines componentsJoinedByString:@", "]]);
        CDModBump(@"pin-dms");
      });
    }
  }
  (void)window;
}

static void CDScanImages(NSArray<UIImageView *> *images, UIWindow *window) {
  BOOL nsfwChannel = NO;
  NSString *channelID = CDCacheCurrentChannelID();
  NSDictionary *channel = CDCacheChannel(channelID);
  if ([channel[@"nsfw"] boolValue] ||
      [[channel[@"name"] lowercaseString] containsString:@"nsfw"])
    nsfwChannel = YES;
  for (UIImageView *imageView in images) {
    if (!imageView.image || imageView.bounds.size.width < 40) continue;
    if (CDModOn(@"image-zoom")) {
      CDAttachTap(imageView, @"image-zoom", ^(UIView *view) {
        CDShowImageViewer(((UIImageView *)view).image, nil, @"Image");
        CDModBump(@"image-zoom");
      });
    }
    if (CDModOn(@"view-icons") && imageView.bounds.size.width < 120) {
      CDAttachTap(imageView, @"view-icons", ^(UIView *view) {
        CDShowImageViewer(((UIImageView *)view).image, nil, @"Icon");
        CDModBump(@"view-icons");
      });
    }
    if (CDModOn(@"always-animate")) {
      imageView.layer.speed = 1.0;
      if (imageView.animationImages.count && !imageView.isAnimating) {
        [imageView startAnimating];
        CDModBump(@"always-animate");
      }
    }
    if (CDModOn(@"blur-nsfw") && nsfwChannel &&
        imageView.bounds.size.width > 120) {
      NSString *key = [NSString stringWithFormat:@"blur.%p", imageView];
      if (!CDAssociated(imageView, key)) {
        UIVisualEffectView *blur = [[UIVisualEffectView alloc]
            initWithEffect:[UIBlurEffect
                effectWithStyle:UIBlurEffectStyleSystemMaterialDark]];
        blur.frame = imageView.bounds;
        blur.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                UIViewAutoresizingFlexibleHeight;
        blur.userInteractionEnabled = YES;
        [imageView addSubview:blur];
        CDSetAssociated(imageView, key, blur);
        CDAttachTap(blur, @"blur-nsfw", ^(UIView *view) {
          [view removeFromSuperview];
          CDModBump(@"blur-nsfw");
        });
        CDModBump(@"blur-nsfw");
      }
    }
    if (CDModOn(@"hide-media")) {
      UIView *pill = CDOverlayPill(imageView, @"hide-media", @"Hide",
                                   @"eye.slash");
      if (pill && [pill isKindOfClass:UIButton.class]) {
        CDAttachTap(pill, @"hide-media", ^(UIView *view) {
          imageView.hidden = YES;
          [view removeFromSuperview];
          CDModBump(@"hide-media");
        });
      }
    }
    if (CDModOn(@"decor") || CDModOn(@"usrbg")) {
      // Profile-sized avatar: overlay decoration/banner from public APIs
      // keyed by the user whose name is on screen is unreliable, so apply
      // to the signed-in user's own profile surfaces via cached me id.
      NSDictionary *me = CDCacheMe();
      if (me[@"id"] && imageView.bounds.size.width >= 70 &&
          imageView.bounds.size.width <= 140) {
        if (CDModOn(@"usrbg")) {
          CDFetchOnce(@"usrbg.all", ^{
            CDNetRequest(@"GET", @"https://usrbg.is-hardly.online/users",
                nil, nil,
                ^(NSString *body, NSInteger status, id json, NSString *error) {
                  if ([json isKindOfClass:NSString.class]) return;
                  [CDSettings.shared setString:body ?: @""
                                        forKey:@"cordz.usrbg.cache"];
                  CDModsApply();
                });
          });
          NSString *cache = [CDSettings.shared stringForKey:@"cordz.usrbg.cache"];
          NSRegularExpression *regex = [NSRegularExpression
              regularExpressionWithPattern:
                  [NSString stringWithFormat:@"\"%@\"\\s*:\\s*\"([^\"]+)\"",
                      me[@"id"]] options:0 error:nil];
          NSTextCheckingResult *match = [regex firstMatchInString:cache
              options:0 range:NSMakeRange(0, cache.length)];
          if (match) {
            NSString *banner = [cache substringWithRange:
                [match rangeAtIndex:1]];
            UIImage *image = CDCachedImage(banner, nil);
            if (image && !CDAssociated(imageView, @"usrbg.applied")) {
              CDSetAssociated(imageView, @"usrbg.applied", @YES);
              CDOverlayPill(imageView, @"usrbg", @"USRBG", @"photo");
              CDModBump(@"usrbg");
            }
          }
        }
        if (CDModOn(@"decor")) {
          CDFetchOnce([@"decor." stringByAppendingString:me[@"id"]], ^{
            CDNetRequest(@"GET",
                [NSString stringWithFormat:
                    @"https://decor.fieryflames.dev/api/users/%@", me[@"id"]],
                nil, nil,
                ^(NSString *body, NSInteger status, id json, NSString *error) {
                  NSString *hash = json[@"decorationHash"];
                  if ([hash isKindOfClass:NSString.class] && hash.length) {
                    [CDSettings.shared setString:hash
                        forKey:@"cordz.decor.hash"];
                    CDModsApply();
                  }
                });
          });
          NSString *hash = [CDSettings.shared stringForKey:@"cordz.decor.hash"];
          if (hash.length) {
            NSString *url = [NSString stringWithFormat:
                @"https://ugc.decor.fieryflames.dev/%@.png", hash];
            UIImage *image = CDCachedImage(url, nil);
            if (image && !CDAssociated(imageView, @"decor.applied")) {
              UIImageView *overlay = [[UIImageView alloc] initWithImage:image];
              overlay.frame = CGRectInset(imageView.bounds, -6, -6);
              overlay.contentMode = UIViewContentModeScaleAspectFit;
              [imageView addSubview:overlay];
              CDSetAssociated(imageView, @"decor.applied", overlay);
              CDModBump(@"decor");
            }
          }
        }
      }
    }
  }
  (void)window;
}

static void CDScanButtons(NSArray<UIButton *> *buttons) {
  for (UIButton *button in buttons) {
    NSString *title = [button titleForState:UIControlStateNormal] ?: @"";
    NSString *lower = title.lowercaseString;
    if (CDModOn(@"always-trust") &&
        ([lower isEqualToString:@"visit site"] ||
         [lower isEqualToString:@"continue"] ||
         [lower containsString:@"trust"])) {
      static NSDate *lastTrustTap;
      if (!lastTrustTap || -lastTrustTap.timeIntervalSinceNow > 5) {
        lastTrustTap = NSDate.date;
        [button sendActionsForControlEvents:UIControlEventTouchUpInside];
        CDModBump(@"always-trust");
      }
    }
    if (CDModOn(@"disable-call-idle") &&
        ([lower containsString:@"still there"] ||
         [lower isEqualToString:@"stay"] ||
         [lower containsString:@"keep call"])) {
      [button sendActionsForControlEvents:UIControlEventTouchUpInside];
      CDModBump(@"disable-call-idle");
    }
    if (CDModOn(@"better-gif-picker") &&
        ([lower isEqualToString:@"favorites"] ||
         [lower isEqualToString:@"favourites"])) {
      static NSDate *lastFavTap;
      if (!lastFavTap || -lastFavTap.timeIntervalSinceNow > 10) {
        lastFavTap = NSDate.date;
        [button sendActionsForControlEvents:UIControlEventTouchUpInside];
        CDModBump(@"better-gif-picker");
      }
    }
    if ((CDModOn(@"gif-paste") || CDModOn(@"sticker-paste")) &&
        ([lower containsString:@"gif"] || [lower containsString:@"sticker"])) {
      CDAttachTap(button, @"gif-sticker-paste", ^(UIView *view) {
        CDShowToast(@"Cordz: pick the GIF/sticker, it lands in the "
                    @"composer instead of sending.");
      });
    }
  }
}

static void CDScanOverlays(UIWindow *window, NSArray<UILabel *> *labels,
                           NSArray<UITextView *> *textViews,
                           NSArray<UIScrollView *> *scrollViews) {
  NSString *channelID = CDCacheCurrentChannelID();
  NSString *guildID = CDCacheChannelGuild(channelID);
  NSDictionary *guild = CDCacheGuild(guildID);

  // PreviewMessage: live preview pill above the composer.
  if (CDModOn(@"preview-message")) {
    UITextView *composer = textViews.lastObject;
    if (composer.text.length) {
      NSString *preview = composer.text;
      if (preview.length > 90)
        preview = [[preview substringToIndex:90]
            stringByAppendingString:@"..."];
      UIView *pill = CDOverlayPill(composer, @"preview-message",
          [NSString stringWithFormat:@"Preview: %@", preview], @"eye");
      if (pill) CDModBump(@"preview-message");
    } else {
      CDRemoveOverlays(@"preview-message");
    }
  }
  // Translate copied text.
  if (CDModOn(@"translate")) {
    NSInteger count = UIPasteboard.generalPasteboard.changeCount;
    if (CDLastPasteboardCount >= 0 && count != CDLastPasteboardCount) {
      NSString *copied = UIPasteboard.generalPasteboard.string;
      if (copied.length > 2 && ![copied isEqualToString:CDLastPasteboard]) {
        CDLastPasteboard = copied;
        CDTranslateText(copied);
      }
    }
    CDLastPasteboardCount = count;
  }
  // WhoReacted: reactor initials pill near reaction counts.
  if (CDModOn(@"who-reacted")) {
    for (NSString *key in CDStoreReactions()) {
      NSArray *users = CDStoreReactions()[key];
      if (!users.count) continue;
      NSMutableArray *names = [NSMutableArray array];
      for (NSString *uid in users)
        [names addObject:CDUsernameForID(uid) ?: uid];
      for (UILabel *label in labels) {
        NSString *text = CDOriginalText(label);
        if (text.length <= 8 &&
            [text containsString:[NSString stringWithFormat:@"%lu",
                (unsigned long)users.count]]) {
          CDOverlayPill(label, @"who-reacted",
              [names componentsJoinedByString:@", "], @"heart.circle");
          CDModBump(@"who-reacted");
          break;
        }
      }
      break;
    }
  }
  // CallTimer.
  BOOL inCall = NO;
  for (UILabel *label in labels) {
    NSString *lower = CDOriginalText(label).lowercaseString;
    if ([lower containsString:@"voice connected"] ||
        [lower containsString:@"in call"] ||
        [lower isEqualToString:@"connected"])
      inCall = YES;
  }
  if (CDModOn(@"call-timer")) {
    if (inCall) {
      if (!CDCallStarted) CDCallStarted = NSDate.date;
      NSInteger seconds = (NSInteger)-CDCallStarted.timeIntervalSinceNow;
      UIView *pill = CDOverlayPill(window, @"call-timer",
          [NSString stringWithFormat:@"Call %ld:%02ld",
              (long)(seconds / 60), (long)(seconds % 60)], @"timer");
      if (pill) {
        pill.frame = CGRectMake(window.bounds.size.width - 130, 54, 114, 30);
        CDModBump(@"call-timer");
      }
    } else {
      CDCallStarted = nil;
      CDRemoveOverlays(@"call-timer");
    }
  }
  // MemberCount / ServerInfo header pills.
  if ((CDModOn(@"member-count") || CDModOn(@"server-info")) && guild) {
    for (UILabel *label in labels) {
      if (![CDOriginalText(label) isEqualToString:guild[@"name"] ?: @""])
        continue;
      if (CDModOn(@"member-count")) {
        NSUInteger voice = 0;
        for (NSString *uid in CDStoreVoiceStates())
          if ([CDStoreVoiceStates()[uid][@"guild_id"] isEqualToString:guildID])
            voice++;
        CDOverlayPill(label, @"member-count",
            [NSString stringWithFormat:@"%@ members - %@ online - %lu voice",
                guild[@"member_count"] ?: @"?", guild[@"presence_count"] ?: @"?",
                (unsigned long)voice], @"person.3");
        CDModBump(@"member-count");
      }
      if (CDModOn(@"server-info")) {
        UIView *pill = CDOverlayPill(label, @"server-info", @"Info",
                                     @"info.circle");
        CDAttachTap(pill, @"server-info", ^(UIView *view) {
          CDShowInfoSheet(@"Server info", CDModsGearText(@"server-info"));
          CDModBump(@"server-info");
        });
      }
      break;
    }
  }
  // JumpToTop.
  if (CDModOn(@"jump-to-top") && scrollViews.count) {
    UIScrollView *scroll = scrollViews.firstObject;
    UIView *pill = CDOverlayPill(window, @"jump-to-top", @"Top",
                                 @"arrow.up.to.line");
    if (pill) {
      pill.frame = CGRectMake(window.bounds.size.width - 96,
                              window.bounds.size.height - 210, 80, 32);
      CDAttachTap(pill, @"jump-to-top", ^(UIView *view) {
        [scroll setContentOffset:CGPointMake(0, -scroll.contentInset.top)
                        animated:YES];
        CDModBump(@"jump-to-top");
      });
    }
  } else if (!CDModOn(@"jump-to-top")) {
    CDRemoveOverlays(@"jump-to-top");
  }
  // FavoriteEmojiFirst + MoreQuickReactions bars over the composer.
  UITextView *composer = textViews.lastObject;
  if (composer && CDModOn(@"favorite-emoji-first")) {
    NSString *favorites = [CDSettings.shared
        stringForKey:@"cordz.mod.favorite-emoji-first.rules"];
    if (!favorites.length) favorites = @"heart fire eyes laugh";
    UIView *pill = CDOverlayPill(composer, @"favorite-emoji-first",
        [NSString stringWithFormat:@"Favorites: %@", favorites],
        @"star.circle");
    CDAttachTap(pill, @"favorite-emoji-first", ^(UIView *view) {
      CDComposerInsertText([favorites componentsSeparatedByString:@" "]
                               .firstObject ?: @"");
      CDModBump(@"favorite-emoji-first");
    });
  }
  if (composer && CDModOn(@"more-quick-reactions")) {
    UIView *pill = CDOverlayPill(composer, @"more-quick-reactions",
        @"React: heart fire eyes laugh check x", @"heart.circle");
    CDAttachTap(pill, @"more-quick-reactions", ^(UIView *view) {
      CDShowActionSheet(@"Quick react",
          @[ @"heart", @"fire", @"eyes", @"laugh", @"check", @"x" ],
          ^(NSInteger index) {
            NSArray *names = @[ @"\u2764\uFE0F", @"\U0001F525", @"\U0001F440",
                                @"\U0001F602", @"\u2705", @"\u274C" ];
            NSDictionary *last = nil;
            for (NSDictionary *message in CDStoreMessages().allValues)
              if ([message[@"channel_id"] isEqualToString:channelID])
                last = message;
            if (!last) {
              CDShowToast(@"No message cached to react to yet.");
              return;
            }
            NSString *emoji = [names[index]
                stringByAddingPercentEncodingWithAllowedCharacters:
                    NSCharacterSet.URLPathAllowedCharacterSet];
            CDDiscordAPIRequest(@"PUT",
                [NSString stringWithFormat:
                    @"/channels/%@/messages/%@/reactions/%@/%%40me",
                    channelID, last[@"id"], emoji], nil,
                ^(id json, NSString *error) {
                  CDShowToast(error ?: @"Reacted.");
                  if (!error) CDModBump(@"more-quick-reactions");
                });
          });
    });
  }
  // BetterSearch operator bar.
  if (CDModOn(@"better-search")) {
    for (UIView *view in window.subviews) (void)view;
    for (UILabel *label in labels) {
      if ([CDOriginalText(label).lowercaseString containsString:@"search"]) {
        UIView *pill = CDOverlayPill(label, @"better-search",
            @"from: in: has: before: after:", @"magnifyingglass");
        CDAttachTap(pill, @"better-search", ^(UIView *view) {
          CDComposerInsertText(@"from:");
          CDModBump(@"better-search");
        });
        break;
      }
    }
  }
  // SpotifyControls pill.
  if (CDModOn(@"spotify-controls")) {
    NSString *info = CDNowPlayingText();
    if (info.length) {
      UIView *pill = CDOverlayPill(window, @"spotify-controls", info,
                                   @"music.note");
      if (pill) {
        pill.frame = CGRectMake(16, window.bounds.size.height - 170,
                                MIN(window.bounds.size.width - 32, 340), 32);
        CDAttachTap(pill, @"spotify-controls", ^(UIView *view) {
          CDComposerInsertText(info);
          CDModBump(@"spotify-controls");
        });
      }
    } else {
      CDRemoveOverlays(@"spotify-controls");
    }
  }
  // PinDMs pinned bar.
  if (CDModOn(@"pin-dms")) {
    NSString *pinned = [CDSettings.shared
        stringForKey:@"cordz.mod.pin-dms.rules"];
    NSMutableArray *names = [NSMutableArray array];
    for (NSString *line in [pinned componentsSeparatedByString:@"\n"])
      if (line.length) [names addObject:line];
    if (names.count) {
      UIView *pill = CDOverlayPill(window, @"pin-dms",
          [NSString stringWithFormat:@"Pinned: %@",
              [names componentsJoinedByString:@", "]], @"pin");
      if (pill) pill.frame = CGRectMake(16, 54,
          MIN(window.bounds.size.width - 32, 340), 32);
    }
  }
  // VoiceDownload: voice-message surfaces get a download pill.
  if (CDModOn(@"voice-download")) {
    for (UILabel *label in labels) {
      NSString *lower = CDOriginalText(label).lowercaseString;
      if (![lower containsString:@"voice message"] &&
          ![lower containsString:@"0:0"])
        continue;
      UIView *pill = CDOverlayPill(label, @"voice-download", @"Save voice",
                                   @"arrow.down.circle");
      CDAttachTap(pill, @"voice-download", ^(UIView *view) {
        for (NSDictionary *message in CDStoreMessages().allValues) {
          for (NSDictionary *attachment in message[@"attachments"] ?: @[]) {
            NSString *type = attachment[@"content_type"] ?: @"";
            if ([type hasPrefix:@"audio"] && attachment[@"url"]) {
              [[[NSURLSession sharedSession]
                  dataTaskWithURL:[NSURL URLWithString:attachment[@"url"]]
                  completionHandler:^(NSData *data, NSURLResponse *response,
                                      NSError *error) {
                    if (!data) return;
                    NSString *docs = NSSearchPathForDirectoriesInDomains(
                        NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
                    NSString *path = [docs stringByAppendingPathComponent:
                        attachment[@"filename"] ?: @"voice-message.ogg"];
                    [data writeToFile:path atomically:YES];
                    dispatch_async(dispatch_get_main_queue(), ^{
                      CDShowToast(@"Voice message saved to Files.");
                      CDModBump(@"voice-download");
                    });
                  }] resume];
              return;
            }
          }
        }
        CDShowToast(@"No voice attachment cached yet.");
      });
      break;
    }
  }
  // RevealAllSpoilers: spoiler covers are dark rounded views with a
  // "spoiler" label nearby; tapping the pill removes covers in view.
  if (CDModOn(@"reveal-all-spoilers")) {
    for (UILabel *label in labels) {
      if (![CDOriginalText(label).lowercaseString containsString:@"spoiler"])
        continue;
      UIView *pill = CDOverlayPill(label, @"reveal-all-spoilers",
                                   @"Reveal spoilers", @"eye.fill");
      CDAttachTap(pill, @"reveal-all-spoilers", ^(UIView *view) {
        if (!CDRevealedSpoilers) CDRevealedSpoilers = [NSMutableSet set];
        CDModWalkViews(window, 0, ^(UIView *candidate) {
          if ([candidate isKindOfClass:UILabel.class] &&
              [[(UILabel *)candidate text].lowercaseString
                  containsString:@"spoiler"]) {
            candidate.superview.hidden = YES;
            [CDRevealedSpoilers addObject:candidate];
          }
        });
        CDModBump(@"reveal-all-spoilers");
      });
      break;
    }
  }
  // MessageLinkEmbeds: preview card for discord message links in chat.
  if (CDModOn(@"message-link-embeds")) {
    for (NSDictionary *message in CDStoreMessages().allValues) {
      NSString *content = message[@"content"] ?: @"";
      NSRegularExpression *regex = [NSRegularExpression
          regularExpressionWithPattern:
              @"discord\\.com/channels/(\\d+|@me)/(\\d+)/(\\d+)"
                               options:0 error:nil];
      NSTextCheckingResult *match = [regex firstMatchInString:content
          options:0 range:NSMakeRange(0, content.length)];
      if (!match) continue;
      NSString *linkedChannel = [content substringWithRange:
          [match rangeAtIndex:2]];
      NSString *linkedMessage = [content substringWithRange:
          [match rangeAtIndex:3]];
      NSDictionary *cached = CDCacheMessage(linkedChannel, linkedMessage);
      if (cached) {
        UIView *pill = CDOverlayPill(window, @"message-link-embeds",
            [NSString stringWithFormat:@"%@: %@",
                cached[@"author"][@"username"] ?: @"",
                [cached[@"content"] substringToIndex:
                    MIN([cached[@"content"] length], (NSUInteger)60)]],
            @"link");
        if (pill) pill.frame = CGRectMake(16, 96,
            MIN(window.bounds.size.width - 32, 340), 32);
        CDModBump(@"message-link-embeds");
      } else {
        CDFetchOnce([NSString stringWithFormat:@"link.%@", linkedMessage], ^{
          CDDiscordAPIRequest(@"GET",
              [NSString stringWithFormat:@"/channels/%@/messages/%@",
                  linkedChannel, linkedMessage], nil,
              ^(id json, NSString *error) {
                if ([json isKindOfClass:NSDictionary.class]) {
                  CDCacheStoreMessage(json);
                  CDModsApply();
                }
              });
        });
      }
      break;
    }
  }
  // ReviewDB + profile extras pill on profile surfaces.
  if (CDModOn(@"review-db") || CDModOn(@"show-connections") ||
      CDModOn(@"implicit-relationships") || CDModOn(@"mutual-group-dms")) {
    for (UILabel *label in labels) {
      if (!CDLooksLikeUsername(CDOriginalText(label))) continue;
      NSString *userID = CDUserIDForUsername(CDOriginalText(label));
      if (!userID || [userID isEqualToString:CDCacheMe()[@"id"]]) continue;
      UIView *pill = CDOverlayPill(label, @"review-db", @"Reviews",
                                   @"star.bubble");
      CDAttachTap(pill, @"review-db", ^(UIView *view) {
        CDNetRequest(@"GET",
            [NSString stringWithFormat:
                @"https://manti.vendicated.dev/api/reviewdb/users/%@/reviews",
                userID], nil, nil,
            ^(NSString *body, NSInteger status, id json, NSString *error) {
              NSArray *reviews = json[@"reviews"];
              if (![reviews isKindOfClass:NSArray.class] || !reviews.count) {
                CDShowInfoSheet(@"ReviewDB", @"No reviews for this user.");
                return;
              }
              NSMutableString *out = [NSMutableString string];
              for (NSDictionary *review in reviews)
                [out appendFormat:@"%@: %@\n\n",
                     review[@"sender"][@"username"] ?: @"someone",
                     review[@"comment"] ?: @""];
              CDShowInfoSheet(@"ReviewDB", out);
              CDModBump(@"review-db");
            });
      });
      break;
    }
  }
  // FakeProfileThemes: encoded colours in bios render locally.
  if (CDModOn(@"fake-profile-themes")) {
    for (UILabel *label in labels) {
      NSString *text = CDOriginalText(label);
      if (![text containsString:@"cordz-theme:"]) continue;
      NSRegularExpression *regex = [NSRegularExpression
          regularExpressionWithPattern:@"cordz-theme:#([0-9a-fA-F]{6})"
                               options:0 error:nil];
      NSTextCheckingResult *match = [regex firstMatchInString:text options:0
          range:NSMakeRange(0, text.length)];
      if (match) {
        NSString *hex = [text substringWithRange:[match rangeAtIndex:1]];
        label.superview.backgroundColor =
            [[CDSettings colorFromHex:hex] colorWithAlphaComponent:0.35];
        label.text = [regex stringByReplacingMatchesInString:text options:0
            range:NSMakeRange(0, text.length) withTemplate:@""];
        CDModBump(@"fake-profile-themes");
      }
    }
  }
  // BetterFolders: folder labels in the server rail get counts.
  if (CDModOn(@"better-folders")) {
    for (UILabel *label in labels) {
      NSString *text = CDOriginalText(label);
      if ([text.lowercaseString containsString:@"folder"] &&
          text.length < 40) {
        CDLabelSuffix(label, @"better-folders",
            [NSString stringWithFormat:@"(%lu servers)",
                (unsigned long)CDCacheGuilds().count]);
        CDModBump(@"better-folders");
        break;
      }
    }
  }
}

void CDModsScan(UIWindow *window) {
  if (!window || CDFeaturesSafeMode()) return;
  @try {
    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    NSMutableArray<UIImageView *> *images = [NSMutableArray array];
    NSMutableArray<UIButton *> *buttons = [NSMutableArray array];
    NSMutableArray<UITextView *> *textViews = [NSMutableArray array];
    NSMutableArray<UIScrollView *> *scrollViews = [NSMutableArray array];
    CDModWalkViews(window, 0, ^(UIView *view) {
      if ([view isKindOfClass:UILabel.class] &&
          [(UILabel *)view text].length)
        [labels addObject:(UILabel *)view];
      else if ([view isKindOfClass:UIImageView.class])
        [images addObject:(UIImageView *)view];
      else if ([view isKindOfClass:UIButton.class])
        [buttons addObject:(UIButton *)view];
      else if ([view isKindOfClass:UITextView.class])
        [textViews addObject:(UITextView *)view];
      else if ([view isKindOfClass:UIScrollView.class] &&
               ![view isKindOfClass:UITextView.class])
        [scrollViews addObject:(UIScrollView *)view];
    });
    if (labels.count > 600) [labels removeObjectsInRange:
        NSMakeRange(600, labels.count - 600)];
    CDScanLabels(labels, window);
    CDScanImages(images, window);
    CDScanButtons(buttons);
    CDScanOverlays(window, labels, textViews, scrollViews);
  } @catch (NSException *e) {
    CDModLog([NSString stringWithFormat:@"mod scan failed: %@", e.reason]);
  }
}
