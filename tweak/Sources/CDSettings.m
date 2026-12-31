#import "CDSettings.h"
#if CORDZ_HAS_RUST
#import "CDCore.h"
#endif

NSString *const CDVersion = @"1.0.0-beta.12";

@implementation CDSettings

+ (instancetype)shared {
  static CDSettings *instance;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ instance = [CDSettings new]; });
  return instance;
}

+ (NSDictionary<NSString *, NSArray<NSDictionary *> *> *)changelog {
  return @{
    @"1.0.0-beta.12" : @[
      @{@"icon" : @"puzzlepiece.extension.fill",
        @"title" : @"Plugins, themes, settings like astral",
        @"description" : @"Cordz now works the way astral does: plugins start and stop right away, themes apply live everywhere, and the cordz section stays put in Settings. Built clean-room, astral credited in the README."},
      @{@"icon" : @"paintpalette.fill",
        @"title" : @"Customize and import themes",
        @"description" : @"Design > Customize theme: pick an accent color and the whole theme follows it. Import Theme reads a .css, .json or .toml theme file from Files and applies it right away."},
      @{@"icon" : @"gearshape.fill",
        @"title" : @"Rust core",
        @"description" : @"Cordz core logic (themes, plugin lifecycle, catalog) now runs in Rust, with the menu and Discord hooks as the shell around it. Same look, steadier underneath."},
    ],
    @"1.0.0-beta.11" : @[
      @{@"icon" : @"gearshape.fill",
        @"title" : @"Settings section fixed",
        @"description" : @"The cordz section in Discord Settings could collapse into just icons over Account Settings. It now stays a full card with all five rows, and everything below it sits where it should."},
      @{@"icon" : @"puzzlepiece.extension.fill",
        @"title" : @"Plugins actually run",
        @"description" : @"Closing Discord quickly could trip safe mode and pause every plugin next launch. That is fixed, commands register at launch, and turning on a data plugin now tells you to relaunch once."},
    ],
    @"1.0.0-beta.10" : @[
      @{@"icon" : @"puzzlepiece.extension.fill",
        @"title" : @"Way more plugins work",
        @"description" : @"64 working, 44 partial, 1 coming. Coming Soon plugins got real paths: typing pill, who reacted, blocked messages hidden, spoilers revealed, call timer, split large messages, and more."},
      @{@"icon" : @"command",
        @"title" : @"New commands",
        @"description" : @"Send /pin, /reviews, /savevoice, /search, /status, /readall, /favmedia and more. Turn the plugin on first, then type the command in chat."},
      @{@"icon" : @"bolt.fill",
        @"title" : @"Data mods need one relaunch",
        @"description" : @"Plugins that read Discord data (typing, reactions, message log, presence) need Discord relaunched once after you turn them on, so Cordz can read the live feed."},
    ],
    @"1.0.0-beta.9" : @[
      @{@"icon" : @"gearshape.fill",
        @"title" : @"Opens inside Settings",
        @"description" : @"Cordz pages now open inside Discord Settings like normal pages. Back or swipe back and you are right back on the full Settings list."},
      @{@"icon" : @"puzzlepiece.extension.fill",
        @"title" : @"Installed plugins, right there",
        @"description" : @"The Plugins page now lists what you have installed at the top: imported plugins and built-in mods you turned on, with their toggles. No more digging."},
      @{@"icon" : @"paintpalette.fill",
        @"title" : @"Themes apply instantly",
        @"description" : @"Pick a theme and it applies right away, everywhere, including the cordz section in Settings. No exiting Discord. It also loads faster when you open the app."},
      @{@"icon" : @"bolt.fill",
        @"title" : @"Pages open fast",
        @"description" : @"Cordz pages used to build twice and freeze on long lists. Now they open right away and fill in as you scroll. Search is smoother too."},
    ],
    @"1.0.0-beta.8" : @[
      @{@"icon" : @"bolt.fill",
        @"title" : @"Faster, plugins actually fire",
        @"description" : @"Network hooks now install at launch, before Discord connects, so send mods like ClearURLs, TextReplace and SilentMessageToggle see your real messages. The constant background scanning is gone; Cordz only works when screens change."},
      @{@"icon" : @"checkmark.seal.fill",
        @"title" : @"Honest mod labels",
        @"description" : @"109 mods rechecked: 16 working, 35 partial, 58 coming. Cards that cannot work on Discord's current UI say Coming instead of pretending."},
      @{@"icon" : @"gearshape.fill",
        @"title" : @"Settings fixed",
        @"description" : @"The cordz section in Discord Settings no longer shifts rows further every time it redraws, and Diagnostics now counts message posts seen and rewrites."},
    ],
    @"1.0.0-beta.7" : @[
      @{@"icon" : @"paintpalette.fill",
        @"title" : @"New grey menu",
        @"description" : @"The whole menu now matches the trimmed grey mockup: lowercase cordz, plugins, design, marketplace and updates in Settings, grey cards and switches, and a cordz page with Restart, Updates and What's New up top."},
      @{@"icon" : @"storefront.fill",
        @"title" : @"Marketplace",
        @"description" : @"Browse the built-in catalog in a two-column grid. Get enables a built-in mod or applies a theme; Coming packs stay honestly labeled. Nothing downloads."},
      @{@"icon" : @"arrow.triangle.2.circlepath",
        @"title" : @"Backup and reload",
        @"description" : @"Export and import your Cordz settings as a file, reload enabled plugins without restarting, and check plugin permissions and diagnostics from the cordz page."},
    ],
    @"1.0.0-beta.6" : @[
      @{@"icon" : @"paintpalette.fill",
        @"title" : @"More BetterDiscord themes",
        @"description" : @"10 more BetterDiscord palettes in Design, 27 themes total: SoftX, Frosted Glass, Fluent, Translucence, MinimalCord, Cyberpunk 2077, Wildberry, Discord Dark, Noctis Viola and system24. Palette ports, credited in Design."},
      @{@"icon" : @"puzzlepiece.extension.fill",
        @"title" : @"More BetterDiscord plugins",
        @"description" : @"14 new mods, 109 total: UncompressedImages, GoogleSearchReplace, HideChatIcons, BetterNsfwTag, EditChannels, EditRoles and HideEmbedLink work now; GameActivityToggle, ReadAllNotificationsButton, OnlineFriendCount, ServerCounter, ChannelTabs, FavoriteMedia and TopRoleEverywhere are honestly marked Coming."},
    ],
    @"1.0.0-beta.5" : @[
      @{@"icon" : @"paintpalette.fill",
        @"title" : @"BetterDiscord themes",
        @"description" : @"12 BetterDiscord palettes in Design: ClearVision, Dark Matter, Discord+, AMOLED-Cord, Midnight, Tokyo Night, MaterialDiscord, Synthesis, Nord, Gruvbox Sharp, Catppuccin Mocha and Rose Pine. Palette ports, credited in Design."},
      @{@"icon" : @"puzzlepiece.extension.fill",
        @"title" : @"BetterDiscord plugins",
        @"description" : @"14 new mods from the BetterDiscord catalog: BetterFormattingRedux, HideDisabledEmojis, WriteUppercase, ChatFilter and BetterChatNames work now; SplitLargeMessages, QuickMention, MoreRoleColors, RoleMembers, StaffTag, ShowBadgesInChat, CustomStatusPresets, PersonalPins and ServerHider are honestly marked Coming."},
    ],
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
  [[self defaults] synchronize];
}
- (BOOL)boolForKey:(NSString *)key {
  return [[self defaults] boolForKey:key];
}
- (void)setBool:(BOOL)value forKey:(NSString *)key {
  [[self defaults] setBool:value forKey:key];
  // Toggles must survive a force-close / install-over right after
  // flipping them; defaults otherwise flush on their own schedule.
  [[self defaults] synchronize];
}

// Theme rows: name, accent, background, card, credit. BetterDiscord
// themes below are palette ports only (original Cordz implementation,
// no CSS or assets copied); credit names the BetterDiscord author.
+ (NSArray<NSArray<NSString *> *> *)themes {
  static NSArray<NSArray<NSString *> *> *themes;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    themes = @[
    @[ @"Discord", @"#5865f2", @"#1a1a1e", @"#2c2c32",
       @"Discord default" ],
    @[ @"Cordz Pink", @"#ff6fb5", @"#0b0b10", @"#17161a", @"Cordz" ],
    @[ @"Discord Blurple", @"#5865f2", @"#0e0f16", @"#171923", @"Cordz" ],
    @[ @"Mint", @"#3ddc97", @"#08110d", @"#101a14", @"Cordz" ],
    @[ @"Sunset", @"#ff9f5a", @"#140c08", @"#20140d", @"Cordz" ],
    @[ @"Mono", @"#e8e8ec", @"#0a0a0a", @"#161616", @"Cordz" ],
    @[ @"ClearVision", @"#2780e6", @"#0a0f1a", @"#111a29",
       @"BetterDiscord theme by ClearVision Team" ],
    @[ @"Dark Matter", @"#25ace8", @"#161921", @"#101218",
       @"BetterDiscord theme by Tropical" ],
    @[ @"Discord+", @"#c13a8a", @"#1d0f1a", @"#2a1624",
       @"BetterDiscord theme by PlusInsta" ],
    @[ @"AMOLED-Cord", @"#5865f2", @"#000000", @"#050505",
       @"BetterDiscord theme by LuckFire" ],
    @[ @"Midnight", @"#52c9e0", @"#16181d", @"#1c1f26",
       @"BetterDiscord midnight by refact0r" ],
    @[ @"Tokyo Night", @"#7aa2f7", @"#1a1b26", @"#24283b",
       @"BetterDiscord theme by Ashtrath" ],
    @[ @"MaterialDiscord", @"#557be2", @"#151619", @"#1f2023",
       @"BetterDiscord theme by CapnKitten" ],
    @[ @"Synthesis", @"#ce3ffb", @"#140624", @"#241040",
       @"BetterDiscord synthwave theme by Saltssaumure" ],
    @[ @"Nord", @"#88c0d0", @"#2e3440", @"#3b4252",
       @"BetterDiscord theme by Daggy1234" ],
    @[ @"Gruvbox Sharp", @"#83a598", @"#32302f", @"#3c3836",
       @"BetterDiscord theme by passthehat" ],
    @[ @"Catppuccin Mocha", @"#cba6f7", @"#1e1e2e", @"#313244",
       @"midnight flavor by refact0r" ],
    @[ @"Rose Pine", @"#c4a7e7", @"#191724", @"#1f1d2e",
       @"midnight flavor by refact0r" ],
    @[ @"SoftX", @"#00e7a9", @"#171423", @"#211c33",
       @"BetterDiscord theme by Gibbu" ],
    @[ @"Frosted Glass", @"#ff339f", @"#171226", @"#211a36",
       @"BetterDiscord theme by Gibbu" ],
    @[ @"Fluent", @"#62cdfe", @"#202020", @"#2c2c2c",
       @"BetterDiscord theme by Gibbu" ],
    @[ @"Translucence", @"#cb7cf3", @"#14101f", @"#241e33",
       @"BetterDiscord theme by CapnKitten" ],
    @[ @"MinimalCord", @"#16bcf9", @"#1e1f22", @"#2b2d31",
       @"BetterDiscord theme by Gibbu" ],
    @[ @"Cyberpunk 2077", @"#ff003c", @"#170005", @"#170d16",
       @"BetterDiscord theme by bielak" ],
    @[ @"Wildberry", @"#e84a8a", @"#22142e", @"#2e1b3e",
       @"BetterDiscord theme by Daggy1234" ],
    @[ @"Discord Dark", @"#58a6ff", @"#0d1117", @"#161b22",
       @"BetterDiscord theme by SyndiShanX" ],
    @[ @"Noctis Viola", @"#df769b", @"#30243d", @"#362f3d",
       @"BetterDiscord theme by Goslopo" ],
    @[ @"system24", @"#5865f2", @"#171717", @"#222222",
       @"BetterDiscord theme by refact0r" ],
    ];
  });
  return themes;
}

