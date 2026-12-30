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

// Beta 10 contract with CDMods.m / CDModsUI.m (also declared in
// CDMods.h / CDModsInternal.h; repeated here so this file stands alone).
// The rewrite functions ingest the original payload (cache, logger,
// latency, relationship diffs) and return what Discord should see.
NS_ASSUME_NONNULL_BEGIN
NSData *CDModsRewriteResponseData(NSURLRequest *request, NSData *data);
NSString *CDModsRewriteGatewayReceive(NSString *text);
// Nil return = suppress this gateway send entirely.
NSString *_Nullable CDModsRewriteGatewaySend(NSString *text);
BOOL CDModsNeedsGatewayData(void);
void CDModsRegisterCommandsEarly(void);
BOOL CDModsWantsResponseRewrite(NSURLRequest *request);
void CDModsUIComposerChanged(NSString *text);
NS_ASSUME_NONNULL_END

static BOOL CDInstalled;
static BOOL CDSafeMode;
static NSInteger CDStage;
static BOOL CDMenuOpen;
static NSMutableDictionary<NSString *, NSNumber *> *CDHookState;
static UILabel *CDCounterLabel;
static NSMutableArray<NSString *> *CDLogLines;
static BOOL CDNetworkEarlyInstalled;
static BOOL CDNetworkProtocolRegistered;
static NSInteger CDNetworkPostsSeenSession;
static NSInteger CDNetworkRewritesSession;
static NSMutableSet<NSString *> *CDSwizzledKeys;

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

// Gateway frames only arrive readable (plain JSON) on an uncompressed
// gateway, so while Staff DevTools is on or a data-fed mod needs the
// frames (CDModsNeedsGatewayData), drop the compress= query item from
// Discord gateway sockets. The socket URL is chosen when Discord
// connects, so toggling a data mod (like Staff DevTools) needs a
// relaunch before frames turn readable; already-open sockets are not
// renegotiated.
static NSURL *CDGatewayURL(NSURL *url) {
  if (!url || CDSafeMode) return url;
  NSString *host = url.host.lowercaseString ?: @"";
  if (![host containsString:@"discord"]) return url;
  BOOL staff = CDStaffDevToolsOn();
  BOOL dataMods = NO;
  if (!staff) {
    @try { dataMods = CDModsNeedsGatewayData(); }
    @catch (NSException *e) { dataMods = NO; }
  }
  if (!staff && !dataMods) return url;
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
  [CDSettings.shared bumpCounter:@"gateway.uncompressed"];
  if (staff)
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
  // Fallback only: CDFeaturesInstall clears the marker as soon as
  // hooks are in. The old 20-second-only clear meant force-closing
  // Discord quickly (or installing over it) tripped safe mode on
  // the next launch and silently paused every plugin.
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC),
                 dispatch_get_main_queue(), ^{
    [NSUserDefaults.standardUserDefaults
        setBool:NO forKey:@"cordz.launch.inProgress"];
    [NSUserDefaults.standardUserDefaults synchronize];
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

static NSString *CDTransformOutgoing(NSString *content,
                                     NSString *channelID) {
  NSString *result = content;
  // SilentMessageToggle: a leading /silent is Discord's @silent with a
  // slash. Convert before CustomCommands can claim the name.
  if (CDOn(@"silent-message-toggle") &&
      ([result isEqualToString:@"/silent"] ||
       [result hasPrefix:@"/silent "])) {
    result = [@"@silent" stringByAppendingString:
        [result substringFromIndex:@"/silent".length]];
    [CDSettings.shared bumpCounter:@"silent-message-toggle.fired"];
  }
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
    if (always && ![result hasPrefix:@"@silent "] &&
        ![result isEqualToString:@"@silent"]) {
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
  result = CDModsTransformOutgoing(result, channelID);
  return result;
}

// ------------------------------------------------------------ network layer
//
// Beta 8: installed from the constructor (CDFeaturesInstallNetworkEarly),
// before Discord creates its sessions or sends its first requests, instead
// of 4 seconds after activation. Two cooperating paths, never both on the
// same request:
//   1. NSURLSession task-creation swizzles (every data/upload/download/
//      websocket variant, on NSURLSession and its concrete subclass).
//   2. CDNetworkProtocol, registered globally and injected into the
//      configuration of every session created through
//      +sessionWithConfiguration:delegate:delegateQueue:, for requests
//      whose task creation we somehow did not see.
// Request properties keep them from double-processing: cordz.rewritten
// (body counted/rewritten), cordz.responseWrapped (a completion handler
// will observe/mark the response), cordz.protocolHandled (our own
// forwarding request; never intercept it again).

static BOOL CDIsDiscordAPIURL(NSURL *url) {
  NSString *host = url.host.lowercaseString ?: @"";
  BOOL discordHost = [host isEqualToString:@"discord.com"] ||
      [host hasSuffix:@".discord.com"] ||
      [host isEqualToString:@"discordapp.com"] ||
      [host hasSuffix:@".discordapp.com"];
  return discordHost && [url.path containsString:@"/api/"];
}

static BOOL CDIsMessagePost(NSURLRequest *request) {
  return [request.HTTPMethod isEqualToString:@"POST"] &&
      CDIsDiscordAPIURL(request.URL) &&
      [request.URL.path hasSuffix:@"/messages"];
}

static BOOL CDIsAttachmentsPost(NSURLRequest *request) {
  return [request.HTTPMethod isEqualToString:@"POST"] &&
      CDIsDiscordAPIURL(request.URL) &&
      [request.URL.path hasSuffix:@"/attachments"];
}

static BOOL CDIsMeGet(NSURLRequest *request) {
  return (!request.HTTPMethod.length ||
          [request.HTTPMethod isEqualToString:@"GET"]) &&
      CDIsDiscordAPIURL(request.URL) &&
      [request.URL.path hasSuffix:@"/users/@me"];
}

static NSString *CDAnonymisedFilename(NSString *name,
                                      NSMutableDictionary *map) {
  if (map && map[name]) return map[name];
  NSString *ext = name.pathExtension;
  NSString *random = [[NSUUID.UUID.UUIDString
      stringByReplacingOccurrencesOfString:@"-" withString:@""]
      substringToIndex:12].lowercaseString;
  NSString *result = ext.length
      ? [NSString stringWithFormat:@"%@.%@", random, ext] : random;
  if (map) map[name] = result;
  return result;
}

// Rewrite a message-create or attachments-slot JSON body in place.
// filenameMap (multipart path) keeps payload_json attachment names in
// sync with the anonymised multipart filenames; nil generates fresh
// names. Returns the original data when nothing changed.
static NSData *CDRewriteJSONBody(NSData *body, BOOL isMessage,
                                 BOOL isAttachmentsSlot,
                                 NSDictionary *filenameMap,
                                 BOOL countAnonymise,
                                 NSString *channelID) {
  if (!body.length || body.length > 1024 * 1024) return body;
  id parsed = [NSJSONSerialization JSONObjectWithData:body
      options:NSJSONReadingMutableContainers error:nil];
  if (![parsed isKindOfClass:NSMutableDictionary.class]) return body;
  NSMutableDictionary *json = parsed;
  BOOL changed = NO;
  BOOL anonymised = NO;
  if (isMessage) {
    NSString *content = json[@"content"];
    if ([content isKindOfClass:NSString.class]) {
      NSString *next = CDTransformOutgoing(content, channelID);
      if (![next isEqualToString:content]) {
        json[@"content"] = next;
        changed = YES;
        content = next;
      }
    }
    if (CDOn(@"sticker-paste") &&
        [json[@"sticker_ids"] isKindOfClass:NSArray.class] &&
        [json[@"sticker_ids"] count]) {
      // StickerPaste (honest partial): hold the sticker back from the
      // send and hand it to the composer as [sticker:<id>] text to
      // paste from the sticker picker. Real content still sends
      // normally, just without the sticker; an otherwise-empty send
      // carries a zero-width space so it does not fail as empty
      // (a faint empty bubble may show). Attachment sends keep their
      // empty content untouched.
      NSMutableArray<NSString *> *held = [NSMutableArray array];
      for (id stickerID in json[@"sticker_ids"]) {
        if (held.count >= 3) break;
        NSString *raw = [stickerID isKindOfClass:NSString.class]
            ? stickerID
            : ([stickerID isKindOfClass:NSNumber.class]
                   ? [stickerID stringValue] : nil);
        NSString *clean = [[raw componentsSeparatedByCharactersInSet:
            [[NSCharacterSet alphanumericCharacterSet] invertedSet]]
            componentsJoinedByString:@""];
        if (clean.length)
          [held addObject:[NSString stringWithFormat:@"[sticker:%@]",
                                                     clean]];
      }
      if (held.count) {
        [json removeObjectForKey:@"sticker_ids"];
        changed = YES;
        BOOL hasAttachments =
            [json[@"attachments"] isKindOfClass:NSArray.class] &&
            [json[@"attachments"] count];
        if (![content isKindOfClass:NSString.class] || !content.length) {
          if (!hasAttachments) json[@"content"] = @"\u200B";
        }
        [CDSettings.shared bumpCounter:@"sticker-paste.fired"];
        NSString *composerText = [held componentsJoinedByString:@" "];
        // After Discord clears the composer for this send, put the
        // held sticker text in it; the toast says what happened.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                     (int64_t)(0.35 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
          if (!CDSafeMode) CDComposerSetText(composerText);
        });
        CDShowToast(@"Sticker held: paste it from the sticker picker");
      }
    }
    if (CDOn(@"no-reply-mention") && json[@"message_reference"]) {
      NSMutableDictionary *mentions =
          [json[@"allowed_mentions"] isKindOfClass:NSMutableDictionary.class]
              ? json[@"allowed_mentions"] : [NSMutableDictionary dictionary];
      mentions[@"replied_user"] = @NO;
      json[@"allowed_mentions"] = mentions;
      changed = YES;
      [CDSettings.shared bumpCounter:@"no-reply-mention.fired"];
    }
  }
  if (CDOn(@"anonymise-file-names")) {
    // Message payload_json: attachments[].filename. Attachments-slot
    // request: files[].filename.
    NSString *key = isAttachmentsSlot ? @"files" : @"attachments";
    id entries = json[key];
    if ([entries isKindOfClass:NSArray.class]) {
      for (id entry in entries) {
        if (![entry isKindOfClass:NSMutableDictionary.class]) continue;
        NSString *name = entry[@"filename"];
        if (![name isKindOfClass:NSString.class] || !name.length) continue;
        NSString *next = filenameMap[name] ?:
            CDAnonymisedFilename(name, nil);
        if (![next isEqualToString:name]) {
          entry[@"filename"] = next;
          changed = YES;
          anonymised = YES;
        }
      }
    }
  }
  if (!changed) return body;
  NSData *next = [NSJSONSerialization dataWithJSONObject:json
                                                 options:0 error:nil];
  if (!next) return body;
  if (anonymised && countAnonymise)
    [CDSettings.shared bumpCounter:@"anonymise-file-names.fired"];
  return next;
}

