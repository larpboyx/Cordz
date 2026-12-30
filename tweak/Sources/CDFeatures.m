#import "CDFeatures.h"
#import "CDData.h"
#import "CDMods.h"
#import <AVFoundation/AVFoundation.h>
#import "CDSettings.h"
#import <AVKit/AVKit.h>
#import <objc/runtime.h>

// Defensive feature layer. Every hook is shape-guarded and isolated in its
// own try/catch: a missing Discord class, label, or view is a silent no-op
// with a Diagnostics counter, never a crash. Mods default OFF.

static BOOL CDInstalled;
static BOOL CDSafeMode;
static NSInteger CDStage;
static BOOL CDMenuOpen;
static NSMutableDictionary<NSString *, NSNumber *> *CDHookState;
static UILabel *CDCounterLabel;
static NSMutableArray<NSString *> *CDLogLines;

static void CDLog(NSString *line) {
  if (!CDLogLines) CDLogLines = [NSMutableArray array];
  [CDLogLines addObject:line];
  if (CDLogLines.count > 40) [CDLogLines removeObjectAtIndex:0];
  NSLog(@"[Cordz] %@", line);
}

static BOOL CDOn(NSString *modID) {
  return !CDSafeMode && [CDSettings.shared modEnabled:modID];
}

// Staff DevTools (original Cordz implementation; astral is the reference
// for what the surface is). Discord's client shows its internal staff
// tools when the signed-in user's flags carry the staff bit, so while
// this is on Cordz marks the current user locally: the GET /users/@me
// response and the gateway READY payload get the bit OR-ed into flags
// and public_flags before Discord parses them. Nothing is sent to
// Discord; turning it off and relaunching restores the real flags.
static BOOL CDStaffDevToolsOn(void) {
  return !CDSafeMode &&
      [CDSettings.shared boolForKey:@"cordz.dev.staffDevTools"];
}

static BOOL CDMarkStaffUser(NSMutableDictionary *user) {
  if (![user isKindOfClass:NSMutableDictionary.class] || !user[@"id"])
    return NO;
  for (NSString *field in @[ @"flags", @"public_flags" ]) {
    long long flags = [user[field] isKindOfClass:NSNumber.class]
        ? [user[field] longLongValue] : 0;
    user[field] = @(flags | 1);
  }
  return YES;
}

static NSData *CDStaffMarkedMeData(NSURLRequest *request, NSData *data) {
  if (!CDStaffDevToolsOn() || !data.length) return data;
  NSString *host = request.URL.host.lowercaseString ?: @"";
  if (![host containsString:@"discord"] ||
      ![request.URL.path hasSuffix:@"/users/@me"] ||
      (request.HTTPMethod.length &&
       ![request.HTTPMethod isEqualToString:@"GET"]))
    return data;
  @try {
    id json = [NSJSONSerialization JSONObjectWithData:data
        options:NSJSONReadingMutableContainers error:nil];
    if (!CDMarkStaffUser(json)) {
      [CDSettings.shared bumpCounter:@"staff-devtools.meSkipped"];
      return data;
    }
    NSData *marked = [NSJSONSerialization dataWithJSONObject:json
        options:0 error:nil];
    if (!marked) return data;
    [CDSettings.shared bumpCounter:@"staff-devtools.meMarked"];
    return marked;
  } @catch (NSException *e) {
    [CDSettings.shared bumpCounter:@"staff-devtools.meSkipped"];
    return data;
  }
}

static NSString *CDStaffMarkedReady(NSString *text) {
  if (!CDStaffDevToolsOn() || ![text containsString:@"\"READY\""])
    return text;
  @try {
    id json = [NSJSONSerialization
        JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding]
        options:NSJSONReadingMutableContainers error:nil];
    if (![json isKindOfClass:NSMutableDictionary.class] ||
        ![json[@"t"] isEqualToString:@"READY"])
      return text;
    if (!CDMarkStaffUser(json[@"d"][@"user"])) {
      [CDSettings.shared bumpCounter:@"staff-devtools.readySkipped"];
      return text;
    }
    NSData *marked = [NSJSONSerialization dataWithJSONObject:json
        options:0 error:nil];
    if (!marked) return text;
    [CDSettings.shared bumpCounter:@"staff-devtools.readyMarked"];
    return [[NSString alloc] initWithData:marked
                                 encoding:NSUTF8StringEncoding] ?: text;
  } @catch (NSException *e) {
    [CDSettings.shared bumpCounter:@"staff-devtools.readySkipped"];
    return text;
  }
}

// READY only arrives readable on an uncompressed gateway, so while Staff
// DevTools is on, drop the compress= query item from gateway sockets.
static NSURL *CDGatewayURL(NSURL *url) {
  if (!CDStaffDevToolsOn() || !url) return url;
  NSURLComponents *parts =
      [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
  NSMutableArray *items = [NSMutableArray array];
  BOOL dropped = NO;
  for (NSURLQueryItem *item in parts.queryItems ?: @[]) {
    if ([item.name isEqualToString:@"compress"]) { dropped = YES; continue; }
    [items addObject:item];
  }
  if (!dropped) return url;
  parts.queryItems = items.count ? items : nil;
  [CDSettings.shared bumpCounter:@"staff-devtools.gatewayUncompressed"];
  return parts.URL ?: url;
}

void CDShowToast(NSString *message) {
  dispatch_async(dispatch_get_main_queue(), ^{
    UIWindow *window = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
      if ([scene isKindOfClass:UIWindowScene.class] &&
          scene.activationState == UISceneActivationStateForegroundActive) {
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows)
          if (!candidate.hidden && candidate.windowLevel == UIWindowLevelNormal)
            window = candidate;
      }
    }
    if (!window) return;
    CDThemeSuppressBegin();
    UILabel *toast = [UILabel new];
    toast.accessibilityIdentifier = @"cordz.menu";
    toast.text = message;
    toast.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    toast.textColor = UIColor.whiteColor;
    toast.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.92];
    toast.textAlignment = NSTextAlignmentCenter;
    toast.numberOfLines = 0;
    toast.layer.cornerRadius = 14;
    toast.clipsToBounds = YES;
    CGFloat width = MIN(window.bounds.size.width - 48, 340);
    CGSize fit = [toast sizeThatFits:CGSizeMake(width - 24, 200)];
    toast.frame = CGRectMake((window.bounds.size.width - width) / 2,
                             window.bounds.size.height - fit.height - 110,
                             width, fit.height + 20);
    CDThemeSuppressEnd();
    [window addSubview:toast];
    [UIView animateWithDuration:0.35 delay:2.2 options:0
        animations:^{ toast.alpha = 0; }
        completion:^(__unused BOOL done) { [toast removeFromSuperview]; }];
  });
}

// ---------------------------------------------------------------- safe mode

void CDFeaturesArmSafeMode(void) {
  // Constructor-time: persist the launch marker first, install nothing.
  NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
  BOOL previousDied = [defaults boolForKey:@"cordz.launch.inProgress"];
  CDSafeMode = previousDied || [defaults boolForKey:@"cordz.safeMode.force"];
  [defaults setBool:YES forKey:@"cordz.launch.inProgress"];
  [defaults synchronize];
  // A launch that survives 20 seconds is a clean launch.
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC),
                 dispatch_get_main_queue(), ^{
    [NSUserDefaults.standardUserDefaults
        setBool:NO forKey:@"cordz.launch.inProgress"];
  });
  CDLog(CDSafeMode ? @"safe mode armed: hooks paused this launch"
                   : @"safe mode armed: previous launch clean");
}

BOOL CDFeaturesSafeMode(void) { return CDSafeMode; }
NSInteger CDFeaturesStage(void) { return CDStage; }
void CDFeaturesMenuOpened(void) { CDMenuOpen = YES; }
void CDFeaturesMenuClosed(void) {
  CDMenuOpen = NO;
  CDFeaturesApply();
}

// ------------------------------------------------------- outgoing transforms

static NSString *CDStripTracking(NSString *text) {
  // ClearURLs: drop known tracking query parameters from links in text.
  static NSArray<NSString *> *params;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    params = @[ @"utm_source", @"utm_medium", @"utm_campaign", @"utm_term",
                @"utm_content", @"fbclid", @"gclid", @"igshid", @"si",
                @"feature", @"ref_src", @"mc_cid", @"mc_eid" ];
  });
  NSMutableString *result = [text mutableCopy];
  for (NSString *param in params) {
    NSString *pattern = [NSString
        stringWithFormat:@"([?&])%@=[^&\\s]*&?", param];
    NSRegularExpression *regex =
        [NSRegularExpression regularExpressionWithPattern:pattern
                                                  options:0 error:nil];
    [regex replaceMatchesInString:result options:0
                            range:NSMakeRange(0, result.length)
                     withTemplate:@"$1"];
  }
  [result replaceOccurrencesOfString:@"?&" withString:@"?"
                             options:0 range:NSMakeRange(0, result.length)];
  if ([result hasSuffix:@"?"] || [result hasSuffix:@"&"])
    [result deleteCharactersInRange:NSMakeRange(result.length - 1, 1)];
  return result;
}

static NSString *CDApplyTextRules(NSString *text, NSString *rulesText) {
  NSString *result = text;
  for (NSString *line in [rulesText componentsSeparatedByString:@"\n"]) {
    NSRange eq = [line rangeOfString:@"="];
    if (eq.location == NSNotFound || eq.location == 0) continue;
    NSString *find = [line substringToIndex:eq.location];
    NSString *replace = [line substringFromIndex:eq.location + 1];
    result = [result stringByReplacingOccurrencesOfString:find
                                               withString:replace];
  }
  return result;
}

static NSString *CDExpandCommands(NSString *text) {
  // CustomCommands: a message that is exactly /name expands to its text.
  if (![text hasPrefix:@"/"]) return text;
  NSString *name = [[text substringFromIndex:1]
      componentsSeparatedByString:@" "][0];
  NSString *rules = [CDSettings.shared stringForKey:@"cordz.mod.custom-commands.rules"];
  for (NSString *line in [rules componentsSeparatedByString:@"\n"]) {
    NSRange eq = [line rangeOfString:@"="];
    if (eq.location == NSNotFound) continue;
    NSString *key = [[line substringToIndex:eq.location]
        stringByTrimmingCharactersInSet:
            NSCharacterSet.whitespaceCharacterSet];
    if ([key isEqualToString:name] ||
        [key isEqualToString:[@"/" stringByAppendingString:name]]) {
      NSString *rest = text.length > name.length + 1
          ? [text substringFromIndex:name.length + 2] : @"";
      NSString *expanded = [[line substringFromIndex:eq.location + 1]
          stringByTrimmingCharactersInSet:
              NSCharacterSet.whitespaceCharacterSet];
      return rest.length ? [expanded stringByAppendingFormat:@" %@", rest]
                         : expanded;
    }
  }
  return text;
}


// BetterDiscord batch (beta.5): original Cordz implementations of
// BetterDiscord plugin ideas, credited on their cards. Outgoing-text
// transforms reuse the TextReplace hook family; scan mods reuse
// CDScanApply. Coming mods have no code here, honestly.

static NSString *CDMapChars(NSString *text, NSDictionary *map) {
  NSMutableString *result = [NSMutableString string];
  for (NSUInteger i = 0; i < text.length; i++) {
    NSString *ch = [text substringWithRange:NSMakeRange(i, 1)];
    [result appendString:map[ch] ?: ch];
  }
  return result;
}