- (NSString *)themeName {
  NSString *name = [self stringForKey:@"cordz.design.theme"];
  return name.length ? name : @"Cordz Pink";
}
- (void)setThemeName:(NSString *)themeName {
  [self setString:themeName forKey:@"cordz.design.theme"];
}

- (NSArray<NSString *> *)currentTheme {
  // Custom theme (Customize / Import Theme): accent/bg/card the user
  // picked, stored under cordz.design.custom*. Palette derivation
  // (Rust core) turns them into the full theme, astral-style: a small
  // set of source colors, surfaces derived.
  if ([self.themeName isEqualToString:@"Custom"]) {
    NSString *accent = [self stringForKey:@"cordz.design.customAccent"];
    NSString *bg = [self stringForKey:@"cordz.design.customBg"];
    NSString *card = [self stringForKey:@"cordz.design.customCard"];
    return @[ @"Custom", accent.length ? accent : @"#ff6fb5",
              bg.length ? bg : @"#0b0b10", card.length ? card : @"#17161a",
              @"Your theme" ];
  }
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
  NSArray<NSString *> *theme = [self currentTheme];
  if (theme.count > 3) return [CDSettings colorFromHex:theme[3]];
  return [UIColor colorWithWhite:1 alpha:0.06];
}

static UIColor *CDBlend(UIColor *a, UIColor *b, CGFloat t) {
  CGFloat ar, ag, ab, aa, br, bg, bb, ba;
  if (![a getRed:&ar green:&ag blue:&ab alpha:&aa] ||
      ![b getRed:&br green:&bg blue:&bb alpha:&ba])
    return a;
  return [UIColor colorWithRed:ar + (br - ar) * t
                         green:ag + (bg - ag) * t
                          blue:ab + (bb - ab) * t
                         alpha:1];
}