// Multipart message upload: anonymise file-part filenames and rewrite
// the payload_json part (content transforms + attachment names synced
// to the anonymised filenames). Latin-1 round-trips arbitrary bytes.
static NSData *CDRewriteMultipartBody(NSData *body, NSString *contentType,
                                      BOOL isMessage,
                                      NSString *channelID) {
  if (!body.length || body.length > 30 * 1024 * 1024) return body;
  NSString *boundary = nil;
  NSRange marker = [contentType rangeOfString:@"boundary="];
  if (marker.location != NSNotFound) {
    boundary = [[contentType substringFromIndex:NSMaxRange(marker)]
        componentsSeparatedByString:@";"][0];
    boundary = [boundary stringByTrimmingCharactersInSet:
        [NSCharacterSet characterSetWithCharactersInString:@"\" "]];
  }
  NSString *text = [[NSString alloc] initWithData:body
                                         encoding:NSISOLatin1StringEncoding];
  if (!text) return body;
  NSMutableString *result = [text mutableCopy];
  BOOL changed = NO;
  BOOL anonymised = NO;
  NSMutableDictionary *filenameMap = [NSMutableDictionary dictionary];
  if (CDOn(@"anonymise-file-names") &&
      [text containsString:@"filename=\""]) {
    NSRegularExpression *regex = [NSRegularExpression
        regularExpressionWithPattern:@"filename=\"([^\"]*)\"" options:0
                               error:nil];
    NSArray *matches = [regex matchesInString:text options:0
                                        range:NSMakeRange(0, text.length)];
    for (NSTextCheckingResult *match in matches.reverseObjectEnumerator) {
      NSString *name = [text substringWithRange:[match rangeAtIndex:1]];
      if (!name.length) continue;
      NSString *replacement = [NSString stringWithFormat:@"filename=\"%@\"",
          CDAnonymisedFilename(name, filenameMap)];
      [result replaceCharactersInRange:match.range withString:replacement];
      changed = YES;
      anonymised = YES;
    }
  }
  if (isMessage && boundary.length) {
    NSRange nameRange = [result rangeOfString:@"name=\"payload_json\""];
    if (nameRange.location != NSNotFound) {
      NSRange headerEnd = [result rangeOfString:@"\r\n\r\n" options:0
          range:NSMakeRange(NSMaxRange(nameRange),
                            result.length - NSMaxRange(nameRange))];
      if (headerEnd.location != NSNotFound) {
        NSUInteger jsonStart = NSMaxRange(headerEnd);
        NSString *terminator =
            [NSString stringWithFormat:@"\r\n--%@", boundary];
        NSRange partEnd = [result rangeOfString:terminator options:0
            range:NSMakeRange(jsonStart, result.length - jsonStart)];
        if (partEnd.location != NSNotFound) {
          NSRange jsonRange = NSMakeRange(jsonStart,
                                          partEnd.location - jsonStart);
          NSString *jsonText = [result substringWithRange:jsonRange];
          NSData *jsonData = [jsonText
              dataUsingEncoding:NSISOLatin1StringEncoding];
          NSData *nextJSON = CDRewriteJSONBody(jsonData, YES, NO,
                                               filenameMap, !anonymised,
                                               channelID);
          if (nextJSON && ![nextJSON isEqualToData:jsonData]) {
            NSString *nextText = [[NSString alloc] initWithData:nextJSON
                encoding:NSISOLatin1StringEncoding];
            if (nextText) {
              [result replaceCharactersInRange:jsonRange
                                    withString:nextText];
              changed = YES;
            }
          }
        }
      }
    }
  }
  if (!changed) return body;
  if (anonymised)
    [CDSettings.shared bumpCounter:@"anonymise-file-names.fired"];
  return [result dataUsingEncoding:NSISOLatin1StringEncoding] ?: body;
}

// Channel snowflake from .../channels/{id}/messages, shape-guarded:
// the segment after "channels" must be all digits and followed by
// "messages". Nil when the URL does not carry one.
static NSString *CDChannelIDFromMessageURL(NSURL *url) {
  NSArray<NSString *> *parts = url.pathComponents;
  for (NSUInteger i = 0; i + 2 < parts.count; i++) {
    if (![parts[i] isEqualToString:@"channels"] ||
        ![parts[i + 2] isEqualToString:@"messages"])
      continue;
    NSString *candidate = parts[i + 1];
    if (candidate.length < 5 || candidate.length > 25) return nil;
    NSCharacterSet *digits = NSCharacterSet.decimalDigitCharacterSet;
    for (NSUInteger j = 0; j < candidate.length; j++)
      if (![digits characterIsMember:[candidate characterAtIndex:j]])
        return nil;
    return candidate;
  }
  return nil;
}

static NSData *CDRewriteBody(NSURLRequest *request, NSData *body,
                             BOOL isMessage, BOOL isAttachmentsSlot) {
  NSString *channelID =
      isMessage ? CDChannelIDFromMessageURL(request.URL) : nil;
  NSString *contentType =
      [[request valueForHTTPHeaderField:@"Content-Type"] lowercaseString]
          ?: @"";
  if ([contentType containsString:@"multipart/form-data"])
    return CDRewriteMultipartBody(body, contentType, isMessage, channelID);
  return CDRewriteJSONBody(body, isMessage, isAttachmentsSlot, nil, YES,
                           channelID);
}

// Body from HTTPBody, or HTTPBodyStream when Content-Length proves it
// fits the 30MB rewrite cap. A stream of unknown/oversize length is
// never touched: consuming it and failing to rebuild it would truncate
// Discord's upload. If a stream outgrows its promised length mid-read
// we keep reading to the end and hand the full data back unrewritten,
// so the request still goes out whole (as HTTPBody).
static NSData *CDExtractRequestBody(NSURLRequest *request,
                                    BOOL *outFromStream,
                                    BOOL *outSkippedStream) {
  *outFromStream = NO;
  *outSkippedStream = NO;
  if (request.HTTPBody.length) return request.HTTPBody;
  NSInputStream *stream = request.HTTPBodyStream;
  if (!stream) return request.HTTPBody;
  NSString *lengthHeader = [request valueForHTTPHeaderField:@"Content-Length"];
  long long promised = lengthHeader.longLongValue;
  if (!lengthHeader.length || promised <= 0 ||
      promised > 30 * 1024 * 1024) {
    *outSkippedStream = YES;
    return nil;
  }
  *outFromStream = YES;
  NSMutableData *data = [NSMutableData dataWithCapacity:(NSUInteger)promised];
  @try {
    [stream open];
    uint8_t buffer[65536];
    NSInteger read = 0;
    while ((read = [stream read:buffer maxLength:sizeof(buffer)]) > 0)
      [data appendBytes:buffer length:(NSUInteger)read];
    [stream close];
    if (read < 0)
      [CDSettings.shared bumpCounter:@"network.streamReadError"];
  } @catch (NSException *e) {
    [CDSettings.shared bumpCounter:@"network.streamReadError"];
    CDLog([NSString stringWithFormat:@"body stream read failed: %@",
           e.reason]);
  }
  return data;
}

static NSObject *CDNetworkLock(void) {
  static NSObject *lock;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ lock = [NSObject new]; });
  return lock;
}

// AlwaysAnimate: animated avatars/decorations carry an a_ hash; ask
// the CDN for the .gif instead of the still .png/.webp Discord picked.
// Shape-guarded to avatar/decoration paths on the CDN host only, so
// icons, banners, emoji, and attachments are never touched. Query
// (size=) is preserved.
static NSURLRequest *CDAlwaysAnimateRequest(NSURLRequest *request) {
  if (!CDOn(@"always-animate")) return request;
  NSURL *url = request.URL;
  if (![url.host.lowercaseString isEqualToString:@"cdn.discordapp.com"])
    return request;
  NSString *path = url.path ?: @"";
  if (![path containsString:@"/a_"]) return request;
  static NSRegularExpression *regex;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    regex = [NSRegularExpression regularExpressionWithPattern:
        @"^/(?:avatars/[^/]+|guilds/[^/]+/users/[^/]+/avatars|"
         "avatar-decorations/[^/]+|avatar-decoration-presets)"
         "/a_[A-Za-z0-9_]+\\.(?:png|webp|jpe?g)$"
        options:0 error:nil];
  });
  if (![regex firstMatchInString:path options:0
                           range:NSMakeRange(0, path.length)])
    return request;
  NSURLComponents *parts =
      [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
  parts.path = [[path stringByDeletingPathExtension]
      stringByAppendingPathExtension:@"gif"];
  if (!parts.URL || [parts.URL isEqual:url]) return request;
  NSMutableURLRequest *mutable = [request mutableCopy];
  mutable.URL = parts.URL;
  [CDSettings.shared bumpCounter:@"always-animate.fired"];
  return mutable;
}

// The one request-processing path for both the session swizzles and
// CDNetworkProtocol. Counts and rewrites a relevant request exactly
// once (cordz.rewritten), marks whether the response will be wrapped,
// and returns the request to actually send. For upload-fromData the
// body travels separately: pass hasExplicitBody and read the possibly
// rewritten body from outExplicitBody.
static NSURLRequest *CDProcessRequest(NSURLRequest *request,
                                      NSData *explicitBody,
                                      BOOL hasExplicitBody,
                                      BOOL responseWrapped,
                                      NSData **outExplicitBody) {
  if (outExplicitBody) *outExplicitBody = explicitBody;
  if (!request || CDSafeMode) return request;
  if ([NSURLProtocol propertyForKey:@"cordz.protocolHandled"
                          inRequest:request])
    return request;
  @synchronized (CDNetworkLock()) {
    @try {
      BOOL already = [NSURLProtocol propertyForKey:@"cordz.rewritten"
                                         inRequest:request] != nil;
      if (already) {
        // Body already counted/rewritten by the other path. A GET
        // /users/@me may still need the protocol to mark the response
        // (delegate session, no completion handler to wrap); that is
        // the protocol's call, nothing to redo here.
        return request;
      }
      // AlwaysAnimate runs first; a .gif path no longer matches its
      // own guard, so a second pass (or CDMods doing the same) is a
      // no-op and never double-counts.
      NSURLRequest *next =
          CDModsRewriteRequest(CDAlwaysAnimateRequest(request));
      BOOL isMessage = CDIsMessagePost(next);
      BOOL isAttachments = CDIsAttachmentsPost(next);
      BOOL isMe = CDIsMeGet(next);
      if (!isMessage && !isAttachments && !isMe) return next;
      if (isMessage) {
        CDNetworkPostsSeenSession++;
        [CDSettings.shared bumpCounter:@"network.messagePostsSeen"];
      }
      NSMutableURLRequest *mutable = [next mutableCopy];
      [NSURLProtocol setProperty:@YES forKey:@"cordz.rewritten"
                       inRequest:mutable];
      if (responseWrapped)
        [NSURLProtocol setProperty:@YES forKey:@"cordz.responseWrapped"
                         inRequest:mutable];
      if (isMessage || isAttachments) {
        NSData *body = explicitBody;
        BOOL fromStream = NO;
        BOOL skippedStream = NO;
        if (!hasExplicitBody)
          body = CDExtractRequestBody(next, &fromStream, &skippedStream);
        if (skippedStream) {
          [CDSettings.shared bumpCounter:@"network.streamSkipped"];
        } else if (body.length) {
          NSData *rewritten = body.length > 30 * 1024 * 1024 ? body
              : CDRewriteBody(next, body, isMessage, isAttachments);
          if (![rewritten isEqualToData:body]) {
            CDNetworkRewritesSession++;
            [CDSettings.shared bumpCounter:@"network.rewrites"];
          }
          if (hasExplicitBody) {
            if (outExplicitBody) *outExplicitBody = rewritten;
          } else if (fromStream ||
                     ![rewritten isEqualToData:next.HTTPBody]) {
            // Stream was consumed: the data must ride as HTTPBody now,
            // rewritten or not, or the upload goes out empty.
            mutable.HTTPBody = rewritten;
            mutable.HTTPBodyStream = nil;
            [mutable setValue:[NSString stringWithFormat:@"%lu",
                (unsigned long)rewritten.length]
                forHTTPHeaderField:@"Content-Length"];
          }
        }
      }
      return mutable;
    } @catch (NSException *e) {
      CDLog([NSString stringWithFormat:@"request process failed: %@",
             e.reason]);
      return request;
    }
  }
}

// ------------------------------------------------------------ swizzle helper
//
// Replace-only swizzle: both selectors are installed directly on the
// target class with captured IMPs, never method_exchangeImplementations
// on a method that might be inherited (exchanging an inherited
// replacement corrupts the superclass and can turn the hook into
// infinite recursion). A per class+selector guard makes a second
// install a no-op instead of a silent un-swizzle. For class clusters
// the concrete subclass MUST be swizzled before the abstract class, so
// the category IMP captured for the subclass is still the hook, not
// the already-swapped superclass original.
static BOOL CDSwizzleTarget(Class target, SEL original, SEL replacement) {
  if (!target) return NO;
  if (!CDSwizzledKeys) CDSwizzledKeys = [NSMutableSet set];
  NSString *key = [NSString stringWithFormat:@"%p:%@",
      (void *)target, NSStringFromSelector(original)];
  if ([CDSwizzledKeys containsObject:key]) return YES;
  Method origMethod = class_getInstanceMethod(target, original);
  Method replMethod = class_getInstanceMethod(target, replacement);
  if (!origMethod || !replMethod) return NO;
  IMP origIMP = method_getImplementation(origMethod);
  IMP replIMP = method_getImplementation(replMethod);
  if (origIMP == replIMP) {
    [CDSwizzledKeys addObject:key];
    return YES;
  }
  class_replaceMethod(target, replacement, origIMP,
                      method_getTypeEncoding(origMethod));
  class_replaceMethod(target, original, replIMP,
                      method_getTypeEncoding(replMethod));
  [CDSwizzledKeys addObject:key];
  return YES;
}

