#import "CDSettings.h"

NSString *const CDVersion = @"1.0.0-beta.4";

@implementation CDSettings

+ (instancetype)shared {
  static CDSettings *instance;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ instance = [CDSettings new]; });
  return instance;
}

+ (NSDictionary<NSString *, NSArray<NSDictionary *> *> *)changelog {
  return @{
    @"1.0.0-beta.4" : @[
      @{@"icon" : @"hammer.fill",
        @"title" : @"Staff DevTools",
        @"description" : @"New Developer toggle on the Cordz page: unlocks Discord's internal staff tools by marking your account as staff on this device only. Relaunch Discord after toggling; Diagnostics counts each mark."},
    ],
    @"1.0.0-beta.3" : @[
      @{@"icon" : @"gearshape.fill",
        @"title" : @"Cordz in Discord Settings",
        @"description" : @"The Cordz category now sits inside Discord Settings, above Account Settings: Cordz, Plugins, Design and Updates. Shake still opens Cordz anywhere, and the pill is only a fallback."},
      @{@"icon" : @"stethoscope",
        @"title" : @"Settings entry diagnostics",
        @"description" : @"Diagnostics now shows whether Settings was detected, the section inserted, or the pill shown, with the last state named, so a screenshot pinpoints any miss."},
    ],
    @"1.0.0-beta.2" : @[
      @{@"icon" : @"switch.2",
        @"title" : @"All Tier 1 mods",
        @"description" : @"All 55 Tier 1 mods now have real apply paths, plus 25 new Tier 2 mods: MessageLogger, SilentTyping, CustomRPC, SpotifyControls, NoTrack, ImageZoom and more. VolumeBooster stays marked Coming: iOS caps app volume."},
      @{@"icon" : @"shippingbox.fill",
        @"title" : @"Astral plugins, wider support",
        @"description" : @"The astral.* shim now covers settings, i18n, Discord data, gateway events, commands, files, secrets, cache and more. Partial APIs are named in Diagnostics, never silent."},
      @{@"icon" : @"shield.fill",
        @"title" : @"Staged and safe",
        @"description" : @"Every mod still defaults OFF, safe mode still arms first, and hook groups stay isolated with Diagnostics counters."},
    ],
    @"1.0.0-beta.1" : @[
      @{@"icon" : @"puzzlepiece.extension.fill",
        @"title" : @"Cordz is here",
        @"description" : @"A clean-built Discord mod menu in Settings: Cordz, Plugins, Design and Updates, just like the mockup. Shake your phone any time to open it."},
      @{@"icon" : @"switch.2",
        @"title" : @"Tier 1 mods",
        @"description" : @"The first batch of Vencord-inspired mods as plugin cards. Ones with a real apply path work now; the rest are honestly marked Coming in a later beta."},
      @{@"icon" : @"paintpalette.fill",
        @"title" : @"Design",
        @"description" : @"Themes including Cordz Pink, plus Icons, Emoji and Fonts sections that grow in later betas."},
      @{@"icon" : @"shippingbox.fill",
        @"title" : @"Astral plugin support",
        @"description" : @"Import astral plugins from Files. Cordz shows their permissions first, runs them sandboxed, and names any unsupported API in Diagnostics."},
      @{@"icon" : @"shield.fill",
        @"title" : @"Safe mode",
        @"description" : @"If Discord crashes during launch, Cordz pauses its hooks next launch and only the menu loads, so you can always get back in."},
    ],
  };
}

+ (NSString *)versionLabel {
  return [CDVersion stringByReplacingOccurrencesOfString:@"-beta."
                                               withString:@" beta "];
}

- (NSUserDefaults *)defaults { return NSUserDefaults.standardUserDefaults; }