- (BOOL)themeActive {
  return [self modEnabled:@"client-theme"] &&
      ![self.themeName isEqualToString:@"Discord"];
}

- (NSDictionary<NSString *, UIColor *> *)themePalette {
  // Cached per theme name: palette building blended colors on every
  // call, and menu rows ask for palette colors constantly.
  static NSDictionary<NSString *, UIColor *> *cachedPalette;
  static NSString *cachedName;
  NSString *cacheKey = [self.themeName isEqualToString:@"Custom"]
      ? [NSString stringWithFormat:@"Custom:%@:%@:%@",
            [self stringForKey:@"cordz.design.customAccent"],
            [self stringForKey:@"cordz.design.customBg"],
            [self stringForKey:@"cordz.design.customCard"]]
      : self.themeName;
  if (cachedPalette && [cachedName isEqualToString:cacheKey])
    return cachedPalette;
  UIColor *accent = self.accentColor;
  UIColor *bg = self.backgroundColor;
  UIColor *card = self.cardColor;
#if CORDZ_HAS_RUST
  // Palette resolution lives in the Rust core (rust/cordz-core);
  // derivation is identical to the ObjC fallback below.
  NSArray<NSString *> *row = [self currentTheme];
  CDPalette palette;
  if (row.count > 3 &&
      cordz_theme_palette(row[1].UTF8String, row[2].UTF8String,
                          row[3].UTF8String, &palette)) {
    UIColor *(^fromARGB)(uint32_t) = ^UIColor *(uint32_t v) {
      return [UIColor colorWithRed:((v >> 16) & 0xff) / 255.0
                             green:((v >> 8) & 0xff) / 255.0
                              blue:(v & 0xff) / 255.0
                             alpha:((v >> 24) & 0xff) / 255.0];
    };
    cachedPalette = @{@"accent" : fromARGB(palette.accent),
                      @"bg" : fromARGB(palette.bg),
                      @"card" : fromARGB(palette.card),
                      @"elevated" : fromARGB(palette.elevated),
                      @"text" : fromARGB(palette.text),
                      @"muted" : fromARGB(palette.muted)};
    cachedName = [cacheKey copy];
    return cachedPalette;
  }
#endif
  // Elevated sits above card, tinted toward the accent; text/muted stay
  // readable on every shipped palette (all are dark themes).
  UIColor *elevated = CDBlend(CDBlend(card, UIColor.whiteColor, 0.10),
                              accent, 0.10);
  UIColor *text = CDBlend([CDSettings colorFromHex:@"#f2f3f5"], accent, 0.06);
  UIColor *muted = CDBlend([CDSettings colorFromHex:@"#b5bac1"], accent, 0.10);
  cachedPalette = @{@"accent" : accent, @"bg" : bg, @"card" : card,
                    @"elevated" : elevated, @"text" : text,
                    @"muted" : muted};
  cachedName = [cacheKey copy];
  return cachedPalette;
}