static NSString *CDApplyFormatting(NSString *text) {
  // BetterFormattingRedux wrappers: ^^super^^ %%smallcaps%% ##fullwidth##
  // &&upside down&&. Unpaired markers are left alone.
  static NSDictionary *superMap, *smallMap, *flipMap;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    superMap = @{@"0":@"⁰",@"1":@"¹",@"2":@"²",@"3":@"³",@"4":@"⁴",
      @"5":@"⁵",@"6":@"⁶",@"7":@"⁷",@"8":@"⁸",@"9":@"⁹",@"a":@"ᵃ",
      @"b":@"ᵇ",@"c":@"ᶜ",@"d":@"ᵈ",@"e":@"ᵉ",@"f":@"ᶠ",@"g":@"ᵍ",
      @"h":@"ʰ",@"i":@"ⁱ",@"j":@"ʲ",@"k":@"ᵏ",@"l":@"ˡ",@"m":@"ᵐ",
      @"n":@"ⁿ",@"o":@"ᵒ",@"p":@"ᵖ",@"r":@"ʳ",@"s":@"ˢ",@"t":@"ᵗ",
      @"u":@"ᵘ",@"v":@"ᵛ",@"w":@"ʷ",@"x":@"ˣ",@"y":@"ʸ",@"z":@"ᶻ",
      @"+":@"⁺",@"-":@"⁻",@"=":@"⁼",@"(":@"⁽",@")":@"⁾"};
    smallMap = @{@"a":@"ᴀ",@"b":@"ʙ",@"c":@"ᴄ",@"d":@"ᴅ",@"e":@"ᴇ",
      @"f":@"ꜰ",@"g":@"ɢ",@"h":@"ʜ",@"i":@"ɪ",@"j":@"ᴊ",@"k":@"ᴋ",
      @"l":@"ʟ",@"m":@"ᴍ",@"n":@"ɴ",@"o":@"ᴏ",@"p":@"ᴘ",@"q":@"ǫ",
      @"r":@"ʀ",@"s":@"ꜱ",@"t":@"ᴛ",@"u":@"ᴜ",@"v":@"ᴠ",@"w":@"ᴡ",
      @"x":@"x",@"y":@"ʏ",@"z":@"ᴢ"};
    flipMap = @{@"a":@"ɐ",@"b":@"q",@"c":@"ɔ",@"d":@"p",@"e":@"ǝ",
      @"f":@"ɟ",@"g":@"ƃ",@"h":@"ɥ",@"i":@"ᴉ",@"j":@"ɾ",@"k":@"ʞ",
      @"l":@"l",@"m":@"ɯ",@"n":@"u",@"o":@"o",@"p":@"d",@"q":@"b",
      @"r":@"ɹ",@"s":@"s",@"t":@"ʇ",@"u":@"n",@"v":@"ʌ",@"w":@"ʍ",
      @"x":@"x",@"y":@"ʎ",@"z":@"z",@"?":@"¿",@"!":@"¡",@".":@"˙",
      @",":@"'",@"'":@",",@"(": @")",@")":@"(",@"[":@"]",@"]":@"["};
  });
  NSString *result = text;
  NSArray *wrappers = @[ @[ @"^^", superMap ], @[ @"%%", smallMap ] ];
  for (NSArray *wrapper in wrappers) {
    NSString *mark = wrapper[0];
    NSMutableString *built = [NSMutableString string];
    NSArray<NSString *> *parts =
        [result componentsSeparatedByString:mark];
    if (parts.count < 3 || parts.count % 2 == 0) continue;
    for (NSUInteger i = 0; i < parts.count; i++)
      [built appendString:i % 2 ? CDMapChars(parts[i].lowercaseString,
                                              wrapper[1])
                                 : parts[i]];
    result = built;
  }
  // ##fullwidth##: shift printable ASCII into the fullwidth block.
  NSArray<NSString *> *fw = [result componentsSeparatedByString:@"##"];
  if (fw.count >= 3 && fw.count % 2 == 1) {
    NSMutableString *built = [NSMutableString string];
    for (NSUInteger i = 0; i < fw.count; i++) {
      if (!(i % 2)) { [built appendString:fw[i]]; continue; }
      for (NSUInteger j = 0; j < fw[i].length; j++) {
        unichar c = [fw[i] characterAtIndex:j];
        if (c == ' ') [built appendString:@"　"];
        else if (c > 33 && c < 127)
          [built appendFormat:@"%C", (unichar)(c + 0xFEE0)];
        else [built appendFormat:@"%C", c];
      }
    }
    result = built;
  }
  // &&upside down&&: map then reverse.
  NSArray<NSString *> *ud = [result componentsSeparatedByString:@"&&"];
  if (ud.count >= 3 && ud.count % 2 == 1) {
    NSMutableString *built = [NSMutableString string];
    for (NSUInteger i = 0; i < ud.count; i++) {
      if (!(i % 2)) { [built appendString:ud[i]]; continue; }
      NSString *mapped = CDMapChars(ud[i].lowercaseString, flipMap);
      for (NSInteger j = (NSInteger)mapped.length - 1; j >= 0; j--)
        [built appendString:
            [mapped substringWithRange:NSMakeRange((NSUInteger)j, 1)]];
    }
    result = built;
  }
  return result;
}

static NSString *CDCapitaliseSentences(NSString *text) {
  // WriteUppercase: first letter of each sentence.
  NSMutableString *result = [text mutableCopy];
  BOOL capitalise = YES;
  for (NSUInteger i = 0; i < result.length; i++) {
    unichar c = [result characterAtIndex:i];
    if (capitalise && [[NSCharacterSet lowercaseLetterCharacterSet]
                           characterIsMember:c]) {
      NSString *ch = [result substringWithRange:NSMakeRange(i, 1)];
      [result replaceCharactersInRange:NSMakeRange(i, 1)
                            withString:ch.uppercaseString];
      capitalise = NO;
    } else if (c == '.' || c == '!' || c == '?' || c == '\n') {
      capitalise = YES;
    } else if (![[NSCharacterSet whitespaceCharacterSet]
                     characterIsMember:c]) {
      capitalise = NO;
    }
  }
  return result;
}

static NSString *CDCensorWords(NSString *text) {
  // ChatFilter: gear lists words; each becomes asterisks, whole-word,
  // case-insensitive, in messages you send.
  NSString *words = [CDSettings.shared
      stringForKey:@"cordz.mod.chat-filter.rules"];
  NSString *result = text;
  for (NSString *word in [words componentsSeparatedByCharactersInSet:
           NSCharacterSet.whitespaceAndNewlineCharacterSet]) {
    if (!word.length) continue;
    NSString *pattern = [NSString stringWithFormat:@"\\b%@\\b",
        [NSRegularExpression escapedPatternForString:word]];
    NSRegularExpression *regex = [NSRegularExpression
        regularExpressionWithPattern:pattern
                             options:NSRegularExpressionCaseInsensitive
                               error:nil];
    NSString *stars = [@"" stringByPaddingToLength:word.length
                                        withString:@"*"
                                   startingAtIndex:0];
    result = [regex stringByReplacingMatchesInString:result options:0
        range:NSMakeRange(0, result.length) withTemplate:stars];
  }
  return result;
}

static NSString *CDTransformOutgoing(NSString *content) {
  NSString *result = content;
  if (CDOn(@"custom-commands")) {
    NSString *next = CDExpandCommands(result);
    if (![next isEqualToString:result])
      [CDSettings.shared bumpCounter:@"custom-commands.fired"];
    result = next;
  }
  if (CDOn(@"text-replace")) {
    NSString *next = CDApplyTextRules(
        result, [CDSettings.shared stringForKey:@"cordz.mod.text-replace.rules"]);
    if (![next isEqualToString:result])
      [CDSettings.shared bumpCounter:@"text-replace.fired"];
    result = next;
  }
  if (CDOn(@"clear-urls")) {
    NSString *next = CDStripTracking(result);
    if (![next isEqualToString:result])
      [CDSettings.shared bumpCounter:@"clear-urls.fired"];
    result = next;
  }
  if (CDOn(@"send-timestamps") &&
      ([result containsString:@"{time}"] || [result containsString:@"{date}"])) {
    long long epoch = (long long)[NSDate.date timeIntervalSince1970];
    result = [result stringByReplacingOccurrencesOfString:@"{time}"
        withString:[NSString stringWithFormat:@"<t:%lld:t>", epoch]];
    result = [result stringByReplacingOccurrencesOfString:@"{date}"
        withString:[NSString stringWithFormat:@"<t:%lld:D>", epoch]];
    [CDSettings.shared bumpCounter:@"send-timestamps.fired"];
  }
  if (CDOn(@"silent-message-toggle")) {
    BOOL always = [CDSettings.shared
        boolForKey:@"cordz.mod.silent-message-toggle.always"];
    if (always && ![result hasPrefix:@"@silent "]) {
      result = [@"@silent " stringByAppendingString:result];
      [CDSettings.shared bumpCounter:@"silent-message-toggle.fired"];
    }
  }
  if (CDOn(@"better-formatting-redux")) {
    NSString *next = CDApplyFormatting(result);
    if (![next isEqualToString:result])
      [CDSettings.shared bumpCounter:@"better-formatting-redux.fired"];
    result = next;
  }
  if (CDOn(@"chat-filter")) {
    NSString *next = CDCensorWords(result);
    if (![next isEqualToString:result])
      [CDSettings.shared bumpCounter:@"chat-filter.fired"];
    result = next;
  }
  if (CDOn(@"write-uppercase")) {
    NSString *next = CDCapitaliseSentences(result);
    if (![next isEqualToString:result])
      [CDSettings.shared bumpCounter:@"write-uppercase.fired"];
    result = next;
  }
  if (CDOn(@"uncompressed-images") &&
      [result containsString:@"media.discordapp.net"]) {
    result = [result stringByReplacingOccurrencesOfString:
        @"media.discordapp.net" withString:@"cdn.discordapp.com"];
    [CDSettings.shared bumpCounter:@"uncompressed-images.fired"];
  }
  if (CDOn(@"google-search-replace") &&
      [result containsString:@"google.com/search?"]) {
    // Keep the query, swap the engine: .../search?q=x -> duckduckgo ?q=x
    NSRegularExpression *regex = [NSRegularExpression
        regularExpressionWithPattern:
            @"https?://(?:www\\.)?google\\.com/search\\?([^\\s]*?\\bq=[^\\s&]+)[^\\s]*"
        options:0 error:nil];
    NSString *next = [regex stringByReplacingMatchesInString:result options:0
        range:NSMakeRange(0, result.length)
        withTemplate:@"https://duckduckgo.com/?$1"];
    if (![next isEqualToString:result]) {
      result = next;
      [CDSettings.shared bumpCounter:@"google-search-replace.fired"];
    }
  }
  result = CDModsTransformOutgoing(result, nil);
  return result;
}

static NSData *CDRewriteMessageBody(NSData *body) {
  if (!body.length || body.length > 1024 * 1024) return body;
  NSDictionary *json = [NSJSONSerialization JSONObjectWithData:body
                                                       options:0 error:nil];
  if (![json isKindOfClass:NSDictionary.class]) return body;
  NSMutableDictionary *mutable = [json mutableCopy];
  BOOL changed = NO;
  NSString *content = mutable[@"content"];
  if ([content isKindOfClass:NSString.class]) {
    NSString *next = CDTransformOutgoing(content);
    if (![next isEqualToString:content]) {
      mutable[@"content"] = next;
      changed = YES;
    }
  }
  if (CDOn(@"no-reply-mention") && mutable[@"message_reference"]) {
    NSMutableDictionary *mentions =
        [mutable[@"allowed_mentions"] isKindOfClass:NSDictionary.class]
            ? [mutable[@"allowed_mentions"] mutableCopy]
            : [NSMutableDictionary dictionary];
    mentions[@"replied_user"] = @NO;
    mutable[@"allowed_mentions"] = mentions;
    changed = YES;
    [CDSettings.shared bumpCounter:@"no-reply-mention.fired"];
  }
  if (!changed) return body;
  NSData *next = [NSJSONSerialization dataWithJSONObject:mutable
                                                 options:0 error:nil];
  return next ?: body;
}

static NSData *CDAnonymiseMultipart(NSData *body) {
  // AnonymiseFileNames: rewrite filename="..." in small multipart uploads.
  if (!body.length || body.length > 25 * 1024 * 1024) return body;
  NSString *text = [[NSString alloc] initWithData:body
                                         encoding:NSISOLatin1StringEncoding];
  if (!text || ![text containsString:@"filename=\""]) return body;
  NSRegularExpression *regex = [NSRegularExpression
      regularExpressionWithPattern:@"filename=\"([^\"]*)\"" options:0
                             error:nil];
  __block BOOL changed = NO;
  NSMutableString *result = [text mutableCopy];
  NSArray *matches = [regex matchesInString:text options:0
                                      range:NSMakeRange(0, text.length)];
  for (NSTextCheckingResult *match in matches.reverseObjectEnumerator) {
    NSString *name = [text substringWithRange:[match rangeAtIndex:1]];
    NSString *ext = name.pathExtension;
    NSString *random = [NSUUID.UUID.UUIDString
        stringByReplacingOccurrencesOfString:@"-" withString:@""];
    NSString *replacement = ext.length
        ? [NSString stringWithFormat:@"filename=\"%@.%@\"",
              [random substringToIndex:12].lowercaseString, ext]
        : [NSString stringWithFormat:@"filename=\"%@\"",
              [random substringToIndex:12].lowercaseString];
    [result replaceCharactersInRange:match.range withString:replacement];
    changed = YES;
  }
  if (!changed) return body;
  [CDSettings.shared bumpCounter:@"anonymise-file-names.fired"];
  return [result dataUsingEncoding:NSISOLatin1StringEncoding] ?: body;
}

static NSURLRequest *CDRewriteRequest(NSURLRequest *request) {
  request = CDModsRewriteRequest(request);
  NSString *url = request.URL.absoluteString ?: @"";
  BOOL isDiscordAPI = [url containsString:@"discord.com/api"] ||
                      [url containsString:@"discordapp.com/api"];
  if (!isDiscordAPI || ![request.HTTPMethod isEqualToString:@"POST"])
    return request;
  BOOL isMessage = [url containsString:@"/messages"];
  BOOL isUpload = [url containsString:@"/attachments"] || isMessage;
  if (!isMessage && !isUpload) return request;
  NSData *body = request.HTTPBody;
  if (!body.length) return request;
  NSData *next = body;
  @try {
    if (isMessage) next = CDRewriteMessageBody(next);
    if (CDOn(@"anonymise-file-names")) next = CDAnonymiseMultipart(next);
  } @catch (NSException *e) {
    CDLog([NSString stringWithFormat:@"request rewrite failed: %@", e.reason]);
    return request;
  }
  if ([next isEqualToData:body]) return request;
  NSMutableURLRequest *mutable = [request mutableCopy];
  mutable.HTTPBody = next;
  [mutable setValue:[NSString stringWithFormat:@"%lu", (unsigned long)next.length]
      forHTTPHeaderField:@"Content-Length"];
  return mutable;
}

// ------------------------------------------------------------ swizzle helper

static BOOL CDSwizzle(Class cls, SEL original, SEL replacement) {
  if (!cls) return NO;
  Method orig = class_getInstanceMethod(cls, original);
  Method repl = class_getInstanceMethod(cls, replacement);
  if (!orig || !repl) return NO;
  if (class_addMethod(cls, original, method_getImplementation(repl),
                      method_getTypeEncoding(repl))) {
    class_replaceMethod(cls, replacement, method_getImplementation(orig),
                        method_getTypeEncoding(orig));
  } else {
    method_exchangeImplementations(orig, repl);
  }
  return YES;
}

@interface NSURLSession (Cordz)
- (NSURLSessionDataTask *)cd_dataTaskWithRequest:(NSURLRequest *)request
                               completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))handler;
- (NSURLSessionDataTask *)cd_dataTaskWithURL:(NSURL *)url
                           completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))handler;
- (NSURLSessionUploadTask *)cd_uploadTaskWithRequest:(NSURLRequest *)request
                                            fromData:(NSData *)bodyData
                                   completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))handler;