static BOOL CDSwizzle(Class cls, SEL original, SEL replacement) {
  return CDSwizzleTarget(cls, original, replacement);
}

static BOOL CDSwizzleClassMethod(Class cls, SEL original, SEL replacement) {
  return cls && CDSwizzleTarget(object_getClass(cls), original, replacement);
}

typedef void (^CDDataCompletion)(NSData *, NSURLResponse *, NSError *);

static CDDataCompletion CDWrapCompletion(NSURLRequest *request,
                                         CDDataCompletion handler) {
  NSTimeInterval startedAt = NSDate.date.timeIntervalSince1970;
  return ^(NSData *data, NSURLResponse *response, NSError *error) {
    if (!CDSafeMode) {
      @try { CDModsObserveResponse(request, data, response, error, startedAt); }
      @catch (NSException *e) { CDLog(e.reason ?: @"observe failed"); }
    }
    // Staff-mark first, then the data-mod response rewrite (which
    // ingested the original above via CDModsObserveResponse). Errors
    // and empty bodies pass through untouched; a rewrite failure
    // delivers the staff-marked original, never nothing.
    NSData *delivered = error ? data : CDStaffMarkedMeData(request, data);
    if (!error && !CDSafeMode && delivered.length) {
      @try {
        delivered = CDModsRewriteResponseData(request, delivered)
            ?: delivered;
      } @catch (NSException *e) {
        CDLog(e.reason ?: @"response rewrite failed");
      }
    }
    if (handler) handler(delivered, response, error);
  };
}

static BOOL CDIsCordzInternal(NSURLRequest *request) {
  return request &&
      [NSURLProtocol propertyForKey:@"cordz.protocolHandled"
                          inRequest:request] != nil;
}

@interface NSURLSession (Cordz)
- (NSURLSessionDataTask *)cd_dataTaskWithRequest:(NSURLRequest *)request;
- (NSURLSessionDataTask *)cd_dataTaskWithRequest:(NSURLRequest *)request
                               completionHandler:(CDDataCompletion)handler;
- (NSURLSessionDataTask *)cd_dataTaskWithURL:(NSURL *)url;
- (NSURLSessionDataTask *)cd_dataTaskWithURL:(NSURL *)url
                           completionHandler:(CDDataCompletion)handler;
- (NSURLSessionUploadTask *)cd_uploadTaskWithRequest:(NSURLRequest *)request
                                            fromData:(NSData *)bodyData;
- (NSURLSessionUploadTask *)cd_uploadTaskWithRequest:(NSURLRequest *)request
                                            fromData:(NSData *)bodyData
                                   completionHandler:(CDDataCompletion)handler;
- (NSURLSessionUploadTask *)cd_uploadTaskWithRequest:(NSURLRequest *)request
                                            fromFile:(NSURL *)fileURL;
- (NSURLSessionUploadTask *)cd_uploadTaskWithRequest:(NSURLRequest *)request
                                            fromFile:(NSURL *)fileURL
                                   completionHandler:(CDDataCompletion)handler;
- (NSURLSessionDownloadTask *)cd_downloadTaskWithRequest:(NSURLRequest *)request;
- (NSURLSessionDownloadTask *)cd_downloadTaskWithRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURL *, NSURLResponse *, NSError *))handler;
- (NSURLSessionDownloadTask *)cd_downloadTaskWithURL:(NSURL *)url;
- (NSURLSessionDownloadTask *)cd_downloadTaskWithURL:(NSURL *)url
    completionHandler:(void (^)(NSURL *, NSURLResponse *, NSError *))handler;
- (NSURLSessionWebSocketTask *)cd_webSocketTaskWithURL:(NSURL *)url;
- (NSURLSessionWebSocketTask *)cd_webSocketTaskWithURL:(NSURL *)url
                                             protocols:(NSArray<NSString *> *)protocols;
- (NSURLSessionWebSocketTask *)cd_webSocketTaskWithRequest:(NSURLRequest *)request;
@end

// Upload-fromFile: rewrite only when the file fits the cap; a changed
// body goes out from a temp file. Returns the file to upload and sets
// cleanupURL when it is our temp copy.
static NSURL *CDProcessUploadFile(NSURLRequest *request, NSURL *fileURL,
                                  BOOL responseWrapped,
                                  NSURLRequest **outRequest,
                                  NSURL **cleanupURL) {
  *outRequest = request;
  *cleanupURL = nil;
  if (CDSafeMode || CDIsCordzInternal(request)) return fileURL;
  NSNumber *size = nil;
  [fileURL getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
  if (!size || size.unsignedLongLongValue > 30 * 1024 * 1024) {
    // Too big to rewrite: still count/mark a message post, send as-is.
    *outRequest = CDProcessRequest(request, nil, NO, responseWrapped, nil);
    return fileURL;
  }
  NSData *body = [NSData dataWithContentsOfURL:fileURL];
  if (!body) {
    *outRequest = CDProcessRequest(request, nil, NO, responseWrapped, nil);
    return fileURL;
  }
  NSData *nextBody = nil;
  *outRequest = CDProcessRequest(request, body, YES, responseWrapped,
                                 &nextBody);
  if (!nextBody || [nextBody isEqualToData:body]) return fileURL;
  NSURL *temp = [NSURL fileURLWithPath:[NSTemporaryDirectory()
      stringByAppendingPathComponent:
          [NSString stringWithFormat:@"cordz-upload-%@",
              NSUUID.UUID.UUIDString]]];
  if (![nextBody writeToURL:temp atomically:NO]) return fileURL;
  *cleanupURL = temp;
  return temp;
}

@implementation NSURLSession (Cordz)
- (NSURLSessionDataTask *)cd_dataTaskWithRequest:(NSURLRequest *)request {
  if (CDIsCordzInternal(request))
    return [self cd_dataTaskWithRequest:request];
  NSURLRequest *next = CDProcessRequest(request, nil, NO, NO, nil);
  return [self cd_dataTaskWithRequest:next];
}
- (NSURLSessionDataTask *)cd_dataTaskWithRequest:(NSURLRequest *)request
                               completionHandler:(CDDataCompletion)handler {
  if (CDIsCordzInternal(request))
    return [self cd_dataTaskWithRequest:request completionHandler:handler];
  NSURLRequest *next = CDProcessRequest(request, nil, NO, YES, nil);
  return [self cd_dataTaskWithRequest:next
                    completionHandler:CDWrapCompletion(next, handler)];
}
- (NSURLSessionDataTask *)cd_dataTaskWithURL:(NSURL *)url {
  NSURLRequest *request = [NSURLRequest requestWithURL:url];
  NSURLRequest *next = CDProcessRequest(request, nil, NO, NO, nil);
  if (next == request) return [self cd_dataTaskWithURL:url];
  return [self cd_dataTaskWithRequest:next];
}
- (NSURLSessionDataTask *)cd_dataTaskWithURL:(NSURL *)url
                           completionHandler:(CDDataCompletion)handler {
  NSURLRequest *request = [NSURLRequest requestWithURL:url];
  NSURLRequest *next = CDProcessRequest(request, nil, NO, YES, nil);
  if (next == request)
    return [self cd_dataTaskWithURL:url
                  completionHandler:CDWrapCompletion(next, handler)];
  return [self cd_dataTaskWithRequest:next
                    completionHandler:CDWrapCompletion(next, handler)];
}
- (NSURLSessionUploadTask *)cd_uploadTaskWithRequest:(NSURLRequest *)request
                                            fromData:(NSData *)bodyData {
  if (CDIsCordzInternal(request))
    return [self cd_uploadTaskWithRequest:request fromData:bodyData];
  NSData *nextBody = nil;
  NSURLRequest *next = CDProcessRequest(request, bodyData, YES, NO,
                                        &nextBody);
  return [self cd_uploadTaskWithRequest:next fromData:nextBody];
}
- (NSURLSessionUploadTask *)cd_uploadTaskWithRequest:(NSURLRequest *)request
                                            fromData:(NSData *)bodyData
                                   completionHandler:(CDDataCompletion)handler {
  if (CDIsCordzInternal(request))
    return [self cd_uploadTaskWithRequest:request fromData:bodyData
                        completionHandler:handler];
  NSData *nextBody = nil;
  NSURLRequest *next = CDProcessRequest(request, bodyData, YES, YES,
                                        &nextBody);
  return [self cd_uploadTaskWithRequest:next fromData:nextBody
                      completionHandler:CDWrapCompletion(next, handler)];
}
- (NSURLSessionUploadTask *)cd_uploadTaskWithRequest:(NSURLRequest *)request
                                            fromFile:(NSURL *)fileURL {
  NSURLRequest *next = nil;
  NSURL *cleanup = nil;
  NSURL *file = CDProcessUploadFile(request, fileURL, NO, &next, &cleanup);
  // No completion to clean up in; the temp copy lives in the system
  // temp directory, which iOS purges.
  return [self cd_uploadTaskWithRequest:next fromFile:file];
}
- (NSURLSessionUploadTask *)cd_uploadTaskWithRequest:(NSURLRequest *)request
                                            fromFile:(NSURL *)fileURL
                                   completionHandler:(CDDataCompletion)handler {
  NSURLRequest *next = nil;
  NSURL *cleanup = nil;
  NSURL *file = CDProcessUploadFile(request, fileURL, YES, &next, &cleanup);
  CDDataCompletion wrapped = CDWrapCompletion(next, handler);
  return [self cd_uploadTaskWithRequest:next fromFile:file
      completionHandler:^(NSData *data, NSURLResponse *response,
                          NSError *error) {
    if (cleanup)
      [[NSFileManager defaultManager] removeItemAtURL:cleanup error:nil];
    wrapped(data, response, error);
  }];
}
- (NSURLSessionDownloadTask *)cd_downloadTaskWithRequest:(NSURLRequest *)request {
  if (CDIsCordzInternal(request))
    return [self cd_downloadTaskWithRequest:request];
  NSURLRequest *next = CDProcessRequest(request, nil, NO, NO, nil);
  return [self cd_downloadTaskWithRequest:next];
}
- (NSURLSessionDownloadTask *)cd_downloadTaskWithRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURL *, NSURLResponse *, NSError *))handler {
  if (CDIsCordzInternal(request))
    return [self cd_downloadTaskWithRequest:request
                          completionHandler:handler];
  NSURLRequest *next = CDProcessRequest(request, nil, NO, YES, nil);
  NSTimeInterval startedAt = NSDate.date.timeIntervalSince1970;
  return [self cd_downloadTaskWithRequest:next
      completionHandler:^(NSURL *location, NSURLResponse *response,
                          NSError *error) {
    // A downloaded /users/@me is the only body worth touching here:
    // staff-mark the file in place before Discord reads it.
    if (!error && location && CDIsMeGet(next)) {
      @try {
        NSData *data = [NSData dataWithContentsOfURL:location];
        NSData *marked = CDStaffMarkedMeData(next, data);
        if (marked && ![marked isEqualToData:data])
          [marked writeToURL:location atomically:NO];
        if (!CDSafeMode)
          CDModsObserveResponse(next, data, response, error, startedAt);
      } @catch (NSException *e) { CDLog(e.reason ?: @"download mark failed"); }
    }
    if (handler) handler(location, response, error);
  }];
}
- (NSURLSessionDownloadTask *)cd_downloadTaskWithURL:(NSURL *)url {
  NSURLRequest *request = [NSURLRequest requestWithURL:url];
  NSURLRequest *next = CDProcessRequest(request, nil, NO, NO, nil);
  if (next == request) return [self cd_downloadTaskWithURL:url];
  return [self cd_downloadTaskWithRequest:next];
}
- (NSURLSessionDownloadTask *)cd_downloadTaskWithURL:(NSURL *)url
    completionHandler:(void (^)(NSURL *, NSURLResponse *, NSError *))handler {
  NSURLRequest *request = [NSURLRequest requestWithURL:url];
  NSURLRequest *next = CDProcessRequest(request, nil, NO, YES, nil);
  if (next == request)
    return [self cd_downloadTaskWithURL:url completionHandler:handler];
  // Route through the request variant so markers/rewrites stick; its
  // cd_ selector is the original implementation after swizzling, so
  // call the public selector to get the wrapper above.
  return [self downloadTaskWithRequest:next completionHandler:handler];
}
- (NSURLSessionWebSocketTask *)cd_webSocketTaskWithURL:(NSURL *)url {
  NSURLSessionWebSocketTask *task =
      [self cd_webSocketTaskWithURL:CDGatewayURL(url)];
  if (!CDSafeMode && [url.host containsString:@"discord"])
    CDModsCaptureGatewayTask(task);
  return task;
}
- (NSURLSessionWebSocketTask *)cd_webSocketTaskWithURL:(NSURL *)url
                                             protocols:(NSArray<NSString *> *)protocols {
  NSURLSessionWebSocketTask *task =
      [self cd_webSocketTaskWithURL:CDGatewayURL(url) protocols:protocols];
  if (!CDSafeMode && [url.host containsString:@"discord"])
    CDModsCaptureGatewayTask(task);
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
  if (!CDSafeMode && [request.URL.host containsString:@"discord"])
    CDModsCaptureGatewayTask(task);
  return task;
}
@end