+ (UIColor *)colorFromHex:(NSString *)hex {
  // Beta 9: cached; this ran an NSScanner parse for every row color.
  static NSMutableDictionary<NSString *, UIColor *> *cache;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
  UIColor *cached = cache[hex];
  if (cached) return cached;
  NSString *clean = [hex stringByReplacingOccurrencesOfString:@"#"
                                                    withString:@""];
  unsigned int value = 0;
  [[NSScanner scannerWithString:clean] scanHexInt:&value];
  UIColor *color = [UIColor colorWithRed:((value >> 16) & 0xff) / 255.0
                                   green:((value >> 8) & 0xff) / 255.0
                                    blue:(value & 0xff) / 255.0
                                   alpha:1];
  cache[hex] = color;
  return color;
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
  // Object = the tapped row inside Discord Settings, so Cordz opens
  // its page inside that Settings sheet, not a separate one.
  [[NSNotificationCenter defaultCenter]
      postNotificationName:@"cordz.openMenu" object:sender
                  userInfo:@{@"page" : sender.accessibilityIdentifier ?: @""}];
}

- (void)resetAll {
  for (NSString *key in [[self defaults] dictionaryRepresentation].allKeys)
    if ([key hasPrefix:@"cordz."]) [[self defaults] removeObjectForKey:key];
}

@end