- (NSURLSessionWebSocketTask *)cd_webSocketTaskWithURL:(NSURL *)url;
- (NSURLSessionWebSocketTask *)cd_webSocketTaskWithRequest:(NSURLRequest *)request;
@end

static void (^CDWrapCompletion(NSURLRequest *request,
    void (^handler)(NSData *, NSURLResponse *, NSError *)))(NSData *, NSURLResponse *, NSError *) {
  NSTimeInterval startedAt = NSDate.date.timeIntervalSince1970;
  return ^(NSData *data, NSURLResponse *response, NSError *error) {
    if (!CDSafeMode) {
      @try { CDModsObserveResponse(request, data, response, error, startedAt); }
      @catch (NSException *e) { CDLog(e.reason ?: @"observe failed"); }
    }
    NSData *delivered = error ? data : CDStaffMarkedMeData(request, data);
    if (handler) handler(delivered, response, error);
  };
}

@implementation NSURLSession (Cordz)
- (NSURLSessionDataTask *)cd_dataTaskWithRequest:(NSURLRequest *)request
                               completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))handler {
  NSURLRequest *next = CDSafeMode ? request : CDRewriteRequest(request);
  return [self cd_dataTaskWithRequest:next
                    completionHandler:CDWrapCompletion(next, handler)];
}
- (NSURLSessionDataTask *)cd_dataTaskWithURL:(NSURL *)url
                           completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))handler {
  NSURLRequest *request = [NSURLRequest requestWithURL:url];
  NSURLRequest *next = CDSafeMode ? request : CDRewriteRequest(request);
  if ([next.URL isEqual:url])
    return [self cd_dataTaskWithURL:url
                  completionHandler:CDWrapCompletion(next, handler)];
  return [self cd_dataTaskWithRequest:next
                    completionHandler:CDWrapCompletion(next, handler)];
}
- (NSURLSessionUploadTask *)cd_uploadTaskWithRequest:(NSURLRequest *)request
                                            fromData:(NSData *)bodyData
                                   completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))handler {
  NSURLRequest *next = CDSafeMode ? request : CDRewriteRequest(request);
  NSData *nextBody = bodyData;
  if (!CDSafeMode && [CDSettings.shared modEnabled:@"anonymise-file-names"])
    nextBody = CDAnonymiseMultipart(bodyData);
  return [self cd_uploadTaskWithRequest:next fromData:nextBody
                      completionHandler:CDWrapCompletion(next, handler)];
}
- (NSURLSessionWebSocketTask *)cd_webSocketTaskWithURL:(NSURL *)url {
  NSURLSessionWebSocketTask *task =
      [self cd_webSocketTaskWithURL:CDGatewayURL(url)];
  if ([url.host containsString:@"discord"]) CDModsCaptureGatewayTask(task);
  return task;
}
- (NSURLSessionWebSocketTask *)cd_webSocketTaskWithRequest:(NSURLRequest *)request {
  NSURLRequest *next = request;
  NSURL *stripped = CDGatewayURL(request.URL);
  if (stripped && ![stripped isEqual:request.URL]) {
    NSMutableURLRequest *mutable = [request mutableCopy];
    mutable.URL = stripped;
    next = mutable;
  }
  NSURLSessionWebSocketTask *task = [self cd_webSocketTaskWithRequest:next];
  if ([request.URL.host containsString:@"discord"])
    CDModsCaptureGatewayTask(task);
  return task;
}
@end

@interface NSURLSessionWebSocketTask (Cordz)
- (void)cd_sendMessage:(NSURLSessionWebSocketMessage *)message
     completionHandler:(void (^)(NSError *))handler;
- (void)cd_receiveMessageWithCompletionHandler:
    (void (^)(NSURLSessionWebSocketMessage *, NSError *))handler;
@end

@implementation NSURLSessionWebSocketTask (Cordz)
- (void)cd_sendMessage:(NSURLSessionWebSocketMessage *)message
     completionHandler:(void (^)(NSError *))handler {
  if (!CDSafeMode && message.string &&
      !CDModsObserveGatewaySend(message.string)) {
    if (handler) handler(nil);
    return;
  }
  [self cd_sendMessage:message completionHandler:handler];
}
- (void)cd_receiveMessageWithCompletionHandler:
    (void (^)(NSURLSessionWebSocketMessage *, NSError *))handler {
  [self cd_receiveMessageWithCompletionHandler:
      ^(NSURLSessionWebSocketMessage *message, NSError *error) {
    NSURLSessionWebSocketMessage *delivered = message;
    if (!CDSafeMode && message.string) {
      CDModsObserveGatewayReceive(message.string);
      NSString *marked = CDStaffMarkedReady(message.string);
      if (![marked isEqualToString:message.string])
        delivered = [[NSURLSessionWebSocketMessage alloc]
            initWithString:marked];
    }
    if (handler) handler(delivered, error);
  }];
}
@end

@interface AVAudioPlayer (Cordz)
- (BOOL)cd_play;
@end

@implementation AVAudioPlayer (Cordz)
- (BOOL)cd_play {
  // OnePingPerDM: short notification sounds at most once per burst window.
  if (!CDSafeMode && [CDSettings.shared modEnabled:@"one-ping-per-dm"] &&
      self.duration > 0 && self.duration < 3.0) {
    static NSDate *lastPing;
    if (lastPing && -lastPing.timeIntervalSinceNow < 8.0) {
      [CDSettings.shared bumpCounter:@"one-ping-per-dm.fired"];
      return NO;
    }
    lastPing = NSDate.date;
  }
  return [self cd_play];
}
@end

@interface UIWindow (Cordz)
- (void)cd_motionEnded:(UIEventSubtype)motion withEvent:(UIEvent *)event;
@end

@implementation UIWindow (Cordz)
- (void)cd_motionEnded:(UIEventSubtype)motion withEvent:(UIEvent *)event {
  if (motion == UIEventSubtypeMotionShake) {
    [[NSNotificationCenter defaultCenter]
        postNotificationName:@"cordz.openMenu" object:nil];
  }
  [self cd_motionEnded:motion withEvent:event];
}
@end

// ------------------------------------------------------------------- scans

static void CDWalkViews(UIView *view, NSInteger depth,
                        void (^block)(UIView *)) {
  if (!view || depth > 14) return;
  block(view);
  for (UIView *sub in view.subviews) CDWalkViews(sub, depth + 1, block);
}