// ------------------------------------------------------- CDNetworkProtocol
//
// Catches relevant requests the task-creation swizzles did not process:
// sessions Discord built before/without our hooks seeing creation,
// delegate-based /users/@me fetches whose response needs staff-marking
// but has no completion handler to wrap, and (beta 10) delegate-based
// Discord API GETs a data mod wants to response-rewrite. Forwards on
// its own session whose configuration has this protocol removed, so
// it cannot loop;
// cordz.protocolHandled on the forwarded request is the second lock.

static char CDNoProtocolInjectKey;

@interface CDNetworkProtocol : NSURLProtocol <NSURLSessionDataDelegate>
@property (nonatomic, strong) NSURLSession *forwardSession;
@property (nonatomic, strong) NSURLSessionDataTask *forwardTask;
@property (nonatomic, strong) NSMutableData *buffer;
@property (nonatomic, strong) NSURLResponse *forwardResponse;
@property (nonatomic, strong) NSURLRequest *forwardRequest;
@property (nonatomic) NSTimeInterval startedAt;
@property (nonatomic) BOOL stopped;
@property (nonatomic) BOOL flushed;
@end

@implementation CDNetworkProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
  if (CDSafeMode) return NO;
  NSString *scheme = request.URL.scheme.lowercaseString ?: @"";
  if (![scheme isEqualToString:@"https"] &&
      ![scheme isEqualToString:@"http"])
    return NO;
  if ([NSURLProtocol propertyForKey:@"cordz.protocolHandled"
                          inRequest:request] ||
      [NSURLProtocol propertyForKey:@"cordz.responseWrapped"
                          inRequest:request])
    return NO;
  BOOL rewritten = [NSURLProtocol propertyForKey:@"cordz.rewritten"
                                       inRequest:request] != nil;
  if (CDIsMeGet(request)) return YES; // rewritten or not: mark response
  if (rewritten) return NO;           // session hook already did the body
  // Beta 10: delegate-session Discord API GETs (no completion handler
  // to wrap) whose response a data mod rewrites. GET only, API host
  // only; rewritten/responseWrapped/protocolHandled already excluded
  // above, so the completion-wrapper path is never double-delivered.
  if ((!request.HTTPMethod.length ||
       [request.HTTPMethod isEqualToString:@"GET"]) &&
      CDIsDiscordAPIURL(request.URL)) {
    @try {
      if (CDModsWantsResponseRewrite(request)) return YES;
    } @catch (NSException *e) {
      return NO;
    }
  }
  if (!CDIsMessagePost(request) && !CDIsAttachmentsPost(request))
    return NO;
  // A POST with no body in the request is an upload-task body we cannot
  // see; forwarding it would send an empty message. The session hook
  // owns those. Only intercept bodies we can actually carry.
  return request.HTTPBody.length > 0 || request.HTTPBodyStream != nil;
}

+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request {
  return request;
}

- (void)startLoading {
  self.startedAt = NSDate.date.timeIntervalSince1970;
  self.buffer = [NSMutableData data];
  @try {
    NSURLRequest *processed =
        CDProcessRequest(self.request, nil, NO, YES, nil);
    NSMutableURLRequest *forward = [processed mutableCopy];
    [NSURLProtocol setProperty:@YES forKey:@"cordz.protocolHandled"
                     inRequest:forward];
    [NSURLProtocol setProperty:@YES forKey:@"cordz.rewritten"
                     inRequest:forward];
    self.forwardRequest = forward;
    NSURLSessionConfiguration *config =
        [NSURLSessionConfiguration defaultSessionConfiguration];
    NSMutableArray *classes = [NSMutableArray array];
    for (Class cls in config.protocolClasses ?: @[])
      if (cls != CDNetworkProtocol.class) [classes addObject:cls];
    config.protocolClasses = classes;
    // Our own session must not get the protocol injected back in.
    objc_setAssociatedObject(config, &CDNoProtocolInjectKey, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    self.forwardSession = [NSURLSession sessionWithConfiguration:config
                                                         delegate:self
                                                    delegateQueue:nil];
    self.forwardTask = [self.forwardSession dataTaskWithRequest:forward];
    [self.forwardTask resume];
  } @catch (NSException *e) {
    CDLog([NSString stringWithFormat:@"protocol forward failed: %@",
           e.reason]);
    [self.client URLProtocol:self didFailWithError:
        [NSError errorWithDomain:NSURLErrorDomain
                            code:NSURLErrorUnknown userInfo:nil]];
  }
}

- (void)stopLoading {
  self.stopped = YES;
  [self.forwardTask cancel];
  [self.forwardSession invalidateAndCancel];
}

- (void)URLSession:(NSURLSession *)session
          dataTask:(NSURLSessionDataTask *)task
didReceiveResponse:(NSURLResponse *)response
 completionHandler:(void (^)(NSURLSessionResponseDisposition))handler {
  self.forwardResponse = response;
  if (!self.stopped)
    [self.client URLProtocol:self didReceiveResponse:response
          cacheStoragePolicy:NSURLCacheStorageNotAllowed];
  handler(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session
          dataTask:(NSURLSessionDataTask *)task
    didReceiveData:(NSData *)data {
  if (self.flushed) {
    if (!self.stopped) [self.client URLProtocol:self didLoadData:data];
    return;
  }
  [self.buffer appendData:data];
  // Relevant responses are small JSON. If one ever streams past 8MB,
  // flush and pass the rest through rather than buffering forever
  // (staff-marking is then skipped; /users/@me never gets near this).
  if (self.buffer.length > 8 * 1024 * 1024) {
    self.flushed = YES;
    if (!self.stopped) [self.client URLProtocol:self didLoadData:self.buffer];
    self.buffer = [NSMutableData data];
  }
}

- (void)URLSession:(NSURLSession *)session
              task:(NSURLSessionTask *)task
willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)newRequest
 completionHandler:(void (^)(NSURLRequest *))handler {
  if (!self.stopped)
    [self.client URLProtocol:self wasRedirectedToRequest:newRequest
            redirectResponse:response];
  handler(nil); // loading system re-issues; canInit decides again
}

- (void)URLSession:(NSURLSession *)session
              task:(NSURLSessionTask *)task
didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
 completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition,
                              NSURLCredential *))handler {
  handler(NSURLSessionAuthChallengePerformDefaultHandling, nil);
}

- (void)URLSession:(NSURLSession *)session
              task:(NSURLSessionTask *)task
didCompleteWithError:(NSError *)error {
  if (!self.stopped) {
    if (error) {
      [self.client URLProtocol:self didFailWithError:error];
    } else {
      if (!self.flushed) {
        // Staff-mark, then data-mod rewrite, same order as the
        // completion wrapper. A flushed (over-cap) response was
        // already passed through unrewritten chunk by chunk.
        NSData *data = CDStaffMarkedMeData(self.forwardRequest, self.buffer);
        if (!CDSafeMode && data.length) {
          @try {
            data = CDModsRewriteResponseData(self.forwardRequest, data)
                ?: data;
          } @catch (NSException *e) {
            CDLog(e.reason ?: @"protocol response rewrite failed");
          }
        }
        if (data.length) [self.client URLProtocol:self didLoadData:data];
      }
      [self.client URLProtocolDidFinishLoading:self];
    }
    @try {
      CDModsObserveResponse(self.forwardRequest,
                            self.flushed ? nil : self.buffer,
                            self.forwardResponse, error, self.startedAt);
    } @catch (NSException *e) { CDLog(e.reason ?: @"protocol observe failed"); }
  }
  [self.forwardSession finishTasksAndInvalidate];
}
@end

// Inject CDNetworkProtocol into every session Discord creates.
// registerClass alone only covers the shared/default loading path;
// custom configurations need the class in protocolClasses. The config
// is copied, never mutated in place. Background sessions ignore
// protocolClasses (system limitation); the task swizzles cover those.
@interface NSURLSession (CordzProtocol)
+ (NSURLSession *)cd_sessionWithConfiguration:(NSURLSessionConfiguration *)config
                                     delegate:(id<NSURLSessionDelegate>)delegate
                                delegateQueue:(NSOperationQueue *)queue;
@end