- (BOOL)modEnabled:(NSString *)modID {
  return [self boolForKey:[@"cordz.mod." stringByAppendingString:modID]];
}
- (void)setModEnabled:(BOOL)value forID:(NSString *)modID {
  [self setBool:value forKey:[@"cordz.mod." stringByAppendingString:modID]];
}
- (NSString *)stringForKey:(NSString *)key {
  NSString *value = [[self defaults] stringForKey:key];
  return value ?: @"";
}
- (void)setString:(NSString *)value forKey:(NSString *)key {
  [[self defaults] setObject:value ?: @"" forKey:key];
}
- (BOOL)boolForKey:(NSString *)key {
  return [[self defaults] boolForKey:key];
}
- (void)setBool:(BOOL)value forKey:(NSString *)key {
  [[self defaults] setBool:value forKey:key];
}

+ (NSArray<NSArray<NSString *> *> *)themes {
  return @[
    @[ @"Cordz Pink", @"#ff6fb5", @"#0b0b10" ],
    @[ @"Discord Blurple", @"#5865f2", @"#0e0f16" ],
    @[ @"Midnight", @"#8ab4ff", @"#07090f" ],
    @[ @"Mint", @"#3ddc97", @"#08110d" ],
    @[ @"Sunset", @"#ff9f5a", @"#140c08" ],
    @[ @"Mono", @"#e8e8ec", @"#0a0a0a" ],
  ];
}

- (NSString *)themeName {
  NSString *name = [self stringForKey:@"cordz.design.theme"];
  return name.length ? name : @"Cordz Pink";
}
- (void)setThemeName:(NSString *)themeName {
  [self setString:themeName forKey:@"cordz.design.theme"];
}

- (NSArray<NSString *> *)currentTheme {
  for (NSArray<NSString *> *theme in [CDSettings themes])
    if ([theme[0] isEqualToString:self.themeName]) return theme;
  return [CDSettings themes][0];
}
- (UIColor *)accentColor {
  return [CDSettings colorFromHex:[self currentTheme][1]];
}
- (UIColor *)backgroundColor {
  return [CDSettings colorFromHex:[self currentTheme][2]];
}
- (UIColor *)cardColor {
  return [UIColor colorWithWhite:1 alpha:0.06];
}

+ (UIColor *)colorFromHex:(NSString *)hex {
  NSString *clean = [hex stringByReplacingOccurrencesOfString:@"#"
                                                    withString:@""];
  unsigned int value = 0;
  [[NSScanner scannerWithString:clean] scanHexInt:&value];
  return [UIColor colorWithRed:((value >> 16) & 0xff) / 255.0
                         green:((value >> 8) & 0xff) / 255.0
                          blue:(value & 0xff) / 255.0
                         alpha:1];
}

- (void)bumpCounter:(NSString *)name {
  NSString *key = [@"cordz.diag." stringByAppendingString:name];
  NSInteger value = [[self defaults] integerForKey:key];
  [[self defaults] setInteger:value + 1 forKey:key];
}
- (NSDictionary<NSString *, NSNumber *> *)counters {
  NSMutableDictionary *result = [NSMutableDictionary dictionary];
  NSDictionary *all = [[self defaults] dictionaryRepresentation];
  for (NSString *key in all) {
    if ([key hasPrefix:@"cordz.diag."])
      result[[key substringFromIndex:11]] = all[key];
  }
  return result;
}
- (void)resetCounters {
  for (NSString *key in [[self defaults] dictionaryRepresentation].allKeys)
    if ([key hasPrefix:@"cordz.diag."])
      [[self defaults] removeObjectForKey:key];
}

+ (void)cdOpenMenu { [self cdOpenMenuPage:nil]; }

+ (void)cdOpenMenuPage:(NSString *)page {
  [[NSNotificationCenter defaultCenter]
      postNotificationName:@"cordz.openMenu" object:nil
                  userInfo:page ? @{@"page" : page} : nil];
}

+ (void)cdOpenMenuPageButton:(UIButton *)sender {
  [self cdOpenMenuPage:sender.accessibilityIdentifier];
}

- (void)resetAll {
  for (NSString *key in [[self defaults] dictionaryRepresentation].allKeys)
    if ([key hasPrefix:@"cordz."]) [[self defaults] removeObjectForKey:key];
}

@end