static UIWindow *CDKeyWindow(void) {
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

// ------------------------------------------------------------ theme engine
// Astral-style theming, original Cordz implementation: Discord's own dark
// palette is remapped to the selected theme palette everywhere it appears.
// Two paths feed the same mapping: setter interception (new views Discord
// colors after the theme is on) and a hierarchy walk (views already on
// screen, Phoenix surfaces included). Originals are recorded per view so
// the Discord theme restores them exactly. Saturated non-blurple colors
// (role colors, green/red states, user content) are never touched, and
// image/avatar/media views are skipped. Safe mode pauses the engine.

static BOOL CDThemeActive;
static BOOL CDThemeApplying;
static NSDictionary<NSString *, UIColor *> *CDThemePalette;
static NSMutableDictionary<NSString *, UIColor *> *CDThemeCache;
static NSMapTable<UIView *, NSMutableDictionary *> *CDThemeOriginals;
static NSInteger CDThemeRecoloredCount;
static NSInteger CDThemeLayerCount;
static NSInteger CDThemeWindowCount;
static NSInteger CDThemeSuppressDepth;
static NSMapTable<CALayer *, NSMutableDictionary *> *CDThemeLayerOriginals;

// Cordz builds its own views off-hierarchy, where the ancestor check
// cannot see the cordz.menu root yet. Builders bracket construction
// with suppress begin/end so menu colors are never remapped.
void CDThemeSuppressBegin(void) { CDThemeSuppressDepth++; }
void CDThemeSuppressEnd(void) {
  if (CDThemeSuppressDepth > 0) CDThemeSuppressDepth--;
}
static BOOL CDThemeWalkScheduled;

static void CDThemeRefreshState(void) {
  BOOL active = !CDSafeMode && CDOn(@"client-theme") &&
      ![CDSettings.shared.themeName isEqualToString:@"Discord"];
  if (active) {
    CDThemePalette = CDSettings.shared.themePalette;
    if (!CDThemeCache) CDThemeCache = [NSMutableDictionary dictionary];
    [CDThemeCache removeAllObjects];
  }
  CDThemeActive = active;
}

static BOOL CDThemeInMenu(UIView *view) {
  if (CDThemeSuppressDepth > 0) return YES;
  for (UIView *v = view; v; v = v.superview) {
    NSString *ident = v.accessibilityIdentifier;
    if ([ident isEqualToString:@"cordz.menu"] ||
        [ident isEqualToString:@"cordz.settingsSection"] ||
        v.tag == 0xC04D3)
      return YES;
  }
  return NO;
}

static BOOL CDThemeSkipView(UIView *view) {
  if ([view isKindOfClass:UIImageView.class]) return YES;
  NSString *name = NSStringFromClass(view.class);
  for (NSString *part in @[ @"Image", @"Avatar", @"Media", @"Video",
                            @"Sticker", @"Emoji", @"Photo" ])
    if ([name containsString:part]) return YES;
  return view.layer.contents != nil &&
      ![view isKindOfClass:UIButton.class] &&
      ![view isKindOfClass:UILabel.class];
}

// role: 0 background, 1 text, 2 tint/icon, 3 border
static UIColor *CDThemeMapColor(UIColor *color, NSInteger role) {
  if (!color || !CDThemeActive) return nil;
  CGFloat r, g, b, a;
  if (![color getRed:&r green:&g blue:&b alpha:&a] || a < 0.05) return nil;
  NSString *key = [NSString stringWithFormat:@"%ld-%02x%02x%02x-%02x",
      (long)role, (int)(r * 255), (int)(g * 255), (int)(b * 255),
      (int)(a * 255)];
  UIColor *cached = CDThemeCache[key];
  if (cached) return cached == (id)NSNull.null ? nil : cached;
  UIColor *mapped = nil;
  CGFloat hi = MAX(r, MAX(g, b)), lo = MIN(r, MIN(g, b));
  CGFloat sat = hi - lo;
  CGFloat lum = (r + g + b) / 3.0;
  NSDictionary *pal = CDThemePalette;
  BOOL blurple = b > 0.65 && b > r + 0.22 && g > 0.25 && g < 0.60;
  BOOL linkBlue = b > 0.75 && r < 0.15 && g > 0.45 && g < 0.80;
  if (blurple || linkBlue) {
    mapped = [pal[@"accent"] colorWithAlphaComponent:a];
  } else if (sat < 0.09) {
    // Discord's neutral dark scale, bucketed by lightness.
    if (role == 0) {
      if (lum < 0.075)
        mapped = [pal[@"bg"] colorWithAlphaComponent:a];
      else if (lum < 0.145)
        mapped = [pal[@"bg"] colorWithAlphaComponent:a];
      else if (lum < 0.23)
        mapped = [pal[@"card"] colorWithAlphaComponent:a];
      else if (lum < 0.34)
        mapped = [pal[@"elevated"] colorWithAlphaComponent:a];
      else if (lum < 0.48)
        mapped = [pal[@"elevated"] colorWithAlphaComponent:a];
    } else if (role == 1) {
      if (lum > 0.72)
        mapped = [pal[@"text"] colorWithAlphaComponent:a];
      else if (lum > 0.38)
        mapped = [pal[@"muted"] colorWithAlphaComponent:a];
    } else if (role == 2) {
      if (lum > 0.60)
        mapped = [pal[@"text"] colorWithAlphaComponent:a];
      else if (lum > 0.20)
        mapped = [pal[@"muted"] colorWithAlphaComponent:a];
    } else {
      if (lum > 0.10 && lum < 0.55)
        mapped = [pal[@"elevated"] colorWithAlphaComponent:a];
    }
  }
  CDThemeCache[key] = mapped ?: (id)NSNull.null;
  return mapped;
}

static NSMutableDictionary *CDThemeRecord(UIView *view) {
  if (!CDThemeOriginals)
    CDThemeOriginals = [NSMapTable weakToStrongObjectsMapTable];
  NSMutableDictionary *record = [CDThemeOriginals objectForKey:view];
  if (!record) {
    record = [NSMutableDictionary dictionary];
    [CDThemeOriginals setObject:record forKey:view];
  }
  return record;
}

// Record the original once (or refresh it when Discord sets a new color
// through an intercepted setter), then return the themed replacement.
static UIColor *CDThemeSwap(UIView *view, NSString *slot, UIColor *original,
                            NSInteger role, BOOL refresh) {
  UIColor *mapped = CDThemeMapColor(original, role);
  if (!mapped || [mapped isEqual:original]) return nil;
  NSMutableDictionary *record = CDThemeRecord(view);
  if (refresh || !record[slot])
    record[slot] = original ?: (id)NSNull.null;
  return mapped;
}

static NSAttributedString *CDThemeMapAttributed(UIView *view,
                                                NSAttributedString *text,
                                                BOOL refresh) {
  if (!text.length) return nil;
  __block BOOL changed = NO;
  NSMutableAttributedString *next = [text mutableCopy];
  [text enumerateAttribute:NSForegroundColorAttributeName
                   inRange:NSMakeRange(0, text.length)
                   options:0
                usingBlock:^(id value, NSRange range, BOOL *stop) {
    if (![value isKindOfClass:UIColor.class]) return;
    UIColor *mapped = CDThemeMapColor(value, 1);
    if (mapped) {
      [next addAttribute:NSForegroundColorAttributeName value:mapped
                   range:range];
      changed = YES;
    }
  }];
  if (!changed) return nil;
  NSMutableDictionary *record = CDThemeRecord(view);
  if (refresh || !record[@"attributed"])
    record[@"attributed"] = text;
  return next;
}

static NSInteger CDThemeRecolorView(UIView *view) {
  NSInteger changed = 0;
  if (CDThemeSkipView(view)) {
    // Template icons still follow the theme; photos never do.
    if ([view isKindOfClass:UIImageView.class]) {
      UIImageView *image = (UIImageView *)view;
      if (image.image.renderingMode == UIImageRenderingModeAlwaysTemplate) {
        UIColor *mapped =
            CDThemeSwap(view, @"tint", view.tintColor, 2, NO);
        if (mapped) { view.tintColor = mapped; changed++; }
      }
    }
    return changed;
  }
  UIColor *mapped = CDThemeSwap(view, @"bg", view.backgroundColor, 0, NO);
  if (mapped) { view.backgroundColor = mapped; changed++; }
  mapped = CDThemeSwap(view, @"tint", view.tintColor, 2, NO);
  if (mapped) { view.tintColor = mapped; changed++; }
  if (view.layer.backgroundColor) {
    UIColor *layerColor =
        [UIColor colorWithCGColor:view.layer.backgroundColor];
    mapped = CDThemeSwap(view, @"layerBg", layerColor, 0, NO);
    if (mapped) { view.layer.backgroundColor = mapped.CGColor; changed++; }
  }
  if (view.layer.borderColor && view.layer.borderWidth > 0) {
    UIColor *border = [UIColor colorWithCGColor:view.layer.borderColor];
    mapped = CDThemeSwap(view, @"layerBorder", border, 3, NO);
    if (mapped) { view.layer.borderColor = mapped.CGColor; changed++; }
  }
  if ([view.layer isKindOfClass:CAGradientLayer.class]) {
    CAGradientLayer *gradient = (CAGradientLayer *)view.layer;
    NSMutableArray *colors = [NSMutableArray array];
    BOOL gradientChanged = NO;
    for (id stop in gradient.colors ?: @[]) {
      UIColor *stopColor = [UIColor colorWithCGColor:(CGColorRef)stop];
      UIColor *stopMapped = CDThemeMapColor(stopColor, 0);
      [colors addObject:(id)(stopMapped ?: stopColor).CGColor];
      if (stopMapped) gradientChanged = YES;
    }
    if (gradientChanged) {
      NSMutableDictionary *record = CDThemeRecord(view);
      if (!record[@"gradient"]) record[@"gradient"] = gradient.colors;
      gradient.colors = colors;
      changed++;
    }
  }
  if ([view isKindOfClass:UILabel.class]) {
    UILabel *label = (UILabel *)view;
    NSAttributedString *attributed =
        CDThemeMapAttributed(view, label.attributedText, NO);
    if (attributed) { label.attributedText = attributed; changed++; }
    mapped = CDThemeSwap(view, @"text", label.textColor, 1, NO);
    if (mapped) { label.textColor = mapped; changed++; }
  }
  if ([view isKindOfClass:UIButton.class]) {
    UIButton *button = (UIButton *)view;
    mapped = CDThemeSwap(view, @"title",
        [button titleColorForState:UIControlStateNormal], 1, NO);
    if (mapped) {
      [button setTitleColor:mapped forState:UIControlStateNormal];
      changed++;
    }
  }
  if ([view isKindOfClass:UITextField.class]) {
    UITextField *field = (UITextField *)view;
    mapped = CDThemeSwap(view, @"text", field.textColor, 1, NO);
    if (mapped) { field.textColor = mapped; changed++; }
  }
  if ([view isKindOfClass:UITextView.class]) {
    UITextView *textView = (UITextView *)view;
    mapped = CDThemeSwap(view, @"text", textView.textColor, 1, NO);
    if (mapped) { textView.textColor = mapped; changed++; }
  }
  if ([view isKindOfClass:UISwitch.class]) {
    UISwitch *toggle = (UISwitch *)view;
    mapped = CDThemeSwap(view, @"switchOn", toggle.onTintColor, 2, NO);
    if (!mapped && toggle.onTintColor == nil) {
      // Default switch green is system-drawn; tint it with the accent.
      NSMutableDictionary *record = CDThemeRecord(view);
      if (!record[@"switchOn"]) record[@"switchOn"] = NSNull.null;
      mapped = CDThemePalette[@"accent"];
    }
    if (mapped) { toggle.onTintColor = mapped; changed++; }
  }
  if ([view isKindOfClass:UISlider.class]) {
    UISlider *slider = (UISlider *)view;
    mapped = CDThemeSwap(view, @"slider", slider.minimumTrackTintColor, 2, NO);
    if (mapped) { slider.minimumTrackTintColor = mapped; changed++; }
  }
  if ([view isKindOfClass:UITabBar.class]) {
    UITabBar *bar = (UITabBar *)view;
    mapped = CDThemeSwap(view, @"barTint", bar.barTintColor, 0, NO);
    if (mapped) { bar.barTintColor = mapped; changed++; }
    mapped = CDThemeSwap(view, @"barUnselected",
                         bar.unselectedItemTintColor, 2, NO);
    if (mapped) { bar.unselectedItemTintColor = mapped; changed++; }
  }
  if ([view isKindOfClass:UINavigationBar.class]) {
    UINavigationBar *bar = (UINavigationBar *)view;
    mapped = CDThemeSwap(view, @"barTint", bar.barTintColor, 0, NO);
    if (mapped) { bar.barTintColor = mapped; changed++; }
  }
  if ([view isKindOfClass:UISearchBar.class]) {
    UISearchBar *bar = (UISearchBar *)view;
    mapped = CDThemeSwap(view, @"barTint", bar.barTintColor, 0, NO);
    if (mapped) { bar.barTintColor = mapped; changed++; }
  }
  return changed;
}

// Phoenix surfaces are largely layer trees: colors live on sublayers
// (background/border, CATextLayer text, CAShapeLayer fill/stroke), not
// on UIViews. Walk every sublayer and remap the same way, recording
// originals for exact restore. Layers with bitmap contents (avatars,
// media, drawn text) keep their contents; only their flat colors move.
static NSMutableDictionary *CDThemeLayerRecord(CALayer *layer) {
  if (!CDThemeLayerOriginals)
    CDThemeLayerOriginals = [NSMapTable weakToStrongObjectsMapTable];
  NSMutableDictionary *record = [CDThemeLayerOriginals objectForKey:layer];
  if (!record) {
    record = [NSMutableDictionary dictionary];
    [CDThemeLayerOriginals setObject:record forKey:layer];
  }
  return record;
}

static NSInteger CDThemeRecolorLayer(CALayer *layer, NSInteger depth,
                                     NSInteger *budget) {
  if (!layer || depth > 32 || *budget <= 0) return 0;
  (*budget)--;
  NSInteger changed = 0;
  struct { NSString *slot; CGColorRef color; NSInteger role; } slots[4];
  NSInteger slotCount = 0;
  slots[slotCount++] = (typeof(slots[0])){@"bg", layer.backgroundColor, 0};
  if (layer.borderWidth > 0)
    slots[slotCount++] = (typeof(slots[0])){@"border", layer.borderColor, 3};
  if ([layer isKindOfClass:CATextLayer.class])
    slots[slotCount++] = (typeof(slots[0])){
        @"text", ((CATextLayer *)layer).foregroundColor, 1};
  if ([layer isKindOfClass:CAShapeLayer.class]) {
    CAShapeLayer *shape = (CAShapeLayer *)layer;
    slots[slotCount++] = (typeof(slots[0])){@"fill", shape.fillColor, 0};
    if (slotCount < 4)
      slots[slotCount++] = (typeof(slots[0])){@"stroke", shape.strokeColor, 2};
  }
  for (NSInteger i = 0; i < slotCount; i++) {
    if (!slots[i].color) continue;
    UIColor *original = [UIColor colorWithCGColor:slots[i].color];
    UIColor *mapped = CDThemeMapColor(original, slots[i].role);
    if (!mapped || [mapped isEqual:original]) continue;
    NSMutableDictionary *record = CDThemeLayerRecord(layer);
    if (!record[slots[i].slot]) record[slots[i].slot] = original;
    if ([slots[i].slot isEqualToString:@"bg"])
      layer.backgroundColor = mapped.CGColor;
    else if ([slots[i].slot isEqualToString:@"border"])
      layer.borderColor = mapped.CGColor;
    else if ([slots[i].slot isEqualToString:@"text"])
      ((CATextLayer *)layer).foregroundColor = mapped.CGColor;
    else if ([slots[i].slot isEqualToString:@"fill"])
      ((CAShapeLayer *)layer).fillColor = mapped.CGColor;
    else
      ((CAShapeLayer *)layer).strokeColor = mapped.CGColor;
    changed++;
  }
  if ([layer isKindOfClass:CAGradientLayer.class]) {
    CAGradientLayer *gradient = (CAGradientLayer *)layer;
    NSMutableArray *colors = [NSMutableArray array];
    BOOL gradientChanged = NO;
    for (id stop in gradient.colors ?: @[]) {
      UIColor *stopColor = [UIColor colorWithCGColor:(CGColorRef)stop];
      UIColor *stopMapped = CDThemeMapColor(stopColor, 0);
      [colors addObject:(id)(stopMapped ?: stopColor).CGColor];
      if (stopMapped) gradientChanged = YES;
    }
    if (gradientChanged) {
      NSMutableDictionary *record = CDThemeLayerRecord(layer);
      if (!record[@"gradient"]) record[@"gradient"] = gradient.colors;
      gradient.colors = colors;
      changed++;
    }
  }
  for (CALayer *sub in [layer.sublayers copy])
    changed += CDThemeRecolorLayer(sub, depth + 1, budget);
  if (changed) [layer setNeedsDisplay];
  return changed;
}

static void CDThemeWalk(UIView *view, NSInteger depth, NSInteger *budget,
                        NSInteger *changed) {
  if (!view || depth > 32 || *budget <= 0) return;
  (*budget)--;
  if (CDThemeInMenu(view)) return;
  NSInteger viewChanged = CDThemeRecolorView(view);
  NSInteger layerBudget = 6000;
  NSInteger layerChanged =
      CDThemeRecolorLayer(view.layer, 0, &layerBudget);
  CDThemeLayerCount += layerChanged;
  if (viewChanged || layerChanged) [view setNeedsDisplay];
  *changed += viewChanged + layerChanged;
  for (UIView *sub in [view.subviews copy])
    CDThemeWalk(sub, depth + 1, budget, changed);
}

static void CDThemeRestoreAll(void) {
  if (!CDThemeOriginals && !CDThemeLayerOriginals) return;
  CDThemeApplying = YES;
  @try {
    for (UIView *view in [[CDThemeOriginals keyEnumerator] allObjects]) {
      NSDictionary *record = [CDThemeOriginals objectForKey:view];
      for (NSString *slot in record) {
        id original = record[slot];
        UIColor *color =
            original == NSNull.null ? nil : (UIColor *)original;
        if ([slot isEqualToString:@"bg"]) view.backgroundColor = color;
        else if ([slot isEqualToString:@"tint"]) view.tintColor = color;
        else if ([slot isEqualToString:@"layerBg"])
          view.layer.backgroundColor = color.CGColor;
        else if ([slot isEqualToString:@"layerBorder"])
          view.layer.borderColor = color.CGColor;
        else if ([slot isEqualToString:@"gradient"] &&
                 [view.layer isKindOfClass:CAGradientLayer.class])
          ((CAGradientLayer *)view.layer).colors =
              original == NSNull.null ? nil : original;
        else if ([slot isEqualToString:@"attributed"] &&
                 [view isKindOfClass:UILabel.class])
          ((UILabel *)view).attributedText =
              original == NSNull.null ? nil : original;
        else if ([slot isEqualToString:@"text"]) {
          if ([view isKindOfClass:UILabel.class])
            ((UILabel *)view).textColor = color;
          else if ([view isKindOfClass:UITextField.class])
            ((UITextField *)view).textColor = color;
          else if ([view isKindOfClass:UITextView.class])
            ((UITextView *)view).textColor = color;
        } else if ([slot isEqualToString:@"title"] &&
                   [view isKindOfClass:UIButton.class])
          [(UIButton *)view setTitleColor:color
                                 forState:UIControlStateNormal];
        else if ([slot isEqualToString:@"switchOn"] &&
                 [view isKindOfClass:UISwitch.class])
          ((UISwitch *)view).onTintColor = color;
        else if ([slot isEqualToString:@"slider"] &&
                 [view isKindOfClass:UISlider.class])
          ((UISlider *)view).minimumTrackTintColor = color;
        else if ([slot isEqualToString:@"barTint"]) {
          if ([view isKindOfClass:UITabBar.class])
            ((UITabBar *)view).barTintColor = color;
          else if ([view isKindOfClass:UINavigationBar.class])
            ((UINavigationBar *)view).barTintColor = color;
          else if ([view isKindOfClass:UISearchBar.class])
            ((UISearchBar *)view).barTintColor = color;
        } else if ([slot isEqualToString:@"barUnselected"] &&
                   [view isKindOfClass:UITabBar.class])
          ((UITabBar *)view).unselectedItemTintColor = color;
      }
    }
  } @catch (NSException *e) {
    CDLog([NSString stringWithFormat:@"theme restore failed: %@", e.reason]);
  }
  for (CALayer *layer in [[CDThemeLayerOriginals keyEnumerator] allObjects]) {
    NSDictionary *record = [CDThemeLayerOriginals objectForKey:layer];
    for (NSString *slot in record) {
      id original = record[slot];
      UIColor *color = original == NSNull.null ? nil : (UIColor *)original;
      if ([slot isEqualToString:@"bg"])
        layer.backgroundColor = color.CGColor;
      else if ([slot isEqualToString:@"border"])
        layer.borderColor = color.CGColor;
      else if ([slot isEqualToString:@"text"] &&
               [layer isKindOfClass:CATextLayer.class])
        ((CATextLayer *)layer).foregroundColor = color.CGColor;
      else if ([slot isEqualToString:@"fill"] &&
               [layer isKindOfClass:CAShapeLayer.class])
        ((CAShapeLayer *)layer).fillColor = color.CGColor;
      else if ([slot isEqualToString:@"stroke"] &&
               [layer isKindOfClass:CAShapeLayer.class])
        ((CAShapeLayer *)layer).strokeColor = color.CGColor;
      else if ([slot isEqualToString:@"gradient"] &&
               [layer isKindOfClass:CAGradientLayer.class])
        ((CAGradientLayer *)layer).colors =
            original == NSNull.null ? nil : original;
    }
    [layer setNeedsDisplay];
  }
  [CDThemeLayerOriginals removeAllObjects];
  [CDThemeOriginals removeAllObjects];
  CDThemeRecoloredCount = 0;
  CDThemeLayerCount = 0;
  CDThemeApplying = NO;
}

static void CDThemeApplyAll(void) {
  CDThemeRefreshState();
  if (!CDThemeActive) {
    CDThemeRestoreAll();
    return;
  }
  @try {
    CDThemeApplying = YES;
    NSInteger changed = 0;
    CDThemeLayerCount = 0;
    CDThemeWindowCount = 0;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
      if (![scene isKindOfClass:UIWindowScene.class]) continue;
      for (UIWindow *window in ((UIWindowScene *)scene).windows) {
        if (window.hidden) continue;
        CDThemeWindowCount++;
        NSInteger budget = 12000;
        CDThemeWalk(window, 0, &budget, &changed);
        window.tintColor = CDThemePalette[@"accent"];
      }
    }
    CDThemeRecoloredCount = changed;
    CDThemeApplying = NO;
  } @catch (NSException *e) {
    CDThemeApplying = NO;
    CDLog([NSString stringWithFormat:@"theme apply failed: %@", e.reason]);
  }
}