@implementation NSURLSession (CordzProtocol)
+ (NSURLSession *)cd_sessionWithConfiguration:(NSURLSessionConfiguration *)config
                                     delegate:(id<NSURLSessionDelegate>)delegate
                                delegateQueue:(NSOperationQueue *)queue {
  if (CDSafeMode || !config ||
      objc_getAssociatedObject(config, &CDNoProtocolInjectKey) ||
      [config.protocolClasses containsObject:CDNetworkProtocol.class])
    return [self cd_sessionWithConfiguration:config delegate:delegate
                               delegateQueue:queue];
  @try {
    NSURLSessionConfiguration *copy = [config copy];
    NSMutableArray *classes =
        [NSMutableArray arrayWithObject:CDNetworkProtocol.class];
    for (Class cls in copy.protocolClasses ?: @[])
      if (cls != CDNetworkProtocol.class) [classes addObject:cls];
    copy.protocolClasses = classes;
    return [self cd_sessionWithConfiguration:copy delegate:delegate
                               delegateQueue:queue];
  } @catch (NSException *e) {
    CDLog([NSString stringWithFormat:@"protocol inject failed: %@",
           e.reason]);
    return [self cd_sessionWithConfiguration:config delegate:delegate
                               delegateQueue:queue];
  }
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
  // Beta 10: the send rewrite ingests the original frame (presence
  // merge/strip, silent-typing guard) and returns what to actually
  // send; nil suppresses the frame and reports success to Discord.
  // Binary frames pass untouched. A rewrite failure fails open and
  // sends the original, never drops Discord's frame by accident.
  if (!CDSafeMode && message.string) {
    NSString *rewritten = message.string;
    BOOL suppress = NO;
    @try {
      rewritten = CDModsRewriteGatewaySend(message.string);
      suppress = rewritten == nil;
    } @catch (NSException *e) {
      CDLog(e.reason ?: @"gateway send rewrite failed");
      rewritten = message.string;
      suppress = NO;
    }
    if (suppress) {
      if (handler) handler(nil);
      return;
    }
    if (![rewritten isEqualToString:message.string])
      message = [[NSURLSessionWebSocketMessage alloc]
          initWithString:rewritten];
  }
  [self cd_sendMessage:message completionHandler:handler];
}
- (void)cd_receiveMessageWithCompletionHandler:
    (void (^)(NSURLSessionWebSocketMessage *, NSError *))handler {
  [self cd_receiveMessageWithCompletionHandler:
      ^(NSURLSessionWebSocketMessage *message, NSError *error) {
    NSURLSessionWebSocketMessage *delivered = message;
    if (!CDSafeMode && message && !error) {
      @try {
        if (message.string) {
          // Rewrite ingests the original, staff-mark runs on the
          // result, Discord only ever sees the final text.
          NSString *rewritten =
              CDModsRewriteGatewayReceive(message.string)
                  ?: message.string;
          NSString *marked = CDStaffMarkedReady(rewritten);
          if (![marked isEqualToString:message.string])
            delivered = [[NSURLSessionWebSocketMessage alloc]
                initWithString:marked];
        } else if (message.data.length) {
          // Binary frame: only touch it when it is plain UTF-8 JSON
          // (compressed/ETF frames fail the decode or the brace
          // check and pass through byte-identical). Deliver as a
          // string message only when the rewrite changed something.
          [CDSettings.shared bumpCounter:@"gateway.binaryFrames"];
          if (message.data.length <= 16 * 1024 * 1024) {
            NSString *text = [[NSString alloc]
                initWithData:message.data
                    encoding:NSUTF8StringEncoding];
            NSString *trimmed = [text
                stringByTrimmingCharactersInSet:
                    NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if ([trimmed hasPrefix:@"{"]) {
              NSString *rewritten =
                  CDModsRewriteGatewayReceive(text) ?: text;
              NSString *marked = CDStaffMarkedReady(rewritten);
              if (![marked isEqualToString:text])
                delivered = [[NSURLSessionWebSocketMessage alloc]
                    initWithString:marked];
            }
          }
        }
      } @catch (NSException *e) {
        CDLog(e.reason ?: @"gateway receive rewrite failed");
        delivered = message;
      }
    }
    if (handler) handler(delivered, error);
  }];
}
@end

// Constructor-time install. Safe mode installs nothing at all. The
// concrete cluster subclass goes first (see CDSwizzleTarget), then the
// abstract class; CDFeaturesInstall calls this again as a fallback and
// the guards make that a no-op.
void CDFeaturesInstallNetworkEarly(void) {
  if (CDNetworkEarlyInstalled) return;
  if (CDSafeMode) {
    CDLog(@"network early skipped: safe mode");
    return;
  }
  CDNetworkEarlyInstalled = YES;
  if (!CDHookState) CDHookState = [NSMutableDictionary dictionary];
  @try {
    CDNetworkProtocolRegistered =
        [NSURLProtocol registerClass:CDNetworkProtocol.class];
    NSArray<NSArray<NSString *> *> *pairs = @[
      @[ @"dataTaskWithRequest:", @"cd_dataTaskWithRequest:" ],
      @[ @"dataTaskWithRequest:completionHandler:",
         @"cd_dataTaskWithRequest:completionHandler:" ],
      @[ @"dataTaskWithURL:", @"cd_dataTaskWithURL:" ],
      @[ @"dataTaskWithURL:completionHandler:",
         @"cd_dataTaskWithURL:completionHandler:" ],
      @[ @"uploadTaskWithRequest:fromData:",
         @"cd_uploadTaskWithRequest:fromData:" ],
      @[ @"uploadTaskWithRequest:fromData:completionHandler:",
         @"cd_uploadTaskWithRequest:fromData:completionHandler:" ],
      @[ @"uploadTaskWithRequest:fromFile:",
         @"cd_uploadTaskWithRequest:fromFile:" ],
      @[ @"uploadTaskWithRequest:fromFile:completionHandler:",
         @"cd_uploadTaskWithRequest:fromFile:completionHandler:" ],
      @[ @"downloadTaskWithRequest:", @"cd_downloadTaskWithRequest:" ],
      @[ @"downloadTaskWithRequest:completionHandler:",
         @"cd_downloadTaskWithRequest:completionHandler:" ],
      @[ @"downloadTaskWithURL:", @"cd_downloadTaskWithURL:" ],
      @[ @"downloadTaskWithURL:completionHandler:",
         @"cd_downloadTaskWithURL:completionHandler:" ],
      @[ @"webSocketTaskWithURL:", @"cd_webSocketTaskWithURL:" ],
      @[ @"webSocketTaskWithURL:protocols:",
         @"cd_webSocketTaskWithURL:protocols:" ],
      @[ @"webSocketTaskWithRequest:", @"cd_webSocketTaskWithRequest:" ],
    ];
    NSMutableArray<Class> *sessionClasses = [NSMutableArray array];
    Class local = NSClassFromString(@"__NSURLSessionLocal");
    if (local && local != NSURLSession.class)
      [sessionClasses addObject:local];
    [sessionClasses addObject:NSURLSession.class];
    BOOL allOK = CDNetworkProtocolRegistered;
    for (Class cls in sessionClasses)
      for (NSArray<NSString *> *pair in pairs)
        allOK = CDSwizzle(cls, NSSelectorFromString(pair[0]),
                          NSSelectorFromString(pair[1])) && allOK;
    for (Class cls in sessionClasses)
      allOK = CDSwizzleClassMethod(
          cls, @selector(sessionWithConfiguration:delegate:delegateQueue:),
          @selector(cd_sessionWithConfiguration:delegate:delegateQueue:))
          && allOK;
    NSMutableArray<Class> *socketClasses = [NSMutableArray array];
    Class localSocket = NSClassFromString(@"__NSURLSessionWebSocketTask");
    if (localSocket && localSocket != NSURLSessionWebSocketTask.class)
      [socketClasses addObject:localSocket];
    [socketClasses addObject:NSURLSessionWebSocketTask.class];
    for (Class cls in socketClasses) {
      allOK = CDSwizzle(cls, @selector(sendMessage:completionHandler:),
                        @selector(cd_sendMessage:completionHandler:)) && allOK;
      allOK = CDSwizzle(cls, @selector(receiveMessageWithCompletionHandler:),
                        @selector(cd_receiveMessageWithCompletionHandler:))
          && allOK;
    }
    // Commands must exist before Discord can send one; registering
    // them 4s after activation (stage 1) lost early sends.
    @try { CDModsRegisterCommandsEarly(); }
    @catch (NSException *e) {
      CDLog([NSString stringWithFormat:@"command register failed: %@",
             e.reason]);
    }
    CDHookState[@"network"] = @(allOK);
    CDHookState[@"networkEarly"] = @YES;
    CDHookState[@"protocol"] = @(CDNetworkProtocolRegistered);
    CDLog([NSString stringWithFormat:
        @"network early installed ok=%d protocol=%d local=%@",
        allOK, CDNetworkProtocolRegistered,
        local ? NSStringFromClass(local) : @"none"]);
  } @catch (NSException *e) {
    CDHookState[@"network"] = @NO;
    CDLog([NSString stringWithFormat:@"network early failed: %@ %@",
           e.name, e.reason]);
  }
}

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
static NSString *CDThemePaletteName;
static NSString *CDThemeAppliedName;
static BOOL CDThemeAppliedActive;
static NSUInteger CDThemeGeneration;
static __weak UIView *CDSettingsSectionView;
static CGFloat CDSettingsSectionHeight(void);
static void CDLayoutSettingsSection(UIView *section, CGFloat width);
// Settings-section anchoring state (defined with the insertion code
// below; declared here so layoutSubviews can re-glue synchronously).
static __weak UIView *CDShiftParent;
static __weak UIView *CDShiftAnchorChild;
static void CDEnforceSettingsShift(UIView *parent, UIView *section);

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
  if (active &&
      ![CDThemePaletteName isEqualToString:CDSettings.shared.themeName]) {
    // Resolved palette is cached in CDSettings; the color map cache
    // only resets when the theme actually changes, so repeat applies
    // (appear, menu close) hit cached original->themed mappings.
    CDThemePalette = CDSettings.shared.themePalette;
    CDThemePaletteName = [CDSettings.shared.themeName copy];
    if (!CDThemeCache) CDThemeCache = [NSMutableDictionary dictionary];
    [CDThemeCache removeAllObjects];
  }
  CDThemeActive = active;
}

// The injected cordz section follows the theme like the Discord cards
// around it (it used to stay dark grey on a themed Settings). Menu
// pages read palette colors directly when they build; the section is
// built once, so repaint it here on every theme apply/insert.
static void CDRepaintSettingsSection(void) {
  UIView *section = CDSettingsSectionView;
  if (!section) return;
  // Beta 11: repaint must never leave a collapsed section behind.
  // Phoenix resizing/reparenting the container used to shrink the
  // section through its FlexibleWidth autoresizing mask (icons only,
  // labels gone, overlapping Account Settings). The section now has
  // no autoresizing mask; its frame is repaired explicitly here, on
  // every scan/enforce, and from its own layoutSubviews.
  if (section.window && section.window.bounds.size.width >= 200) {
    CGFloat wantWidth = section.window.bounds.size.width - 32;
    CGFloat wantHeight = CDSettingsSectionHeight();
    if (fabs(section.frame.size.width - wantWidth) > 0.5 ||
        fabs(section.frame.size.height - wantHeight) > 0.5) {
      CGRect frame = section.frame;
      frame.size = CGSizeMake(wantWidth, wantHeight);
      section.frame = frame;
    }
    CDLayoutSettingsSection(section, wantWidth);
  }
  CDThemeRefreshState();
  NSDictionary *pal = CDThemeActive ? CDThemePalette : nil;
  UIColor *card = pal ? pal[@"card"] : [CDSettings colorFromHex:@"#2c2c32"];
  UIColor *text = pal ? pal[@"text"] : [CDSettings colorFromHex:@"#f3f3f3"];
  UIColor *headerColor =
      pal ? pal[@"text"] : [CDSettings colorFromHex:@"#f2f3f5"];
  UIColor *muted = pal ? pal[@"muted"] : [CDSettings colorFromHex:@"#949ba4"];
  CDThemeSuppressBegin();
  for (UIView *sub in section.subviews) {
    if ([sub isKindOfClass:UILabel.class]) {
      ((UILabel *)sub).textColor = headerColor;
      continue;
    }
    sub.backgroundColor = card;
    for (UIView *row in sub.subviews) {
      for (UIView *part in row.subviews) {
        if ([part isKindOfClass:UILabel.class])
          ((UILabel *)part).textColor = text;
        else if ([part isKindOfClass:UIImageView.class])
          part.tintColor =
              part.frame.size.width <= 16 ? muted : text;
      }
    }
  }
  CDThemeSuppressEnd();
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
  // On a re-walk (theme switch, appear), map the recorded Discord
  // original, not the already-themed color now on the view. If the
  // result equals what is already showing, skip: already themed.
  NSMutableDictionary *record = CDThemeOriginals
      ? [CDThemeOriginals objectForKey:view] : nil;
  UIColor *source = original;
  if (!refresh && record[slot] && record[slot] != (id)NSNull.null)
    source = record[slot];
  UIColor *mapped = CDThemeMapColor(source, role);
  if (!mapped || [mapped isEqual:original]) return nil;
  if (!record) record = CDThemeRecord(view);
  if (refresh || !record[slot])
    record[slot] = original ?: (id)NSNull.null;
  return mapped;
}

static NSAttributedString *CDThemeMapAttributed(UIView *view,
                                                NSAttributedString *text,
                                                BOOL refresh) {
  if (!text.length) return nil;
  NSMutableDictionary *existing = CDThemeOriginals
      ? [CDThemeOriginals objectForKey:view] : nil;
  NSAttributedString *source = text;
  if (!refresh && existing[@"attributed"] &&
      existing[@"attributed"] != (id)NSNull.null)
    source = existing[@"attributed"];
  __block BOOL changed = NO;
  NSMutableAttributedString *next = [source mutableCopy];
  [source enumerateAttribute:NSForegroundColorAttributeName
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
  if (!changed || [next isEqualToAttributedString:text]) return nil;
  NSMutableDictionary *record = CDThemeRecord(view);
  if (refresh || !record[@"attributed"])
    record[@"attributed"] = source;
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
    NSMutableDictionary *existing = CDThemeLayerOriginals
        ? [CDThemeLayerOriginals objectForKey:layer] : nil;
    UIColor *source = original;
    if (existing[slots[i].slot] &&
        existing[slots[i].slot] != (id)NSNull.null &&
        [existing[slots[i].slot] isKindOfClass:UIColor.class])
      source = existing[slots[i].slot];
    UIColor *mapped = CDThemeMapColor(source, slots[i].role);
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
    NSMutableDictionary *existing = CDThemeLayerOriginals
        ? [CDThemeLayerOriginals objectForKey:layer] : nil;
    NSArray *sourceStops = existing[@"gradient"] ?: gradient.colors;
    NSMutableArray *colors = [NSMutableArray array];
    BOOL gradientChanged = NO;
    for (id stop in sourceStops ?: @[]) {
      UIColor *stopColor = [UIColor colorWithCGColor:(CGColorRef)stop];
      UIColor *stopMapped = CDThemeMapColor(stopColor, 0);
      [colors addObject:(id)(stopMapped ?: stopColor).CGColor];
      if (stopMapped) gradientChanged = YES;
    }
    if (gradientChanged && ![colors isEqualToArray:gradient.colors]) {
      NSMutableDictionary *record = CDThemeLayerRecord(layer);
      if (!record[@"gradient"]) record[@"gradient"] = sourceStops;
      gradient.colors = colors;
      changed++;
    }
  }
  for (CALayer *sub in [layer.sublayers copy]) {
    // Layers owned by a subview are handled when the view walk reaches
    // that subview; recursing into them here recolored every layer once
    // per ancestor view.
    if ([sub.delegate isKindOfClass:UIView.class]) continue;
    changed += CDThemeRecolorLayer(sub, depth + 1, budget);
  }
  if (changed) [layer setNeedsDisplay];
  return changed;
}