static void CDScheduleThemeWalk(void) {
  if (!CDThemeActive || CDThemeWalkScheduled || CDThemeApplying) return;
  CDThemeWalkScheduled = YES;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                 dispatch_get_main_queue(), ^{
    CDThemeWalkScheduled = NO;
    CDThemeApplyAll();
  });
}

// Setter interception: colors Discord sets after the theme turns on are
// remapped on the way in; the original is recorded for exact restore.
@interface UIView (CordzTheme)
- (void)cd_setBackgroundColor:(UIColor *)color;
- (void)cd_setTintColor:(UIColor *)color;
@end
@implementation UIView (CordzTheme)
- (void)cd_setBackgroundColor:(UIColor *)color {
  if (CDThemeActive && !CDThemeApplying && !CDThemeInMenu(self) &&
      !CDThemeSkipView(self)) {
    UIColor *mapped = CDThemeSwap(self, @"bg", color, 0, YES);
    if (mapped) { [self cd_setBackgroundColor:mapped]; return; }
  }
  [self cd_setBackgroundColor:color];
}
- (void)cd_setTintColor:(UIColor *)color {
  if (CDThemeActive && !CDThemeApplying && !CDThemeInMenu(self)) {
    UIColor *mapped = CDThemeSwap(self, @"tint", color, 2, YES);
    if (mapped) { [self cd_setTintColor:mapped]; return; }
  }
  [self cd_setTintColor:color];
}
@end

@interface UILabel (CordzTheme)
- (void)cd_setTextColor:(UIColor *)color;
- (void)cd_setAttributedText:(NSAttributedString *)text;
@end
@implementation UILabel (CordzTheme)
- (void)cd_setTextColor:(UIColor *)color {
  if (CDThemeActive && !CDThemeApplying && !CDThemeInMenu(self)) {
    UIColor *mapped = CDThemeSwap(self, @"text", color, 1, YES);
    if (mapped) { [self cd_setTextColor:mapped]; return; }
  }
  [self cd_setTextColor:color];
}
- (void)cd_setAttributedText:(NSAttributedString *)text {
  if (CDThemeActive && !CDThemeApplying && !CDThemeInMenu(self)) {
    NSAttributedString *mapped = CDThemeMapAttributed(self, text, YES);
    if (mapped) { [self cd_setAttributedText:mapped]; return; }
  }
  [self cd_setAttributedText:text];
}
@end

@interface UIButton (CordzTheme)
- (void)cd_setTitleColor:(UIColor *)color forState:(UIControlState)state;
@end
@implementation UIButton (CordzTheme)
- (void)cd_setTitleColor:(UIColor *)color forState:(UIControlState)state {
  if (CDThemeActive && !CDThemeApplying && state == UIControlStateNormal &&
      !CDThemeInMenu(self)) {
    UIColor *mapped = CDThemeSwap(self, @"title", color, 1, YES);
    if (mapped) { [self cd_setTitleColor:mapped forState:state]; return; }
  }
  [self cd_setTitleColor:color forState:state];
}
@end

// Phoenix sets colors on layers directly, often after a walk has passed.
// Intercept those setters too; menu layers (delegate view inside the
// menu, or any layer while Cordz is building) are never remapped.
static BOOL CDThemeLayerInMenu(CALayer *layer) {
  if (CDThemeSuppressDepth > 0) return YES;
  id delegate = layer.delegate;
  return [delegate isKindOfClass:UIView.class] &&
      CDThemeInMenu((UIView *)delegate);
}

static CGColorRef CDThemeLayerSwap(CALayer *layer, NSString *slot,
                                   CGColorRef color, NSInteger role) {
  if (!color || !CDThemeActive || CDThemeApplying ||
      CDThemeLayerInMenu(layer))
    return nil;
  UIColor *original = [UIColor colorWithCGColor:color];
  UIColor *mapped = CDThemeMapColor(original, role);
  if (!mapped || [mapped isEqual:original]) return nil;
  NSMutableDictionary *record = CDThemeLayerRecord(layer);
  record[slot] = original;
  return mapped.CGColor;
}

@interface CALayer (CordzTheme)
- (void)cd_setBackgroundColor:(CGColorRef)color;
- (void)cd_setBorderColor:(CGColorRef)color;
@end
@implementation CALayer (CordzTheme)
- (void)cd_setBackgroundColor:(CGColorRef)color {
  CGColorRef mapped = CDThemeLayerSwap(self, @"bg", color, 0);
  [self cd_setBackgroundColor:mapped ?: color];
}
- (void)cd_setBorderColor:(CGColorRef)color {
  CGColorRef mapped = CDThemeLayerSwap(self, @"border", color, 3);
  [self cd_setBorderColor:mapped ?: color];
}
@end

@interface CATextLayer (CordzTheme)
- (void)cd_setForegroundColor:(CGColorRef)color;
@end
@implementation CATextLayer (CordzTheme)
- (void)cd_setForegroundColor:(CGColorRef)color {
  CGColorRef mapped = CDThemeLayerSwap(self, @"text", color, 1);
  [self cd_setForegroundColor:mapped ?: color];
}
@end

@interface CAShapeLayer (CordzTheme)
- (void)cd_setFillColor:(CGColorRef)color;
- (void)cd_setStrokeColor:(CGColorRef)color;
@end
@implementation CAShapeLayer (CordzTheme)
- (void)cd_setFillColor:(CGColorRef)color {
  CGColorRef mapped = CDThemeLayerSwap(self, @"fill", color, 0);
  [self cd_setFillColor:mapped ?: color];
}
- (void)cd_setStrokeColor:(CGColorRef)color {
  CGColorRef mapped = CDThemeLayerSwap(self, @"stroke", color, 2);
  [self cd_setStrokeColor:mapped ?: color];
}
@end

static NSDictionary<NSString *, NSString *> *CDParseRenameRules(
    NSString *rules) {
  // EditChannels/EditRoles gear: one old=new per line, exact label match.
  NSMutableDictionary *result = [NSMutableDictionary dictionary];
  for (NSString *line in [rules componentsSeparatedByString:@"\n"]) {
    NSRange eq = [line rangeOfString:@"="];
    if (eq.location == NSNotFound || !eq.location) continue;
    NSString *old = [[line substringToIndex:eq.location]
        stringByTrimmingCharactersInSet:
            NSCharacterSet.whitespaceCharacterSet];
    NSString *newName = [[line substringFromIndex:eq.location + 1]
        stringByTrimmingCharactersInSet:
            NSCharacterSet.whitespaceCharacterSet];
    if (old.length && newName.length) result[old] = newName;
  }
  return result;
}

static void CDScanApply(void) {
  if (CDSafeMode || CDMenuOpen) return;
  UIWindow *window = CDKeyWindow();
  if (!window) return;
  BOOL noPending = CDOn(@"no-pending-count");
  BOOL noTyping = CDOn(@"no-typing-animation");
  BOOL quotes = CDOn(@"loading-quotes");
  BOOL hideDisabled = CDOn(@"hide-disabled-emojis");
  BOOL chatNames = CDOn(@"better-chat-names");
  BOOL hideChatIcons = CDOn(@"hide-chat-icons");
  BOOL nsfwTag = CDOn(@"better-nsfw-tag");
  BOOL editChannels = CDOn(@"edit-channels");
  BOOL editRoles = CDOn(@"edit-roles");
  BOOL hideEmbedLink = CDOn(@"hide-embed-link");
  if (!noPending && !noTyping && !quotes && !hideDisabled &&
      !chatNames && !hideChatIcons && !nsfwTag && !editChannels &&
      !editRoles && !hideEmbedLink)
    return;
  @try {
    NSArray<NSString *> *quoteLines =
        [[CDSettings.shared stringForKey:@"cordz.mod.loading-quotes.rules"]
            componentsSeparatedByString:@"\n"];
    NSDictionary *channelRenames = editChannels
        ? CDParseRenameRules([CDSettings.shared
              stringForKey:@"cordz.mod.edit-channels.rules"]) : @{};
    NSDictionary *roleRenames = editRoles
        ? CDParseRenameRules([CDSettings.shared
              stringForKey:@"cordz.mod.edit-roles.rules"]) : @{};
    CDWalkViews(window, 0, ^(UIView *view) {
      if (noPending && [view isKindOfClass:UITabBar.class]) {
        for (UITabBarItem *item in ((UITabBar *)view).items)
          if (item.badgeValue) {
            item.badgeValue = nil;
            [CDSettings.shared bumpCounter:@"no-pending-count.fired"];
          }
      }
      if (hideDisabled && view.alpha > 0 && view.alpha < 0.6 &&
          view.bounds.size.width >= 24 && view.bounds.size.width <= 64 &&
          view.bounds.size.height >= 24 && view.bounds.size.height <= 64 &&
          (view.accessibilityLabel.length ||
           [view isKindOfClass:UIButton.class])) {
        // HideDisabledEmojis: dimmed picker cells are the disabled ones.
        // Fail open: only small square dimmed cells, tagged for restore.
        view.hidden = YES;
        view.tag = 0xC04DE;
        [CDSettings.shared bumpCounter:@"hide-disabled-emojis.fired"];
      }
      if (hideChatIcons && [view isKindOfClass:UIButton.class] &&
          !view.hidden) {
        NSString *a11y = view.accessibilityLabel.lowercaseString ?: @"";
        if ([a11y containsString:@"gift"] || [a11y containsString:@"gif"] ||
            [a11y containsString:@"sticker"] ||
            [a11y containsString:@"apps"]) {
          view.hidden = YES;
          view.tag = 0xC04DF;
          [CDSettings.shared bumpCounter:@"hide-chat-icons.fired"];
        }
      }
      if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        NSString *text = label.text ?: @"";
        if (noTyping && [text.lowercaseString containsString:@"is typing"]) {
          // Keep the words, drop the animated dots that follow them.
          label.text = [text stringByReplacingOccurrencesOfString:@"..."
                                                       withString:@""];
          [CDSettings.shared bumpCounter:@"no-typing-animation.fired"];
        }
        if (chatNames && text.length > 1 && text.length < 40 &&
            ![text containsString:@" "] &&
            ([text containsString:@"-"] || [text containsString:@"_"]) &&
            [text isEqualToString:text.lowercaseString]) {
          // BetterChatNames: channel-style names only (no spaces,
          // lowercase, dash/underscore), never message text.
          NSMutableArray<NSString *> *words = [NSMutableArray array];
          for (NSString *word in [text componentsSeparatedByCharactersInSet:
                   [NSCharacterSet characterSetWithCharactersInString:@"-_"]])
            if (word.length)
              [words addObject:[word stringByReplacingCharactersInRange:
                  NSMakeRange(0, 1)
                  withString:[word substringToIndex:1].uppercaseString]];
          NSString *pretty = [words componentsJoinedByString:@" "];
          if (pretty.length && ![pretty isEqualToString:text]) {
            label.text = pretty;
            [CDSettings.shared bumpCounter:@"better-chat-names.fired"];
          }
        }
        if (nsfwTag && text.length < 60 &&
            [text.lowercaseString containsString:@"nsfw"] &&
            ![text hasPrefix:@"[NSFW]"]) {
          label.text = [@"[NSFW] " stringByAppendingString:text];
          [CDSettings.shared bumpCounter:@"better-nsfw-tag.fired"];
          text = label.text;
        }
        NSString *renamed = channelRenames[text] ?: roleRenames[text];
        if (renamed.length && ![renamed isEqualToString:text]) {
          label.text = renamed;
          [CDSettings.shared bumpCounter:channelRenames[text]
              ? @"edit-channels.fired" : @"edit-roles.fired"];
          text = renamed;
        }
        if (hideEmbedLink && !label.hidden &&
            ([text hasPrefix:@"https://"] || [text hasPrefix:@"http://"]) &&
            ![text containsString:@" "] && label.font.pointSize <= 13) {
          // Bare small link label under an embed, not message text.
          label.hidden = YES;
          label.tag = 0xC04E0;
          [CDSettings.shared bumpCounter:@"hide-embed-link.fired"];
        }
        if (quotes && quoteLines.count &&
            ([text containsString:@"Did you know"] ||
             [text containsString:@"Loading"])) {
          NSString *quote = quoteLines[arc4random_uniform((uint32_t)quoteLines.count)];
          if (quote.length && ![text isEqualToString:quote]) {
            label.text = quote;
            [CDSettings.shared bumpCounter:@"loading-quotes.fired"];
          }
        }
      }
    });
  } @catch (NSException *e) {
    CDLog([NSString stringWithFormat:@"scan apply failed: %@", e.reason]);
  }
}

// ------------------------------------------------------ Discord Settings entry
//
// The Cordz category belongs INSIDE Discord's Settings sheet, above
// "Account Settings" (approved mockup). Phoenix does not guarantee plain
// UILabels, so detection reads every text surface a view exposes (label
// text, button titles, placeholders, accessibility label/value/elements),
// walks deeper than the old depth-14 scan, checks every normal window, and
// re-scans on layout/appearance, not only on the 2.5s timer. Insertion is
// tagged and idempotent; the pill is only a fallback when insertion fails.
// This runs in safe mode too: the menu entry is safe mode's whole point.

static NSString *CDSettingsMissReason = @"not scanned yet";
static BOOL CDSettingsDetectedState;
static BOOL CDSettingsInsertedState;
static BOOL CDPillShownState;
static NSTimeInterval CDLastSettingsScan;
static BOOL CDSettingsScanScheduled;
static __weak UIView *CDSettingsSectionView;
static __weak UIButton *CDSettingsPillView;

static void CDSettingsEntryScan(void);

static void CDScheduleSettingsScan(void) {
  if (CDMenuOpen || CDSettingsScanScheduled) return;
  CDSettingsScanScheduled = YES;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                 dispatch_get_main_queue(), ^{
    CDSettingsScanScheduled = NO;
    CDSettingsEntryScan();
  });
}

@interface UIView (CordzSettingsScan)
- (void)cd_layoutSubviews;
@end

@implementation UIView (CordzSettingsScan)
- (void)cd_layoutSubviews {
  [self cd_layoutSubviews];
  // Cheap: coalesced + throttled inside the scan. Layout is when Phoenix
  // rows actually appear, long before the next timer tick.
  CDScheduleSettingsScan();
  CDScheduleThemeWalk();
}
@end

@interface UIViewController (CordzSettingsScan)
- (void)cd_viewDidAppear:(BOOL)animated;
@end

@implementation UIViewController (CordzSettingsScan)
- (void)cd_viewDidAppear:(BOOL)animated {
  [self cd_viewDidAppear:animated];
  CDScheduleSettingsScan();
  CDScheduleThemeWalk();
}
@end