// Incremental walk: visible window first, a few hundred views per
// runloop turn, so applying a theme (or launching with one) never
// freezes or repaints in one long blocking pass. A new apply bumps
// the generation and cancels the rest of the old walk. Setter
// interception covers surfaces Discord colors after this; the walk
// only catches what is already on screen.
static void CDThemeWalkAsync(void) {
  NSUInteger generation = ++CDThemeGeneration;
  NSMutableArray<UIView *> *stack = [NSMutableArray array];
  NSMutableArray<NSNumber *> *depths = [NSMutableArray array];
  NSInteger windowCount = 0;
  // Normal windows only (menu window is palette-driven), key window
  // last on the stack so it is walked first.
  NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
  for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
    if (![scene isKindOfClass:UIWindowScene.class]) continue;
    for (UIWindow *window in ((UIWindowScene *)scene).windows) {
      if (window.hidden || window.windowLevel != UIWindowLevelNormal)
        continue;
      [windows addObject:window];
      windowCount++;
      window.tintColor = CDThemePalette[@"accent"];
    }
  }
  for (UIWindow *window in windows) {
    [stack addObject:window];
    [depths addObject:@0];
  }
  CDThemeWindowCount = windowCount;
  CDThemeLayerCount = 0;
  __block NSInteger budget = 12000;
  __block NSInteger layerBudget = 12000;
  __block NSInteger changed = 0;
  __block void (^step)(void);
  step = ^{
    if (generation != CDThemeGeneration || !CDThemeActive) return;
    @try {
      CDThemeApplying = YES;
      NSInteger slice = 500;
      while (stack.count && slice-- > 0 && budget > 0) {
        UIView *view = stack.lastObject;
        NSInteger depth = depths.lastObject.integerValue;
        [stack removeLastObject];
        [depths removeLastObject];
        budget--;
        if (depth > 32 || CDThemeInMenu(view)) continue;
        NSInteger viewChanged = CDThemeRecolorView(view);
        NSInteger layerChanged =
            CDThemeRecolorLayer(view.layer, 0, &layerBudget);
        CDThemeLayerCount += layerChanged;
        if (viewChanged || layerChanged) [view setNeedsDisplay];
        changed += viewChanged + layerChanged;
        for (UIView *sub in view.subviews) {
          [stack addObject:sub];
          [depths addObject:@(depth + 1)];
        }
      }
      CDThemeApplying = NO;
    } @catch (NSException *e) {
      CDThemeApplying = NO;
      CDLog([NSString stringWithFormat:@"theme apply failed: %@",
                                        e.reason]);
      return;
    }
    CDThemeRecoloredCount = changed;
    if (stack.count && budget > 0)
      dispatch_async(dispatch_get_main_queue(), step);
  };
  // First slice now, so the change is visible the same frame the
  // user taps Apply; the rest fills in over the next turns.
  step();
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
  CDRepaintSettingsSection();
  CDThemeAppliedName = [CDSettings.shared.themeName copy];
  CDThemeAppliedActive = CDThemeActive;
  if (!CDThemeActive) {
    CDThemeGeneration++;
    CDThemeRestoreAll();
    return;
  }
  CDThemeWalkAsync();
}

// Live theme apply, callable while the menu is open (Design Apply):
// instant, no exit/relaunch. Only the theme walk runs; scans still
// wait for menu close.
void CDFeaturesApplyThemeNow(void) {
  CDThemeApplyAll();
}