static NSString *CDNormalizeText(NSString *text) {
  if (![text isKindOfClass:NSString.class]) return @"";
  return [text stringByTrimmingCharactersInSet:
      NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static void CDCollectTexts(UIView *view, NSMutableArray<NSString *> *out) {
  if ([view isKindOfClass:UILabel.class]) {
    UILabel *label = (UILabel *)view;
    [out addObject:CDNormalizeText(label.text)];
    [out addObject:CDNormalizeText(label.attributedText.string)];
  }
  if ([view isKindOfClass:UIButton.class]) {
    UIButton *button = (UIButton *)view;
    [out addObject:CDNormalizeText([button titleForState:UIControlStateNormal])];
    [out addObject:CDNormalizeText(button.titleLabel.text)];
  }
  if ([view isKindOfClass:UITextField.class]) {
    UITextField *field = (UITextField *)view;
    [out addObject:CDNormalizeText(field.placeholder)];
    [out addObject:CDNormalizeText(field.text)];
  }
  if ([view isKindOfClass:UISearchBar.class])
    [out addObject:CDNormalizeText(((UISearchBar *)view).placeholder)];
  [out addObject:CDNormalizeText(view.accessibilityLabel)];
  [out addObject:CDNormalizeText(view.accessibilityValue)];
  [out addObject:CDNormalizeText(view.accessibilityHint)];
}

// Phoenix may expose rows only as accessibility elements. Walk those too,
// bounded, attributing any hit to the containing view for anchoring.
static void CDCollectAccessibilityTexts(id element, NSInteger depth,
                                        NSInteger *budget,
                                        NSMutableArray<NSString *> *out) {
  if (!element || depth > 6 || *budget <= 0) return;
  (*budget)--;
  @try {
    if ([element respondsToSelector:@selector(accessibilityLabel)])
      [out addObject:CDNormalizeText([element accessibilityLabel])];
    if ([element respondsToSelector:@selector(accessibilityValue)])
      [out addObject:CDNormalizeText([element accessibilityValue])];
    NSArray *children = nil;
    if ([element respondsToSelector:@selector(accessibilityElements)])
      children = [element accessibilityElements];
    for (id child in children)
      CDCollectAccessibilityTexts(child, depth + 1, budget, out);
  } @catch (NSException *e) {
  }
}

static UIView *CDBuildSettingsSectionInner(CGFloat width) {
  // Match Discord's own Settings rows (Get Nitro / Account): dark grey
  // card, plain white SF icons with no tiles, same row height, font,
  // chevron and hairline inset, header styled like "Account Settings".
  CGFloat rowHeight = 56;
  CGFloat headerHeight = 36;
  NSArray *rows = @[
    @[ @"cordz", @"sparkles", @"cordz" ],
    @[ @"plugins", @"puzzlepiece.extension", @"plugins" ],
    @[ @"design", @"paintpalette", @"design" ],
    @[ @"marketplace", @"storefront", @"marketplace" ],
    @[ @"updates", @"arrow.down.circle", @"updates" ],
  ];
  CGFloat height = headerHeight + rowHeight * rows.count + 16;
  UIView *section = [[UIView alloc]
      initWithFrame:CGRectMake(0, 0, width, height)];
  section.tag = 0xC04D3;
  section.accessibilityIdentifier = @"cordz.settingsSection";
  section.backgroundColor = UIColor.clearColor;
  section.autoresizingMask = UIViewAutoresizingFlexibleWidth;

  UILabel *header = [[UILabel alloc]
      initWithFrame:CGRectMake(2, 0, width - 2, headerHeight)];
  header.text = @"cordz";
  header.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
  header.textColor = [CDSettings colorFromHex:@"#f2f3f5"];
  header.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  [section addSubview:header];

  UIView *card = [[UIView alloc]
      initWithFrame:CGRectMake(0, headerHeight, width,
                               rowHeight * rows.count)];
  card.backgroundColor = [CDSettings colorFromHex:@"#2c2c32"];
  card.layer.cornerRadius = 20;
  card.clipsToBounds = YES;
  card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  [section addSubview:card];

  NSInteger index = 0;
  for (NSArray *row in rows) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.frame = CGRectMake(0, index * rowHeight, width, rowHeight);
    button.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    button.accessibilityIdentifier = row[2];
    button.accessibilityLabel = row[0];
    [button addTarget:[CDSettings class]
               action:@selector(cdOpenMenuPageButton:)
     forControlEvents:UIControlEventTouchUpInside];
    UIImageView *icon = [[UIImageView alloc]
        initWithImage:[UIImage systemImageNamed:row[1]]];
    icon.tintColor = UIColor.whiteColor;
    icon.contentMode = UIViewContentModeScaleAspectFit;
    icon.frame = CGRectMake(16, (rowHeight - 24) / 2, 24, 24);
    icon.userInteractionEnabled = NO;
    [button addSubview:icon];
    UILabel *title = [[UILabel alloc]
        initWithFrame:CGRectMake(54, 0, width - 54 - 36, rowHeight)];
    title.text = row[0];
    title.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
    title.textColor = [CDSettings colorFromHex:@"#f3f3f3"];
    title.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    title.userInteractionEnabled = NO;
    [button addSubview:title];
    UIImageView *chevron = [[UIImageView alloc]
        initWithImage:[UIImage systemImageNamed:@"chevron.right"]];
    chevron.tintColor = [CDSettings colorFromHex:@"#949ba4"];
    chevron.contentMode = UIViewContentModeScaleAspectFit;
    chevron.frame = CGRectMake(width - 30, (rowHeight - 16) / 2, 16, 16);
    chevron.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    chevron.userInteractionEnabled = NO;
    [button addSubview:chevron];
    if (index < (NSInteger)rows.count - 1) {
      UIView *separator = [[UIView alloc]
          initWithFrame:CGRectMake(54, rowHeight - 0.5, width - 54 - 16, 0.5)];
      separator.backgroundColor = [UIColor colorWithWhite:1 alpha:0.06];
      separator.autoresizingMask = UIViewAutoresizingFlexibleWidth;
      separator.userInteractionEnabled = NO;
      [button addSubview:separator];
    }
    [card addSubview:button];
    index++;
  }
  return section;
}

static UIView *CDBuildSettingsSection(CGFloat width) {
  CDThemeSuppressBegin();
  UIView *section = CDBuildSettingsSectionInner(width);
  CDThemeSuppressEnd();
  return section;
}

static UIScrollView *CDScrollAncestor(UIView *view) {
  for (UIView *ancestor = view.superview; ancestor;
       ancestor = ancestor.superview)
    if ([ancestor isKindOfClass:UIScrollView.class])
      return (UIScrollView *)ancestor;
  return nil;
}

// Deepest ancestor that looks like the settings list container: several
// subviews, with content below the Account Settings anchor to shift down.
static UIView *CDInsertionParent(UIView *anchor, UIWindow *window) {
  for (UIView *ancestor = anchor.superview;
       ancestor && ancestor != window; ancestor = ancestor.superview) {
    if ([ancestor isKindOfClass:UIScrollView.class]) break;
    if (ancestor.subviews.count < 3) continue;
    CGRect anchorFrame = [anchor convertRect:anchor.bounds toView:ancestor];
    BOOL below = NO;
    for (UIView *sub in ancestor.subviews)
      if (sub != anchor && CGRectGetMaxY(sub.frame) >
                             CGRectGetMidY(anchorFrame) + 20)
        below = YES;
    if (below && ancestor.bounds.size.height > 300) return ancestor;
  }
  return CDScrollAncestor(anchor) ?: anchor.superview;
}

// Idempotent insertion bookkeeping. Phoenix relayouts its own views back
// to their original frames over us; the old code then re-shifted only the
// rows overlapping the section, which compressed every section below.
// Instead record each shifted subview's original Y once and enforce
// origY + sectionHeight on every scan: never accumulates, never partial,
// lower sections keep their original spacing.
static NSMapTable<UIView *, NSNumber *> *CDShiftedOrigY;
static __weak UIView *CDShiftParent;
static CGFloat CDShiftInsertY;
static CGFloat CDShiftAmount;
static CGFloat CDShiftOrigContentHeight;
static CGFloat CDShiftOrigParentHeight;

static void CDEnforceSettingsShift(UIView *parent, UIView *section) {
  if (!parent || parent != CDShiftParent || CDShiftAmount <= 0) return;
  if (!CDShiftedOrigY)
    CDShiftedOrigY = [NSMapTable weakToStrongObjectsMapTable];
  for (UIView *sub in parent.subviews) {
    if (sub == section) continue;
    NSNumber *orig = [CDShiftedOrigY objectForKey:sub];
    if (!orig) {
      // New row Phoenix added after insertion, in original coordinates:
      // record and shift it once. Rows above the section stay untouched.
      if (sub.frame.origin.y < CDShiftInsertY - 1) continue;
      orig = @(sub.frame.origin.y);
      [CDShiftedOrigY setObject:orig forKey:sub];
    }
    CGFloat wantY = orig.doubleValue + CDShiftAmount;
    if (fabs(sub.frame.origin.y - wantY) > 0.5) {
      CGRect frame = sub.frame;
      frame.origin.y = wantY;
      sub.frame = frame;
    }
  }
  UIScrollView *scroll = [parent isKindOfClass:UIScrollView.class]
      ? (UIScrollView *)parent : CDScrollAncestor(parent);
  if (scroll && CDShiftOrigContentHeight > 0) {
    CGFloat want = CDShiftOrigContentHeight + CDShiftAmount;
    if (fabs(scroll.contentSize.height - want) > 0.5) {
      CGSize size = scroll.contentSize;
      size.height = want;
      scroll.contentSize = size;
    }
  }
  if (![parent isKindOfClass:UIScrollView.class] &&
      CDShiftOrigParentHeight > 0) {
    CGFloat want = CDShiftOrigParentHeight + CDShiftAmount;
    if (fabs(parent.frame.size.height - want) > 0.5) {
      CGRect frame = parent.frame;
      frame.size.height = want;
      parent.frame = frame;
    }
  }
}

static BOOL CDInsertSettingsSection(UIView *anchor, UIWindow *window) {
  UIView *parent = CDInsertionParent(anchor, window);
  if (!parent || parent == window) return NO;
  UIView *existing = CDSettingsSectionView;
  if (existing && existing.superview == parent) {
    // Already in place. Phoenix may have relaid out over us: re-enforce
    // the recorded shift for every row below, not just overlapping ones.
    CDEnforceSettingsShift(parent, existing);
    [parent bringSubviewToFront:existing];
    return YES;
  }
  if (existing) [existing removeFromSuperview]; // stale overlay/other parent
  // 16pt side margins against the window, not the (possibly already
  // inset) parent, so the card lines up with Discord's own cards.
  CGPoint parentOrigin = [parent convertPoint:CGPointZero toView:window];
  CGFloat width = window.bounds.size.width - 32;
  CGFloat sectionX = 16 - parentOrigin.x;
  UIView *section = CDBuildSettingsSection(width);
  CGRect anchorFrame = [anchor convertRect:anchor.bounds toView:parent];
  // Direct child of parent that contains the anchor: insert at its top so
  // a padded header container moves as one piece.
  UIView *child = anchor;
  while (child.superview && child.superview != parent)
    child = child.superview;
  CGFloat insertY = (child.superview == parent)
      ? child.frame.origin.y : anchorFrame.origin.y;
  section.frame = CGRectMake(sectionX, insertY, width,
                             section.frame.size.height);
  // Record originals before shifting anything.
  CDShiftParent = parent;
  CDShiftInsertY = insertY;
  CDShiftAmount = section.frame.size.height;
  CDShiftedOrigY = [NSMapTable weakToStrongObjectsMapTable];
  UIScrollView *scroll = [parent isKindOfClass:UIScrollView.class]
      ? (UIScrollView *)parent : CDScrollAncestor(parent);
  CDShiftOrigContentHeight = scroll ? scroll.contentSize.height : 0;
  CDShiftOrigParentHeight = parent.frame.size.height;
  [parent addSubview:section];
  CDEnforceSettingsShift(parent, section);
  [parent bringSubviewToFront:section];
  CDSettingsSectionView = section;
  return YES;
}

static void CDShowSettingsPill(UIWindow *window) {
  UIButton *pill = CDSettingsPillView;
  if (!pill || pill.superview != window) {
    [pill removeFromSuperview];
    pill = [UIButton buttonWithType:UIButtonTypeSystem];
    pill.tag = 0xC04D2;
    [pill setTitle:@"Cordz" forState:UIControlStateNormal];
    [pill setImage:[UIImage systemImageNamed:@"puzzlepiece.extension.fill"]
          forState:UIControlStateNormal];
    pill.tintColor = UIColor.whiteColor;
    pill.backgroundColor = CDSettings.shared.accentColor;
    pill.layer.cornerRadius = 20;
    pill.titleLabel.font =
        [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
    [pill addTarget:[CDSettings class] action:@selector(cdOpenMenu)
        forControlEvents:UIControlEventTouchUpInside];
    [window addSubview:pill];
    CDSettingsPillView = pill;
  }
  pill.frame = CGRectMake(window.bounds.size.width - 116,
                          window.bounds.size.height - 150, 100, 40);
  pill.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
                          UIViewAutoresizingFlexibleTopMargin;
  pill.hidden = NO;
  pill.alpha = 1;
  [window bringSubviewToFront:pill];
}

static void CDSettingsEntryScan(void) {
  if (CDMenuOpen) return;
  NSTimeInterval now = NSDate.date.timeIntervalSince1970;
  if (now - CDLastSettingsScan < 0.4) return;
  CDLastSettingsScan = now;
  @try {
    // Every normal window in the active scene, best signal score wins.
    NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
      if (![scene isKindOfClass:UIWindowScene.class] ||
          scene.activationState != UISceneActivationStateForegroundActive)
        continue;
      for (UIWindow *window in ((UIWindowScene *)scene).windows)
        if (!window.hidden && window.windowLevel == UIWindowLevelNormal)
          [windows addObject:window];
    }
    if (!windows.count) {
      CDSettingsMissReason = @"no normal window in active scene";
      return;
    }

    UIWindow *bestWindow = nil;
    UIView *bestAnchor = nil;   // "Account Settings" view
    UIView *bestSearch = nil;
    NSInteger bestScore = 0;
    NSMutableSet<NSString *> *bestSignals = [NSMutableSet set];
    UIView *existingSection = nil;
    UIButton *existingPill = nil;

    for (UIWindow *window in windows) {
      NSMutableSet<NSString *> *signals = [NSMutableSet set];
      __block UIView *anchor = nil;
      __block UIView *search = nil;
      __block CGFloat anchorArea = CGFLOAT_MAX;
      __block CGFloat searchArea = CGFLOAT_MAX;
      // Iterative walk, depth 40, node-capped; skip our own subtrees.
      NSMutableArray *stack = [NSMutableArray arrayWithObject:window];
      NSMutableArray<NSNumber *> *depths =
          [NSMutableArray arrayWithObject:@0];
      NSInteger budget = 6000;
      while (stack.count && budget-- > 0) {
        UIView *view = stack.lastObject;
        NSInteger depth = depths.lastObject.integerValue;
        [stack removeLastObject];
        [depths removeLastObject];
        if (view.tag == 0xC04D3) { existingSection = view; continue; }
        if (view.tag == 0xC04D2) {
          existingPill = (UIButton *)view;
          continue;
        }
        if (view != window && (view.hidden || view.alpha < 0.01)) continue;
        NSMutableArray<NSString *> *texts = [NSMutableArray array];
        CDCollectTexts(view, texts);
        // Accessibility walk only where Phoenix actually exposes elements;
        // generating them for every view would make the scan expensive.
        if (view.isAccessibilityElement || view.accessibilityElements.count) {
          NSInteger axBudget = 40;
          CDCollectAccessibilityTexts(view, 0, &axBudget, texts);
        }
        for (NSString *text in texts) {
          if (!text.length) continue;
          if ([text isEqualToString:@"Account Settings"]) {
            [signals addObject:@"accountSettings"];
            // Smallest matching view is the header itself, not a container
            // that merely exposes it through accessibility.
            CGFloat area = view.bounds.size.width * view.bounds.size.height;
            if (area > 0 && area < anchorArea) {
              anchor = view;
              anchorArea = area;
            }
          } else if ([text isEqualToString:@"Get Nitro"]) {
            [signals addObject:@"getNitro"];
          } else if ([text isEqualToString:@"Settings"]) {
            [signals addObject:@"settingsTitle"];
          } else if ([text isEqualToString:@"Search"]) {
            [signals addObject:@"search"];
            CGFloat area = view.bounds.size.width * view.bounds.size.height;
            if (area > 0 && area < searchArea) {
              search = view;
              searchArea = area;
            }
          } else if ([text isEqualToString:@"Account"] ||
                     [text isEqualToString:@"My Account"]) {
            [signals addObject:@"accountRow"];
          } else if ([text isEqualToString:@"Billing Settings"] ||
                     [text isEqualToString:@"Data & Privacy"]) {
            [signals addObject:@"settingsRows"];
          }
        }
        if (depth < 40) {
          for (UIView *sub in view.subviews) {
            [stack addObject:sub];
            [depths addObject:@(depth + 1)];
          }
        }
      }
      NSInteger score = 0;
      if ([signals containsObject:@"accountSettings"]) score += 3;
      if ([signals containsObject:@"getNitro"]) score += 2;
      if ([signals containsObject:@"settingsTitle"]) score += 2;
      if ([signals containsObject:@"search"]) score += 1;
      if ([signals containsObject:@"accountRow"]) score += 1;
      if ([signals containsObject:@"settingsRows"]) score += 1;
      if (score > bestScore) {
        bestScore = score;
        bestWindow = window;
        bestAnchor = anchor;
        bestSearch = search;
        bestSignals = signals;
      }
    }

    if (existingSection) CDSettingsSectionView = existingSection;
    if (existingPill) CDSettingsPillView = existingPill;
    BOOL sectionInHierarchy = existingSection &&
        existingSection.superview &&
        ![existingSection.superview isKindOfClass:UIWindow.class];
    // Detected: strong signal combo, or our section is already in the
    // sheet (rows may have scrolled/virtualized away since insertion).
    BOOL detected = bestScore >= 4 &&
        ([bestSignals containsObject:@"accountSettings"] ||
         [bestSignals containsObject:@"getNitro"]);
    if (sectionInHierarchy) detected = YES;

    if (detected && !CDSettingsDetectedState)
      [CDSettings.shared bumpCounter:@"settingsDetected"];
    CDSettingsDetectedState = detected;

    if (!detected) {
      CDSettingsMissReason = [NSString stringWithFormat:
          @"signals=%@ score=%ld",
          bestSignals.count
              ? [bestSignals.allObjects componentsJoinedByString:@","]
              : @"none",
          (long)bestScore];
      // Not Settings: pill and overlay must not linger on other screens.
      // An in-hierarchy section stays with its sheet.
      if (CDSettingsPillView) {
        [CDSettingsPillView removeFromSuperview];
        CDSettingsPillView = nil;
      }
      CDPillShownState = NO;
      if (existingSection &&
          [existingSection.superview isKindOfClass:UIWindow.class]) {
        [existingSection removeFromSuperview];
        CDSettingsSectionView = nil;
      }
      CDSettingsInsertedState = sectionInHierarchy;
      return;
    }

    UIWindow *window = bestWindow ?: existingSection.window;
    if (!window) {
      CDSettingsMissReason = @"detected but no window";
      return;
    }
    BOOL inserted = NO;
    if (bestAnchor) {
      inserted = CDInsertSettingsSection(bestAnchor, window);
      if (!inserted)
        CDSettingsMissReason = @"anchor found, no insertion parent";
    } else if (sectionInHierarchy) {
      inserted = YES;
    } else {
      CDSettingsMissReason = @"detected via signals, no Account Settings anchor view";
    }

    if (!inserted && !sectionInHierarchy) {
      // Overlay fallback: card under Search (or near the top), plus pill.
      UIView *section = CDSettingsSectionView;
      if (!section || section.superview != window) {
        [section removeFromSuperview];
        section = CDBuildSettingsSection(window.bounds.size.width - 32);
        [window addSubview:section];
        CDSettingsSectionView = section;
      }
      CGFloat y = window.safeAreaInsets.top + 140;
      if (bestSearch) {
        CGRect searchFrame =
            [bestSearch convertRect:bestSearch.bounds toView:window];
        if (searchFrame.size.height > 0)
          y = CGRectGetMaxY(searchFrame) + 12;
      }
      section.frame = CGRectMake(16, y, window.bounds.size.width - 32,
                                 section.frame.size.height);
      [window bringSubviewToFront:section];
      CDShowSettingsPill(window);
      if (!CDPillShownState)
        [CDSettings.shared bumpCounter:@"pillShown"];
      CDPillShownState = YES;
    } else {
      // Section is in the sheet: pill would just clutter it.
      if (CDSettingsPillView) {
        [CDSettingsPillView removeFromSuperview];
        CDSettingsPillView = nil;
      }
      CDPillShownState = NO;
      CDSettingsMissReason = @"inserted above Account Settings";
    }
    if (inserted && !CDSettingsInsertedState) {
      [CDSettings.shared bumpCounter:@"settingsInserted"];
      [CDSettings.shared bumpCounter:@"settingsEntry.injected"];
      CDLog(@"Cordz section inserted above Account Settings");
    }
    CDSettingsInsertedState = inserted;
  } @catch (NSException *e) {
    CDSettingsMissReason = [NSString stringWithFormat:@"scan exception: %@",
                               e.reason ?: e.name];
    CDLog([NSString stringWithFormat:@"settings scan failed: %@", e.reason]);
  }
}


// ------------------------------------------------------- Phoenix gate
// "No Access / This account does not have access to Phoenix. Switch back
// to keep using Discord." Phoenix access is an experiment/rollout gate in
// Discord's native code; an account outside the rollout (or one the
// client tries Phoenix for, e.g. with Staff DevTools marking) gets this
// dialog over a black screen and the only button leaves Phoenix. Cordz
// cannot flip the native evaluator, so it dismisses the exact dialog
// instead: presentation is dropped for a matching UIAlertController, and
// a matching in-hierarchy card is hidden by the scan. Exact text match
// only (title + body + Switch Back together), so normal alerts are
// untouched. Runs regardless of Staff DevTools; safe mode pauses it.
// Capped per launch so a gate that keeps re-presenting eventually stays
// up with its Switch Back button rather than trapping on black.
static NSInteger CDPhoenixGateDismissals;

static BOOL CDIsPhoenixGateText(NSString *title, NSString *body) {
  return [CDNormalizeText(title) isEqualToString:@"No Access"] &&
      [body containsString:@"does not have access to Phoenix"];
}

static BOOL CDPhoenixGateShouldDismiss(void) {
  return !CDSafeMode && CDPhoenixGateDismissals < 5;
}

static void CDPhoenixGateDismissed(NSString *how) {
  CDPhoenixGateDismissals++;
  [CDSettings.shared bumpCounter:@"phoenix-gate.dismissed"];
  CDLog([NSString stringWithFormat:@"phoenix gate dismissed (%@)", how]);
}

// Collect every text in a subtree (bounded), reusing the settings scan's
// surfaces so Phoenix-rendered labels are seen the same way.
static void CDCollectSubtreeTexts(UIView *view, NSMutableSet<NSString *> *out,
                                  NSInteger *budget) {
  if (!view || *budget <= 0) return;
  (*budget)--;
  NSMutableArray<NSString *> *texts = [NSMutableArray array];
  CDCollectTexts(view, texts);
  if (view.isAccessibilityElement || view.accessibilityElements.count) {
    NSInteger axBudget = 40;
    CDCollectAccessibilityTexts(view, 0, &axBudget, texts);
  }
  for (NSString *text in texts)
    if (text.length) [out addObject:text];
  for (UIView *sub in view.subviews)
    CDCollectSubtreeTexts(sub, out, budget);
}

static BOOL CDTextsArePhoenixGate(NSSet<NSString *> *texts) {
  BOOL title = NO, body = NO, button = NO;
  for (NSString *text in texts) {
    if ([text isEqualToString:@"No Access"]) title = YES;
    else if ([text containsString:@"does not have access to Phoenix"])
      body = YES;
    else if ([text isEqualToString:@"Switch Back"]) button = YES;
  }
  return title && body && button;
}

static void CDPhoenixGateScan(void) {
  if (!CDPhoenixGateShouldDismiss() || CDMenuOpen) return;
  @try {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
      if (![scene isKindOfClass:UIWindowScene.class] ||
          scene.activationState != UISceneActivationStateForegroundActive)
        continue;
      for (UIWindow *window in ((UIWindowScene *)scene).windows) {
        if (window.hidden) continue;
        // Smallest subtree containing all three exact texts is the card;
        // never hide the window or a full-screen container.
        __block UIView *card = nil;
        __block CGFloat cardArea = CGFLOAT_MAX;
        NSMutableArray *stack = [NSMutableArray arrayWithObject:window];
        NSInteger budget = 3000;
        while (stack.count && budget-- > 0) {
          UIView *view = stack.lastObject;
          [stack removeLastObject];
          if (view != window && !view.hidden && view.alpha > 0.01 &&
              view.tag != 0xC04D3 && view.tag != 0xC04D2) {
            CGFloat area = view.bounds.size.width * view.bounds.size.height;
            CGFloat windowArea =
                window.bounds.size.width * window.bounds.size.height;
            if (area > 0 && area < cardArea && area < windowArea * 0.9) {
              NSMutableSet<NSString *> *texts = [NSMutableSet set];
              NSInteger textBudget = 400;
              CDCollectSubtreeTexts(view, texts, &textBudget);
              if (CDTextsArePhoenixGate(texts)) {
                card = view;
                cardArea = area;
              }
            }
          }
          for (UIView *sub in view.subviews) [stack addObject:sub];
        }
        if (!card) continue;
        // Presented as its own controller: dismiss properly. Otherwise
        // hide the card and make sure nothing it covered stays blocked.
        UIViewController *owner = nil;
        for (UIView *v = card; v; v = v.superview) {
          UIResponder *next = v.nextResponder;
          if ([next isKindOfClass:UIViewController.class] &&
              ((UIViewController *)next).view == v) {
            owner = (UIViewController *)next;
            break;
          }
        }
        if (owner && owner.presentingViewController) {
          [owner dismissViewControllerAnimated:NO completion:nil];
          CDPhoenixGateDismissed(@"presented");
        } else {
          card.hidden = YES;
          card.userInteractionEnabled = NO;
          CDPhoenixGateDismissed(@"card hidden");
        }
        return;
      }
    }
  } @catch (NSException *e) {
    CDLog([NSString stringWithFormat:@"phoenix gate scan failed: %@",
           e.reason]);
  }
}