static void CDScheduleThemeWalk(void) {
  if (CDMenuOpen) return;
  if (!CDThemeActive || CDThemeWalkScheduled || CDThemeApplying) return;
  // Already applied this theme and nothing new appeared since the
  // walk: setter interception covers new surfaces, so skip the
  // repeat full walk on every viewDidAppear.
  if ([CDThemeAppliedName isEqualToString:CDSettings.shared.themeName])
    return;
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
      if (noPending && view.accessibilityLabel.length &&
          ![view.accessibilityIdentifier hasPrefix:@"cordz."]) {
        // Phoenix rows expose no badgeValue; the pending count rides
        // in the accessibility label ("Friend requests, 3") with a
        // small numeric badge label as a direct subview. Hide only
        // that badge, only when it really is a bare count, and count
        // only an actual clear.
        NSString *a11y = view.accessibilityLabel.lowercaseString;
        if (([a11y containsString:@"friend request"] ||
             [a11y containsString:@"message request"]) &&
            [a11y rangeOfCharacterFromSet:
                NSCharacterSet.decimalDigitCharacterSet].location
                != NSNotFound) {
          for (UIView *sub in view.subviews) {
            if (sub.hidden ||
                ![sub isKindOfClass:UILabel.class] ||
                sub.bounds.size.width > 32 ||
                sub.bounds.size.height > 32)
              continue;
            NSString *badge = [((UILabel *)sub).text
                stringByTrimmingCharactersInSet:
                    NSCharacterSet.whitespaceCharacterSet];
            if (!badge.length || badge.length > 4) continue;
            BOOL numeric = YES;
            for (NSUInteger i = 0; i < badge.length; i++) {
              unichar c = [badge characterAtIndex:i];
              if (![[NSCharacterSet decimalDigitCharacterSet]
                        characterIsMember:c] && c != '+')
                numeric = NO;
            }
            if (!numeric) continue;
            sub.hidden = YES;
            sub.tag = 0xC04E1;
            [CDSettings.shared bumpCounter:@"no-pending-count.fired"];
          }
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
      if (hideChatIcons && !view.hidden &&
          ![view.accessibilityIdentifier hasPrefix:@"cordz."]) {
        // Composer icon buttons may be plain Phoenix views, not
        // UIButtons, and carry no visible label text: match on the
        // accessibility label (gift/gif/sticker/apps), falling back
        // to a button title. Non-button matches must look like a
        // button (button trait, icon-sized) so a container whose
        // label aggregates its children is never hidden whole.
        BOOL isButton = [view isKindOfClass:UIButton.class];
        BOOL buttonLike = isButton ||
            ((view.accessibilityTraits & UIAccessibilityTraitButton) &&
             view.bounds.size.width >= 16 &&
             view.bounds.size.width <= 80 &&
             view.bounds.size.height >= 16 &&
             view.bounds.size.height <= 80);
        if (buttonLike) {
          NSString *a11y =
              view.accessibilityLabel.lowercaseString ?: @"";
          if (!a11y.length && isButton)
            a11y = [((UIButton *)view)
                        titleForState:UIControlStateNormal]
                       .lowercaseString ?: @"";
          if ([a11y containsString:@"gift"] ||
              [a11y containsString:@"gif"] ||
              [a11y containsString:@"sticker"] ||
              [a11y containsString:@"apps"]) {
            view.hidden = YES;
            view.tag = 0xC04DF;
            [CDSettings.shared bumpCounter:@"hide-chat-icons.fired"];
          }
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
// re-scans on scoped layout/appearance (beta 8: no periodic timer). Insertion is
// tagged and idempotent; the pill is only a fallback when insertion fails.
// This runs in safe mode too: the menu entry is safe mode's whole point.

static NSString *CDSettingsMissReason = @"not scanned yet";
static BOOL CDSettingsDetectedState;
static BOOL CDSettingsInsertedState;
static BOOL CDPillShownState;
static NSTimeInterval CDLastSettingsScan;
static BOOL CDSettingsScanScheduled;
static __weak UIButton *CDSettingsPillView;

static void CDSettingsEntryScan(void);
static void CDPhoenixGateScan(void);
static void CDPictureInPictureScan(void);

// Beta 8: no periodic timer. Scans run on events only: viewDidAppear,
// DidBecomeActive, menu close (CDFeaturesApply), and scoped layout for
// the settings entry. Settings scans are throttled to one per 1.5s.
static void CDScheduleSettingsScan(void) {
  if (CDMenuOpen || CDSettingsScanScheduled) return;
  NSTimeInterval elapsed =
      NSDate.date.timeIntervalSince1970 - CDLastSettingsScan;
  NSTimeInterval delay = MAX(0.35, 1.5 - elapsed);
  CDSettingsScanScheduled = YES;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                               (int64_t)(delay * NSEC_PER_SEC)),
                 dispatch_get_main_queue(), ^{
    CDSettingsScanScheduled = NO;
    CDSettingsEntryScan();
  });
}

static BOOL CDEventScanScheduled;
static void CDScheduleEventScans(void) {
  if (CDMenuOpen || CDEventScanScheduled) return;
  CDEventScanScheduled = YES;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                 dispatch_get_main_queue(), ^{
    CDEventScanScheduled = NO;
    if (CDMenuOpen) return;
    CDStage = 2;
    CDScanApply();
    CDPhoenixGateScan();
    CDPictureInPictureScan();
    if (CDInstalled) CDModsApply();
  });
}

@interface UIView (CordzSettingsScan)
- (void)cd_layoutSubviews;
@end

@implementation UIView (CordzSettingsScan)
- (void)cd_layoutSubviews {
  [self cd_layoutSubviews];
  // Scoped hard: layoutSubviews fires constantly, so only a large
  // in-window container can schedule a settings scan, and only while
  // the section is not inserted yet or Settings looks visible (last
  // scan detected it, or our section is in this window). No theme
  // walk, no mod scans from here; those are appear/active/menu-close.
  if (self.tag == 0xC04D3) {
    // Our section: if Phoenix collapsed it, repair size + inner
    // layout right away and schedule a scan to re-enforce the shift.
    static BOOL repairingSection;
    if (!repairingSection && self.window &&
        self.window.bounds.size.width >= 200 &&
        (fabs(self.bounds.size.width -
              (self.window.bounds.size.width - 32)) > 0.5 ||
         fabs(self.bounds.size.height - CDSettingsSectionHeight()) > 0.5)) {
      repairingSection = YES;
      CGRect frame = self.frame;
      frame.size = CGSizeMake(self.window.bounds.size.width - 32,
                              CDSettingsSectionHeight());
      self.frame = frame;
      CDLayoutSettingsSection(self, frame.size.width);
      repairingSection = NO;
      if (self.superview == CDShiftParent)
        CDEnforceSettingsShift(CDShiftParent, self);
      else
        CDScheduleSettingsScan();
    }
    return;
  }
  // Phoenix relaid out the container our section lives in: it may
  // have reset the shifted rows or moved Account Settings (content
  // above loading in/out). Re-glue NOW, in this layout pass, instead
  // of waiting for the throttled scan — that lag is what let the
  // section drift off Account Settings and snap back seconds later.
  // Scrolling does not lay out the content container, and enforce is
  // a no-op when everything is already in place, so this never
  // fights the scroll position.
  if (self == CDShiftParent && CDSettingsSectionView &&
      CDSettingsSectionView.superview == self) {
    static BOOL enforcingShift;
    if (!enforcingShift) {
      enforcingShift = YES;
      CDEnforceSettingsShift(self, CDSettingsSectionView);
      enforcingShift = NO;
    }
    return;
  }
  if (CDMenuOpen || !self.window) return;
  if (self.tag == 0xC04D2) return;
  CGSize size = self.bounds.size;
  CGSize windowSize = self.window.bounds.size;
  if (size.width < windowSize.width * 0.8 || size.height < 200) return;
  BOOL sectionHere = CDSettingsSectionView &&
      CDSettingsSectionView.window == self.window;
  if (CDSettingsInsertedState && !CDSettingsDetectedState && !sectionHere)
    return;
  CDScheduleSettingsScan();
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
  CDScheduleEventScans();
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

static CGFloat CDSettingsSectionHeight(void) {
  return 36 + 56 * 5 + 16; // header + 5 rows + bottom gap
}

// Explicit inner layout at a given width. No autoresizing masks
// anywhere in the section: Phoenix containers resize/reparent during
// sheet presentation and relayout, and FlexibleWidth turned that
// into a collapsed ~60pt section (beta.10 screenshot). Frames are
// set here and repaired by scan/enforce/repaint/layout.
static void CDLayoutSettingsSection(UIView *section, CGFloat width) {
  if (!section || width < 200) return;
  CGFloat rowHeight = 56;
  CGFloat headerHeight = 36;
  if (section.subviews.count < 2) return;
  UIView *header = section.subviews[0];
  UIView *card = section.subviews[1];
  header.frame = CGRectMake(2, 0, width - 2, headerHeight);
  card.frame = CGRectMake(0, headerHeight, width, rowHeight * 5);
  NSInteger index = 0;
  for (UIView *button in card.subviews) {
    button.frame = CGRectMake(0, index * rowHeight, width, rowHeight);
    for (UIView *part in button.subviews) {
      if ([part isKindOfClass:UILabel.class]) {
        part.frame = CGRectMake(54, 0, width - 54 - 36, rowHeight);
      } else if ([part isKindOfClass:UIImageView.class]) {
        BOOL chevron = part.frame.size.width <= 16 &&
            part.frame.origin.x > 44;
        part.frame = chevron
            ? CGRectMake(width - 30, (rowHeight - 16) / 2, 16, 16)
            : CGRectMake(16, (rowHeight - 24) / 2, 24, 24);
      } else {
        part.frame = CGRectMake(54, rowHeight - 0.5, width - 54 - 16, 0.5);
      }
    }
    index++;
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
  CGFloat height = CDSettingsSectionHeight();
  UIView *section = [[UIView alloc]
      initWithFrame:CGRectMake(0, 0, width, height)];
  section.tag = 0xC04D3;
  section.accessibilityIdentifier = @"cordz.settingsSection";
  section.backgroundColor = UIColor.clearColor;

  UILabel *header = [[UILabel alloc]
      initWithFrame:CGRectMake(2, 0, width - 2, headerHeight)];
  header.text = @"cordz";
  header.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
  header.textColor = [CDSettings colorFromHex:@"#f2f3f5"];
  [section addSubview:header];

  UIView *card = [[UIView alloc]
      initWithFrame:CGRectMake(0, headerHeight, width,
                               rowHeight * rows.count)];
  card.backgroundColor = [CDSettings colorFromHex:@"#2c2c32"];
  card.layer.cornerRadius = 20;
  card.clipsToBounds = YES;
  [section addSubview:card];

  NSInteger index = 0;
  for (NSArray *row in rows) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.frame = CGRectMake(0, index * rowHeight, width, rowHeight);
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
    title.userInteractionEnabled = NO;
    [button addSubview:title];
    UIImageView *chevron = [[UIImageView alloc]
        initWithImage:[UIImage systemImageNamed:@"chevron.right"]];
    chevron.tintColor = [CDSettings colorFromHex:@"#949ba4"];
    chevron.contentMode = UIViewContentModeScaleAspectFit;
    chevron.frame = CGRectMake(width - 30, (rowHeight - 16) / 2, 16, 16);
    chevron.userInteractionEnabled = NO;
    [button addSubview:chevron];
    if (index < (NSInteger)rows.count - 1) {
      UIView *separator = [[UIView alloc]
          initWithFrame:CGRectMake(54, rowHeight - 0.5, width - 54 - 16, 0.5)];
      separator.backgroundColor = [UIColor colorWithWhite:1 alpha:0.06];
      separator.userInteractionEnabled = NO;
      [button addSubview:separator];
    }
    [card addSubview:button];
    index++;
  }
  CDLayoutSettingsSection(section, width);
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
  // Prefer the scroll view's content container: it is the stable
  // content-space parent whose children are the Settings sections,
  // so the cordz section scrolls with the list and stays glued
  // above Account Settings. A deeper Phoenix group container gets
  // relaid out/recycled under us, which is how the section used to
  // wander. Only use the content container when it really is a
  // section list (>=3 children, something above the anchor that
  // must not move, content below to shift); otherwise fall back to
  // the deepest qualifying ancestor.
  UIView *fallback = nil;
  for (UIView *ancestor = anchor.superview;
       ancestor && ancestor != window; ancestor = ancestor.superview) {
    if ([ancestor isKindOfClass:UIScrollView.class]) break;
    if (ancestor.subviews.count < 3) continue;
    CGRect anchorFrame = [anchor convertRect:anchor.bounds toView:ancestor];
    BOOL below = NO, above = NO;
    for (UIView *sub in ancestor.subviews) {
      if (sub == anchor) continue;
      if (CGRectGetMaxY(sub.frame) > CGRectGetMidY(anchorFrame) + 20)
        below = YES;
      if (CGRectGetMaxY(sub.frame) <= anchorFrame.origin.y + 1)
        above = YES;
    }
    if (!below || ancestor.bounds.size.height <= 300) continue;
    if (!fallback) fallback = ancestor;
    if (above &&
        [ancestor.superview isKindOfClass:UIScrollView.class])
      return ancestor;
  }
  return fallback ?: CDScrollAncestor(anchor) ?: anchor.superview;
}

// Idempotent insertion bookkeeping. Phoenix relayouts its own views back
// to their original frames over us; the old code then re-shifted only the
// rows overlapping the section, which compressed every section below.
// Instead record each shifted subview's original Y once and enforce
// origY + sectionHeight on every scan: never accumulates, never partial,
// lower sections keep their original spacing.
// Beta 8: each shifted view carries its own original Y as an
// associated object, recorded once and never recaptured from an
// already-shifted frame. The weak registry exists only so a reinsert
// into a different parent can clear every association (the map reset).
static char CDShiftOrigYKey;
static NSHashTable<UIView *> *CDShiftedViews;
static CGFloat CDShiftInsertY;
static CGFloat CDShiftAmount;
static CGFloat CDShiftOrigContentHeight;
static CGFloat CDShiftOrigParentHeight;
static CGRect CDShiftSectionFrame;
static BOOL CDShiftSectionFrameValid;

static NSNumber *CDShiftOrigY(UIView *view) {
  return objc_getAssociatedObject(view, &CDShiftOrigYKey);
}

static void CDShiftRecordOrigY(UIView *view, CGFloat origY) {
  if (CDShiftOrigY(view)) return; // once, never recapture shifted Y
  objc_setAssociatedObject(view, &CDShiftOrigYKey, @(origY),
                           OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  if (!CDShiftedViews)
    CDShiftedViews = [NSHashTable weakObjectsHashTable];
  [CDShiftedViews addObject:view];
}

static void CDShiftResetAssociations(void) {
  for (UIView *view in CDShiftedViews.allObjects)
    objc_setAssociatedObject(view, &CDShiftOrigYKey, nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  [CDShiftedViews removeAllObjects];
}

static BOOL CDShiftAdoptedAlreadyShifted;

static void CDEnforceSettingsShift(UIView *parent, UIView *section) {
  if (!parent || !section) return;
  // Setting frames below triggers layoutSubviews on the parent,
  // which calls back here: one pass at a time, it is idempotent.
  static BOOL enforcing;
  if (enforcing) return;
  enforcing = YES;
  if (parent != CDShiftParent) {
    // Section is in this parent but our bookkeeping points elsewhere
    // (Phoenix reparented it, or Settings was rebuilt around it).
    // The old code returned here, leaving the section collapsed and
    // the rows below unshifted. Adopt this parent instead: insertY
    // is where the section sits, amount is its fixed height, and
    // whether rows below are already shifted is detected from the
    // band right under the section (a row sitting in
    // [insertY, insertY+amount) means the shift never landed).
    CDShiftParent = parent;
    CDShiftInsertY = section.frame.origin.y;
    CDShiftAmount = CDSettingsSectionHeight();
    CDShiftOrigContentHeight = 0;
    CDShiftOrigParentHeight = 0;
    CDShiftSectionFrameValid = NO;
    CDShiftAdoptedAlreadyShifted = YES;
    for (UIView *sub in parent.subviews) {
      if (sub == section || CDShiftOrigY(sub)) continue;
      if (sub.frame.origin.y >= CDShiftInsertY - 1 &&
          sub.frame.origin.y < CDShiftInsertY + CDShiftAmount - 1)
        CDShiftAdoptedAlreadyShifted = NO;
    }
  }
  if (CDShiftAmount <= 0) CDShiftAmount = CDSettingsSectionHeight();
  // Anchor glue: the section's spot is defined by Account Settings,
  // not by a Y recorded at insert time. Phoenix relayouts reset our
  // shift, and content above (profile header, banners) loading in
  // or out moves Account Settings — pinning the section to the old
  // recorded Y is exactly why it did not stay in the same spot.
  // Derive insertY from the anchor child's CURRENT position:
  //  - at origY+amount: stable, nothing to do;
  //  - at origY: Phoenix reset the shift, re-shift below;
  //  - anywhere else: Account Settings itself moved; shift every
  //    recorded original by the same delta so the whole list below
  //    follows and the section stays directly above it.
  UIView *anchorChild = CDShiftAnchorChild;
  if (anchorChild && anchorChild.superview == parent &&
      anchorChild != section) {
    NSNumber *anchorOrig = CDShiftOrigY(anchorChild);
    CGFloat anchorY = anchorChild.frame.origin.y;
    if (anchorOrig) {
      CGFloat origY = anchorOrig.doubleValue;
      CGFloat shiftedY = origY + CDShiftAmount;
      if (fabs(anchorY - shiftedY) > 0.5 &&
          fabs(anchorY - origY) > 0.5) {
        CGFloat newOrigY = anchorY < CDShiftInsertY + CDShiftAmount - 1
            ? anchorY : anchorY - CDShiftAmount;
        CGFloat delta = newOrigY - origY;
        if (fabs(delta) > 0.5) {
          for (UIView *view in CDShiftedViews.allObjects) {
            NSNumber *recorded = CDShiftOrigY(view);
            if (recorded)
              objc_setAssociatedObject(
                  view, &CDShiftOrigYKey,
                  @(recorded.doubleValue + delta),
                  OBJC_ASSOCIATION_RETAIN_NONATOMIC);
          }
          CDShiftInsertY = newOrigY;
          if (CDShiftOrigContentHeight > 0)
            CDShiftOrigContentHeight += delta;
          if (CDShiftOrigParentHeight > 0)
            CDShiftOrigParentHeight += delta;
        }
      } else {
        CDShiftInsertY = origY;
      }
    }
  }
  // Repair the section frame itself: full card width against the
  // window, fixed height, at the recorded insert Y. Phoenix
  // relayout/resize/reparent must not move or collapse it.
  if (section.window && section.window.bounds.size.width >= 200) {
    CGFloat wantWidth = section.window.bounds.size.width - 32;
    CGPoint parentOrigin =
        [parent convertPoint:CGPointZero toView:section.window];
    CGFloat wantX = section.frame.origin.x;
    if (parentOrigin.x > -50 &&
        parentOrigin.x < section.window.bounds.size.width)
      wantX = 16 - parentOrigin.x;
    CGRect want = CGRectMake(wantX, CDShiftInsertY, wantWidth,
                             CDSettingsSectionHeight());
    if (!CGRectEqualToRect(section.frame, want)) section.frame = want;
    CDLayoutSettingsSection(section, wantWidth);
    CDShiftSectionFrame = want;
    CDShiftSectionFrameValid = YES;
  } else if (CDShiftSectionFrameValid &&
             !CGRectEqualToRect(section.frame, CDShiftSectionFrame)) {
    section.frame = CDShiftSectionFrame;
    CDLayoutSettingsSection(section, CDShiftSectionFrame.size.width);
  }
  for (UIView *sub in parent.subviews) {
    if (sub == section) continue;
    NSNumber *orig = CDShiftOrigY(sub);
    if (!orig) {
      // New row Phoenix added after insertion, in original coordinates:
      // record and shift it once. Rows above the section stay untouched.
      if (sub.frame.origin.y < CDShiftInsertY - 1) continue;
      // Adopted parent whose rows were already shifted: original is
      // one section-height up, recording current Y would double-shift.
      CGFloat origY = sub.frame.origin.y;
      if (CDShiftAdoptedAlreadyShifted &&
          origY >= CDShiftInsertY + CDShiftAmount - 1)
        origY -= CDShiftAmount;
      CDShiftRecordOrigY(sub, origY);
      orig = CDShiftOrigY(sub);
    }
    CGFloat wantY = orig.doubleValue + CDShiftAmount;
    if (fabs(sub.frame.origin.y - wantY) > 0.5) {
      CGRect frame = sub.frame;
      frame.origin.y = wantY;
      sub.frame = frame;
    }
  }
  CDShiftAdoptedAlreadyShifted = NO;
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
  enforcing = NO;
}

static BOOL CDInsertSettingsSection(UIView *anchor, UIWindow *window) {
  UIView *parent = CDInsertionParent(anchor, window);
  if (!parent || parent == window) return NO;
  UIView *existing = CDSettingsSectionView;
  if (existing && existing.superview == parent) {
    // Already in place. Phoenix may have relaid out over us: re-enforce
    // the recorded shift for every row below, not just overlapping ones.
    UIView *child = anchor;
    while (child.superview && child.superview != parent)
      child = child.superview;
    if (child.superview == parent) CDShiftAnchorChild = child;
    CDEnforceSettingsShift(parent, existing);
    [parent bringSubviewToFront:existing];
    CDSettingsSectionView = existing;
    CDRepaintSettingsSection();
    return YES;
  }
  if (existing) [existing removeFromSuperview]; // stale overlay/other parent
  // 16pt side margins against the window, not the (possibly already
  // inset) parent, so the card lines up with Discord's own cards.
  CGPoint parentOrigin = [parent convertPoint:CGPointZero toView:window];
  CGFloat width = window.bounds.size.width - 32;
  // Never insert at a stale/zero width (mid-presentation or rotation):
  // the next scan inserts at the real width instead of a collapsed one.
  if (width < 200 || parent.bounds.size.height <= 0) return NO;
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
  // Reinsert into a different parent: the old associations describe a
  // different list, reset them. Same parent with associations still
  // live: rows are still shifted, so derive originals from the
  // recorded values instead of recapturing shifted frames/heights.
  BOOL sameParentShifted = (parent == CDShiftParent) &&
      CDShiftAmount > 0 && CDShiftedViews.count > 0;
  if (parent != CDShiftParent) CDShiftResetAssociations();
  NSNumber *childOrigY = CDShiftOrigY(child);
  if (sameParentShifted && childOrigY) insertY = childOrigY.doubleValue;
  if (insertY < 0) insertY = 0;
  section.frame = CGRectMake(sectionX, insertY, width,
                             CDSettingsSectionHeight());
  CDLayoutSettingsSection(section, width);
  UIScrollView *scroll = [parent isKindOfClass:UIScrollView.class]
      ? (UIScrollView *)parent : CDScrollAncestor(parent);
  CGFloat origContentHeight = scroll ? scroll.contentSize.height : 0;
  CGFloat origParentHeight = parent.frame.size.height;
  if (sameParentShifted) {
    if (origContentHeight > CDShiftAmount)
      origContentHeight -= CDShiftAmount;
    if (origParentHeight > CDShiftAmount)
      origParentHeight -= CDShiftAmount;
  }
  // Record originals before shifting anything.
  CDShiftParent = parent;
  CDShiftInsertY = insertY;
  CDShiftAmount = section.frame.size.height;
  CDShiftSectionFrame = section.frame;
  CDShiftSectionFrameValid = YES;
  CDShiftOrigContentHeight = origContentHeight;
  CDShiftOrigParentHeight = origParentHeight;
  CDShiftAnchorChild = (child.superview == parent) ? child : nil;
  [parent addSubview:section];
  CDEnforceSettingsShift(parent, section);
  [parent bringSubviewToFront:section];
  CDSettingsSectionView = section;
  CDRepaintSettingsSection();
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
  if (now - CDLastSettingsScan < 1.5) return;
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
                                 CDSettingsSectionHeight());
      CDLayoutSettingsSection(section, window.bounds.size.width - 32);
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
      // A player existing is enough: create the controller even when
      // nothing is playing yet, so inline PiP is armed before play.
      // Counter only on actual controller creation, not re-arms.
      if (layer.player &&
          AVPictureInPictureController.isPictureInPictureSupported) {
        static AVPictureInPictureController *controller;
        @try {
          if (!controller || controller.playerLayer != layer) {
            controller = [[AVPictureInPictureController alloc]
                initWithPlayerLayer:layer];
            if (controller) {
              controller.canStartPictureInPictureAutomaticallyFromInline =
                  YES;
              [CDSettings.shared bumpCounter:@"picture-in-picture.fired"];
            }
          } else if (!controller
                          .canStartPictureInPictureAutomaticallyFromInline) {
            controller.canStartPictureInPictureAutomaticallyFromInline =
                YES;
          }
        } @catch (NSException *e) {
          CDLog(e.reason ?: @"picture in picture failed");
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

// Theme setter interception, installed early (constructor) when a
// theme is active so Discord surfaces are colored themed as they are
// built — no unthemed flash, no long walk after launch. Idempotent:
// CDSwizzle no-ops on repeat. Safe mode skips it entirely.
static BOOL CDInstallThemeHooks(void) {
  return CDSwizzle(UIView.class, @selector(setBackgroundColor:),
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
}

void CDFeaturesInstallThemeEarly(void) {
  if (CDSafeMode) return;
  CDThemeRefreshState();
  if (!CDThemeActive) return;
  @try {
    CDInstallThemeHooks();
  } @catch (NSException *e) {
    CDLog([NSString stringWithFormat:@"theme early install failed: %@",
                                      e.reason]);
  }
}

// -------------------------------------------------------------------- install

void CDFeaturesInstall(void) {
  if (CDInstalled) return;
  CDInstalled = YES;
  CDStage = 1;
  if (!CDHookState) CDHookState = [NSMutableDictionary dictionary];
  // Network hooks normally installed in the constructor; this is only a
  // fallback and is a guarded no-op when they already are (or in safe
  // mode, where they stay off entirely).
  CDFeaturesInstallNetworkEarly();
  if (!CDHookState[@"network"]) CDHookState[@"network"] = @NO;
  BOOL net = [CDHookState[@"network"] boolValue];
  @try {
    BOOL shake = CDSwizzle(UIWindow.class, @selector(motionEnded:withEvent:),
                           @selector(cd_motionEnded:withEvent:));
    CDHookState[@"shake"] = @(shake);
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
    BOOL themeHooks = CDInstallThemeHooks();
    CDHookState[@"theme"] = @(themeHooks);
    CDModsInstall();
    // Hooks installed without crashing: this launch is clean, so a
    // quick force-close must not arm safe mode next time.
    [NSUserDefaults.standardUserDefaults
        setBool:NO forKey:@"cordz.launch.inProgress"];
    [NSUserDefaults.standardUserDefaults synchronize];
    CDLog([NSString stringWithFormat:@"hooks network=%d shake=%d safe=%d",
           net, shake, CDSafeMode]);
  } @catch (NSException *e) {
    CDLog([NSString stringWithFormat:@"hook install failed: %@", e.reason]);
  }
  [[NSNotificationCenter defaultCenter]
      addObserverForName:UITextViewTextDidChangeNotification object:nil
                   queue:NSOperationQueue.mainQueue
              usingBlock:^(NSNotification *note) {
    if ([note.object isKindOfClass:UITextView.class]) {
      CDUpdateCounter(note.object);
      // PreviewMessage pill + favorites bar refresh live as the
      // composer text changes (CDModsUI gates on its mods).
      if (!CDSafeMode) {
        @try {
          CDModsUIComposerChanged(((UITextView *)note.object).text ?: @"");
        } @catch (NSException *e) {
          CDLog(e.reason ?: @"composer change failed");
        }
      }
    }
  }];
  [[NSNotificationCenter defaultCenter]
      addObserverForName:UIKeyboardWillHideNotification object:nil
                   queue:NSOperationQueue.mainQueue
              usingBlock:^(__unused NSNotification *note) {
    CDCounterLabel.hidden = YES;
    if (!CDSafeMode) {
      @try { CDModsUIComposerChanged(@""); }
      @catch (NSException *e) {
        CDLog(e.reason ?: @"composer change failed");
      }
    }
  }];
  // Beta 8: no periodic timer. Foregrounding re-applies everything;
  // viewDidAppear and menu close cover the rest (see
  // CDScheduleEventScans / CDFeaturesApply).
  [[NSNotificationCenter defaultCenter]
      addObserverForName:UIApplicationDidBecomeActiveNotification
                  object:nil queue:NSOperationQueue.mainQueue
              usingBlock:^(__unused NSNotification *note) {
    CDFeaturesApply();
  }];
  CDStage = 2;
  CDFeaturesApply();
}

// Apply = theme + every scan-based feature, once. Called on menu
// close, DidBecomeActive, install, and menu toggles (theme only while
// the menu is open, so Cordz never scans/restyles itself).
void CDFeaturesApply(void) {
  if (CDInstalled) CDStage = 2;
  // While the menu is open, defer scans: CDFeaturesMenuClosed calls
  // this again. A theme change still applies live right away
  // (incremental walk), so Apply never needs an exit/relaunch.
  if (CDMenuOpen) {
    // Theme picked, or ClientTheme toggled on/off in the menu: apply
    // live. Anything else waits for menu close.
    CDThemeRefreshState();
    if (![CDThemeAppliedName isEqualToString:CDSettings.shared.themeName] ||
        CDThemeAppliedActive != CDThemeActive)
      CDThemeApplyAll();
    return;
  }
  CDThemeApplyAll();
  CDScanApply();
  CDLastSettingsScan = 0;
  CDSettingsEntryScan();
  CDPhoenixGateScan();
  CDPictureInPictureScan();
  if (CDInstalled) CDModsApply();
}

NSString *CDFeaturesDiagnostics(void) {
  NSMutableString *out = [NSMutableString string];
  [out appendFormat:@"Cordz %@\n", CDVersion];
  [out appendFormat:@"Stage: %ld  Safe mode: %@\n", (long)CDStage,
       CDSafeMode ? @"ON (hooks paused)" : @"off"];
  [out appendFormat:@"Hooks: network=%@ shake=%@ settingsScan=%@\n",
       CDHookState[@"network"] ?: @"?", CDHookState[@"shake"] ?: @"?",
       CDHookState[@"settingsScan"] ?: @"?"];
  NSDictionary *netCounters = [CDSettings.shared counters];
  [out appendFormat:@"Network: early=%@ protocol=%@ "
       @"messagePostsSeen=%@ rewrites=%@ (this launch %ld/%ld)\n",
       CDNetworkEarlyInstalled ? @"yes" : @"no",
       CDNetworkProtocolRegistered ? @"yes" : @"no",
       netCounters[@"network.messagePostsSeen"] ?: @0,
       netCounters[@"network.rewrites"] ?: @0,
       (long)CDNetworkPostsSeenSession, (long)CDNetworkRewritesSession];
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
  BOOL gatewayDataMods = NO;
  if (!CDSafeMode) {
    @try { gatewayDataMods = CDModsNeedsGatewayData(); }
    @catch (NSException *e) { gatewayDataMods = NO; }
  }
  [out appendFormat:@"Gateway data mods: %@ (uncompressed=%@ "
       @"binaryFrames=%@; toggling a data mod needs a relaunch for "
       @"the socket to drop compression)\n",
       CDSafeMode ? @"paused by safe mode"
                  : (gatewayDataMods ? @"ON" : @"off"),
       netCounters[@"gateway.uncompressed"] ?: @0,
       netCounters[@"gateway.binaryFrames"] ?: @0];
  [out appendFormat:@"Settings entry last state: %@\n",
       CDSettingsMissReason ?: @"unknown"];
  [out appendFormat:@"Mods: %lu working, %lu partial, %lu coming (of %lu)\n",
       (unsigned long)[CDData implementedCount],
       (unsigned long)[CDData partialCount],
       (unsigned long)[CDData comingCount],
       (unsigned long)[CDData allMods].count];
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