@interface UIViewController (CordzPhoenixGate)
- (void)cd_presentViewController:(UIViewController *)vc
                        animated:(BOOL)animated
                      completion:(void (^)(void))completion;
@end

@implementation UIViewController (CordzPhoenixGate)
- (void)cd_presentViewController:(UIViewController *)vc
                        animated:(BOOL)animated
                      completion:(void (^)(void))completion {
  if (CDPhoenixGateShouldDismiss() &&
      [vc isKindOfClass:UIAlertController.class]) {
    UIAlertController *alert = (UIAlertController *)vc;
    BOOL switchBack = NO;
    for (UIAlertAction *action in alert.actions)
      if ([CDNormalizeText(action.title) isEqualToString:@"Switch Back"])
        switchBack = YES;
    if (switchBack && CDIsPhoenixGateText(alert.title, alert.message)) {
      CDPhoenixGateDismissed(@"alert dropped");
      if (completion) completion();
      return;
    }
  }
  [self cd_presentViewController:vc animated:animated completion:completion];
}
@end

static void CDPictureInPictureScan(void) {
  if (!CDOn(@"picture-in-picture")) return;
  UIWindow *window = CDKeyWindow();
  if (!window) return;
  CDWalkViews(window, 0, ^(UIView *view) {
    if ([view.layer isKindOfClass:AVPlayerLayer.class]) {
      AVPlayerLayer *layer = (AVPlayerLayer *)view.layer;
      if (layer.player && AVPictureInPictureController.isPictureInPictureSupported) {
        static AVPictureInPictureController *controller;
        if (!controller || controller.playerLayer != layer) {
          controller = [[AVPictureInPictureController alloc]
              initWithPlayerLayer:layer];
          controller.canStartPictureInPictureAutomaticallyFromInline = YES;
          [CDSettings.shared bumpCounter:@"picture-in-picture.fired"];
        }
      }
    }
  });
}

// --------------------------------------------------------- character counter

static void CDUpdateCounter(UITextView *textView) {
  if (!CDOn(@"character-counter")) {
    CDCounterLabel.hidden = YES;
    return;
  }
  UIWindow *window = CDKeyWindow();
  if (!window) return;
  if (!CDCounterLabel) {
    CDCounterLabel = [UILabel new];
    CDCounterLabel.font = [UIFont monospacedDigitSystemFontOfSize:12
                                                           weight:UIFontWeightSemibold];
    CDCounterLabel.textColor = CDSettings.shared.accentColor;
    CDCounterLabel.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.85];
    CDCounterLabel.textAlignment = NSTextAlignmentCenter;
    CDCounterLabel.layer.cornerRadius = 10;
    CDCounterLabel.clipsToBounds = YES;
  }
  if (CDCounterLabel.superview != window) [window addSubview:CDCounterLabel];
  NSUInteger length = textView.text.length;
  CDCounterLabel.text = [NSString stringWithFormat:@"%lu / 2000",
                           (unsigned long)length];
  CDCounterLabel.textColor = length > 2000 ? UIColor.systemRedColor
                                            : CDSettings.shared.accentColor;
  CDCounterLabel.frame = CGRectMake(window.bounds.size.width - 104,
                                    window.bounds.size.height - 330, 92, 24);
  CDCounterLabel.hidden = NO;
  [window bringSubviewToFront:CDCounterLabel];
}

// -------------------------------------------------------------------- install

void CDFeaturesInstall(void) {
  if (CDInstalled) return;
  CDInstalled = YES;
  CDStage = 1;
  CDHookState = [NSMutableDictionary dictionary];
  @try {
    BOOL net = CDSwizzle(NSURLSession.class,
                         @selector(dataTaskWithRequest:completionHandler:),
                         @selector(cd_dataTaskWithRequest:completionHandler:));
    CDHookState[@"network"] = @(net);
    BOOL shake = CDSwizzle(UIWindow.class, @selector(motionEnded:withEvent:),
                           @selector(cd_motionEnded:withEvent:));
    CDHookState[@"shake"] = @(shake);
    CDSwizzle(NSURLSession.class,
              @selector(dataTaskWithURL:completionHandler:),
              @selector(cd_dataTaskWithURL:completionHandler:));
    CDSwizzle(NSURLSession.class,
              @selector(uploadTaskWithRequest:fromData:completionHandler:),
              @selector(cd_uploadTaskWithRequest:fromData:completionHandler:));
    CDSwizzle(NSURLSession.class, @selector(webSocketTaskWithURL:),
              @selector(cd_webSocketTaskWithURL:));
    CDSwizzle(NSURLSession.class, @selector(webSocketTaskWithRequest:),
              @selector(cd_webSocketTaskWithRequest:));
    CDSwizzle(NSURLSessionWebSocketTask.class,
              @selector(sendMessage:completionHandler:),
              @selector(cd_sendMessage:completionHandler:));
    CDSwizzle(NSURLSessionWebSocketTask.class,
              @selector(receiveMessageWithCompletionHandler:),
              @selector(cd_receiveMessageWithCompletionHandler:));
    BOOL audio = CDSwizzle(AVAudioPlayer.class, @selector(play),
                           @selector(cd_play));
    CDHookState[@"audio"] = @(audio);
    // Settings entry rescans: layout + appearance, installed even in safe
    // mode (menu entry must work there). Coalesced/throttled in the scan.
    BOOL layout = CDSwizzle(UIView.class, @selector(layoutSubviews),
                            @selector(cd_layoutSubviews));
    BOOL appear = CDSwizzle(UIViewController.class,
                            @selector(viewDidAppear:),
                            @selector(cd_viewDidAppear:));
    CDHookState[@"settingsScan"] = @(layout && appear);
    BOOL gate = CDSwizzle(UIViewController.class,
                          @selector(presentViewController:animated:completion:),
                          @selector(cd_presentViewController:animated:completion:));
    CDHookState[@"phoenixGate"] = @(gate);
    BOOL themeHooks =
        CDSwizzle(UIView.class, @selector(setBackgroundColor:),
                  @selector(cd_setBackgroundColor:)) &&
        CDSwizzle(UIView.class, @selector(setTintColor:),
                  @selector(cd_setTintColor:)) &&
        CDSwizzle(UILabel.class, @selector(setTextColor:),
                  @selector(cd_setTextColor:)) &&
        CDSwizzle(UILabel.class, @selector(setAttributedText:),
                  @selector(cd_setAttributedText:)) &&
        CDSwizzle(UIButton.class, @selector(setTitleColor:forState:),
                  @selector(cd_setTitleColor:forState:)) &&
        CDSwizzle(CALayer.class, @selector(setBackgroundColor:),
                  @selector(cd_setBackgroundColor:)) &&
        CDSwizzle(CALayer.class, @selector(setBorderColor:),
                  @selector(cd_setBorderColor:)) &&
        CDSwizzle(CATextLayer.class, @selector(setForegroundColor:),
                  @selector(cd_setForegroundColor:)) &&
        CDSwizzle(CAShapeLayer.class, @selector(setFillColor:),
                  @selector(cd_setFillColor:)) &&
        CDSwizzle(CAShapeLayer.class, @selector(setStrokeColor:),
                  @selector(cd_setStrokeColor:));
    CDHookState[@"theme"] = @(themeHooks);
    CDThemeApplyAll();
    CDModsInstall();
    CDLog([NSString stringWithFormat:@"hooks network=%d shake=%d safe=%d",
           net, shake, CDSafeMode]);
  } @catch (NSException *e) {
    CDLog([NSString stringWithFormat:@"hook install failed: %@", e.reason]);
  }
  [[NSNotificationCenter defaultCenter]
      addObserverForName:UITextViewTextDidChangeNotification object:nil
                   queue:NSOperationQueue.mainQueue
              usingBlock:^(NSNotification *note) {
    if ([note.object isKindOfClass:UITextView.class])
      CDUpdateCounter(note.object);
  }];
  [[NSNotificationCenter defaultCenter]
      addObserverForName:UIKeyboardWillHideNotification object:nil
                   queue:NSOperationQueue.mainQueue
              usingBlock:^(__unused NSNotification *note) {
    CDCounterLabel.hidden = YES;
  }];
  // Periodic defensive scans; cheap when the scan mods are off.
  [NSTimer scheduledTimerWithTimeInterval:2.5 repeats:YES
                                    block:^(__unused NSTimer *timer) {
    CDStage = 2;
    CDScanApply();
    CDSettingsEntryScan();
    CDPhoenixGateScan();
    if (CDThemeActive) CDThemeApplyAll();
    CDPictureInPictureScan();
    if (!CDMenuOpen) CDModsApply();
  }];
}

void CDFeaturesApply(void) {
  CDThemeApplyAll();
  CDScanApply();
  CDLastSettingsScan = 0;
  CDSettingsEntryScan();
}

NSString *CDFeaturesDiagnostics(void) {
  NSMutableString *out = [NSMutableString string];
  [out appendFormat:@"Cordz %@\n", CDVersion];
  [out appendFormat:@"Stage: %ld  Safe mode: %@\n", (long)CDStage,
       CDSafeMode ? @"ON (hooks paused)" : @"off"];
  [out appendFormat:@"Hooks: network=%@ shake=%@ settingsScan=%@\n",
       CDHookState[@"network"] ?: @"?", CDHookState[@"shake"] ?: @"?",
       CDHookState[@"settingsScan"] ?: @"?"];
  [out appendFormat:@"Settings entry: detected=%@ inserted=%@ pill=%@\n",
       CDSettingsDetectedState ? @"yes" : @"no",
       CDSettingsInsertedState ? @"yes" : @"no",
       CDPillShownState ? @"yes" : @"no"];
  [out appendFormat:@"Phoenix gate dismissals this launch: %ld "
       @"(phoenix-gate.dismissed in counters)\n",
       (long)CDPhoenixGateDismissals];
  [out appendFormat:
       @"Theme: %@ (%@, recolored %ld views+layers, %ld layers, "
       @"%ld windows last walk)\n",
       CDSettings.shared.themeName,
       CDSafeMode ? @"paused by safe mode"
           : (CDThemeActive ? @"active" : @"off"),
       (long)CDThemeRecoloredCount, (long)CDThemeLayerCount,
       (long)CDThemeWindowCount];
  [out appendFormat:@"Staff DevTools: %@ (meMarked/readyMarked in "
       @"counters; needs relaunch after toggling)\n",
       [CDSettings.shared boolForKey:@"cordz.dev.staffDevTools"]
           ? @"ON" : @"off"];
  [out appendFormat:@"Settings entry last state: %@\n",
       CDSettingsMissReason ?: @"unknown"];
  [out appendFormat:@"Tier 1 mods: %lu/%lu implemented, %lu coming\n",
       (unsigned long)[CDData implementedCountForTier:1],
       (unsigned long)[CDData tierOneMods].count,
       (unsigned long)([CDData tierOneMods].count -
                       [CDData implementedCountForTier:1])];
  [out appendFormat:@"Tier 2 mods: %lu/%lu implemented, %lu coming\n",
       (unsigned long)[CDData implementedCountForTier:2],
       (unsigned long)[CDData tierTwoMods].count,
       (unsigned long)([CDData tierTwoMods].count -
                       [CDData implementedCountForTier:2])];
  [out appendString:CDModsDiagnostics()];
  NSDictionary *counters = [CDSettings.shared counters];
  if (counters.count) {
    [out appendString:@"Counters:\n"];
    for (NSString *key in [counters.allKeys sortedArrayUsingSelector:@selector(compare:)])
      [out appendFormat:@"  %@ = %@\n", key, counters[key]];
  } else {
    [out appendString:@"Counters: none yet (enable a mod and use Discord)\n"];
  }
  if (CDLogLines.count) {
    [out appendString:@"Recent log:\n"];
    for (NSString *line in CDLogLines)
      [out appendFormat:@"  %@\n", line];
  }
  return out;
}
