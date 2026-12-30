#import "CDMenu.h"
#import "CDAstral.h"
#import "CDData.h"
#import "CDFeatures.h"
#import "CDMods.h"
#import "CDSettings.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

// Menu built to the approved mockup: Discord Settings sheet, Cordz category
// rows Cordz / Plugins / Design / Updates above Discord's Account Settings
// rows, plugin cards with authors, toggles and version chips, Design chips
// Themes / Icons / Emoji / Fonts with Apply / Applied. SF Symbols only.

@interface CDTextEditorViewController : UIViewController
@property (nonatomic, copy) NSString *storageKey;
@property (nonatomic, copy) NSString *hint;
@end

@implementation CDTextEditorViewController {
  UITextView *_textView;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = CDSettings.shared.backgroundColor;
  UILabel *hint = [UILabel new];
  hint.text = self.hint;
  hint.font = [UIFont systemFontOfSize:13];
  hint.textColor = [UIColor colorWithWhite:1 alpha:0.6];
  hint.numberOfLines = 0;
  hint.translatesAutoresizingMaskIntoConstraints = NO;
  _textView = [UITextView new];
  _textView.text = [CDSettings.shared stringForKey:self.storageKey];
  _textView.font = [UIFont monospacedSystemFontOfSize:14
                                               weight:UIFontWeightRegular];
  _textView.textColor = UIColor.whiteColor;
  _textView.backgroundColor = CDSettings.shared.cardColor;
  _textView.layer.cornerRadius = 14;
  _textView.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:hint];
  [self.view addSubview:_textView];
  [NSLayoutConstraint activateConstraints:@[
    [hint.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:16],
    [hint.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:20],
    [hint.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-20],
    [_textView.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:12],
    [_textView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:20],
    [_textView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-20],
    [_textView.heightAnchor constraintEqualToConstant:260],
  ]];
  self.navigationController.navigationBarHidden = NO;
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
      initWithTitle:@"Save" style:UIBarButtonItemStyleDone
             target:self action:@selector(save)];
}
- (void)save {
  [CDSettings.shared setString:_textView.text forKey:self.storageKey];
  CDShowToast(@"Saved");
  [self.navigationController popViewControllerAnimated:YES];
}
@end

@interface CDMenuViewController () <UIDocumentPickerDelegate, UISearchBarDelegate>
@property (nonatomic, copy) NSString *page;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIStackView *stack;
@property (nonatomic, copy) NSString *query;
@property (nonatomic, copy) NSString *designChip;
@end

@implementation CDMenuViewController

- (instancetype)initWithPage:(NSString *)page {
  self = [super init];
  if (self) {
    _page = page ?: @"home";
    _query = @"";
    _designChip = @"Themes";
  }
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = CDSettings.shared.backgroundColor;
  self.scrollView = [UIScrollView new];
  self.scrollView.translatesAutoresizingMaskIntoConstraints = NO;
  self.stack = [UIStackView new];
  self.stack.axis = UILayoutConstraintAxisVertical;
  self.stack.spacing = 12;
  self.stack.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:self.scrollView];
  [self.scrollView addSubview:self.stack];
  [NSLayoutConstraint activateConstraints:@[
    [self.scrollView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
    [self.scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    [self.scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
    [self.scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
    [self.stack.topAnchor constraintEqualToAnchor:self.scrollView.topAnchor constant:16],
    [self.stack.bottomAnchor constraintEqualToAnchor:self.scrollView.bottomAnchor constant:-32],
    [self.stack.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
    [self.stack.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],
  ]];
  [self rebuild];
}

- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  self.navigationController.navigationBarHidden = YES;
  [self rebuild];
}

// ------------------------------------------------------------- view helpers

- (UILabel *)label:(NSString *)text size:(CGFloat)size
            weight:(UIFontWeight)weight alpha:(CGFloat)alpha {
  UILabel *label = [UILabel new];
  label.text = text;
  label.font = [UIFont systemFontOfSize:size weight:weight];
  label.textColor = [UIColor colorWithWhite:1 alpha:alpha];
  label.numberOfLines = 0;
  return label;
}

- (UIView *)card {
  UIView *card = [UIView new];
  card.backgroundColor = CDSettings.shared.cardColor;
  card.layer.cornerRadius = 18;
  return card;
}

- (UIStackView *)cardStack:(UIView *)card {
  UIStackView *inner = [UIStackView new];
  inner.axis = UILayoutConstraintAxisVertical;
  inner.spacing = 8;
  inner.translatesAutoresizingMaskIntoConstraints = NO;
  [card addSubview:inner];
  [NSLayoutConstraint activateConstraints:@[
    [inner.topAnchor constraintEqualToAnchor:card.topAnchor constant:14],
    [inner.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-14],
    [inner.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
    [inner.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
  ]];
  return inner;
}

- (UIButton *)rowButton:(NSString *)title icon:(NSString *)icon
               subtitle:(NSString *)subtitle action:(SEL)action
                    tag:(NSInteger)tag {
  UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
  button.tag = tag;
  button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
  NSString *text = subtitle.length
      ? [NSString stringWithFormat:@"%@\n%@", title, subtitle] : title;
  [button setTitle:text forState:UIControlStateNormal];
  [button setImage:[UIImage systemImageNamed:icon]
          forState:UIControlStateNormal];
  button.tintColor = CDSettings.shared.accentColor;
  [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
  button.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
  button.titleLabel.numberOfLines = 0;
  [button addTarget:self action:action
      forControlEvents:UIControlEventTouchUpInside];
  return button;
}

- (UISearchBar *)searchBar:(NSString *)placeholder {
  UISearchBar *bar = [[UISearchBar alloc] init];
  bar.placeholder = placeholder;
  bar.delegate = self;
  bar.searchBarStyle = UISearchBarStyleMinimal;
  bar.tintColor = CDSettings.shared.accentColor;
  bar.searchTextField.textColor = UIColor.whiteColor;
  bar.text = self.query;
  return bar;
}

- (void)searchBar:(UISearchBar *)searchBar
    textDidChange:(NSString *)searchText {
  self.query = searchText ?: @"";
  [self rebuildKeepingSearch:searchBar];
}

- (void)rebuildKeepingSearch:(UISearchBar *)bar {
  // Rebuild filtered cards, then restore the search text and keyboard so
  // typing does not dismiss the search bar on every character.
  [self rebuild];
  for (UIView *view in self.stack.arrangedSubviews) {
    if ([view isKindOfClass:UISearchBar.class]) {
      UISearchBar *next = (UISearchBar *)view;
      next.text = self.query;
      dispatch_async(dispatch_get_main_queue(), ^{
        [next becomeFirstResponder];
      });
    }
  }
}

- (void)header:(NSString *)title subtitle:(NSString *)subtitle {
  UIStackView *row = [UIStackView new];
  row.axis = UILayoutConstraintAxisHorizontal;
  row.alignment = UIStackViewAlignmentCenter;
  row.spacing = 12;
  if (![self.page isEqualToString:@"home"]) {
    UIButton *back = [UIButton buttonWithType:UIButtonTypeSystem];
    [back setImage:[UIImage systemImageNamed:@"chevron.left"]
          forState:UIControlStateNormal];
    back.tintColor = UIColor.whiteColor;
    [back addTarget:self action:@selector(goBack)
        forControlEvents:UIControlEventTouchUpInside];
    [row addArrangedSubview:back];
  }
  UIStackView *titles = [UIStackView new];
  titles.axis = UILayoutConstraintAxisVertical;
  titles.spacing = 2;
  [titles addArrangedSubview:[self label:title size:28
                                  weight:UIFontWeightBold alpha:1]];
  if (subtitle.length)
    [titles addArrangedSubview:[self label:subtitle size:13
                                    weight:UIFontWeightRegular alpha:0.6]];
  [row addArrangedSubview:titles];
  UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
  [close setImage:[UIImage systemImageNamed:@"xmark.circle.fill"]
         forState:UIControlStateNormal];
  close.tintColor = [UIColor colorWithWhite:1 alpha:0.5];
  [close addTarget:self action:@selector(cdCloseMenu)
      forControlEvents:UIControlEventTouchUpInside];
  [row addArrangedSubview:close];
  [self.stack addArrangedSubview:row];
}

- (void)goBack {
  [self.navigationController popViewControllerAnimated:YES];
}

- (void)openPage:(UIButton *)sender {
  NSArray *pages = @[ @"cordz", @"plugins", @"design", @"updates" ];
  NSString *page = pages[sender.tag];
  CDMenuViewController *next = [[CDMenuViewController alloc] initWithPage:page];
  [self.navigationController pushViewController:next animated:YES];
}

// -------------------------------------------------------------------- pages

- (void)rebuild {
  for (UIView *view in [self.stack.arrangedSubviews copy]) {
    [self.stack removeArrangedSubview:view];
    [view removeFromSuperview];
  }
  if ([self.page isEqualToString:@"plugins"]) [self buildPlugins];
  else if ([self.page isEqualToString:@"design"]) [self buildDesign];
  else if ([self.page isEqualToString:@"updates"]) [self buildUpdates];
  else if ([self.page isEqualToString:@"cordz"]) [self buildCordz];
  else [self buildHome];
}

- (void)buildHome {
  [self header:@"Settings" subtitle:@"Cordz lives at the top, like the mockup"];
  [self.stack addArrangedSubview:[self searchBar:@"Search"]];
  [self.stack addArrangedSubview:
      [self label:@"CORDZ" size:12 weight:UIFontWeightBold alpha:0.5]];
  UIView *card = [self card];
  UIStackView *inner = [self cardStack:card];
  NSArray *rows = @[
    @[ @"Cordz", @"puzzlepiece.extension.fill",
       @"Safe mode, diagnostics, import plugins, about" ],
    @[ @"Plugins", @"switch.2",
       [NSString stringWithFormat:@"%lu mods, %lu working",
           (unsigned long)[CDData allMods].count,
           (unsigned long)[CDData implementedCount]] ],
    @[ @"Design", @"paintpalette.fill", @"Themes, icons, emoji, fonts" ],
    @[ @"Updates", @"arrow.down.circle.fill",
       [NSString stringWithFormat:@"Cordz %@", [CDSettings versionLabel]] ],
  ];
  NSInteger tag = 0;
  for (NSArray *row in rows) {
    [inner addArrangedSubview:[self rowButton:row[0] icon:row[1]
                                     subtitle:row[2]
                                       action:@selector(openPage:)
                                          tag:tag++]];
  }
  [self.stack addArrangedSubview:card];
  [self.stack addArrangedSubview:
      [self label:@"ACCOUNT SETTINGS" size:12 weight:UIFontWeightBold alpha:0.5]];
  UIView *discordCard = [self card];
  UIStackView *discordInner = [self cardStack:discordCard];
  for (NSString *name in @[ @"Account", @"Content & Social",
                            @"Data & Privacy", @"Family Center", @"Devices" ]) {
    [discordInner addArrangedSubview:
        [self label:name size:16 weight:UIFontWeightMedium alpha:0.75]];
  }
  [discordInner addArrangedSubview:
      [self label:@"Discord's own rows. Cordz does not replace them; "
                  @"close this sheet to use them."
             size:12 weight:UIFontWeightRegular alpha:0.45]];
  [self.stack addArrangedSubview:discordCard];
  [self.stack addArrangedSubview:
      [self label:@"Tip: shake your phone anywhere in Discord to open Cordz."
             size:12 weight:UIFontWeightRegular alpha:0.45]];
}

- (UIView *)pluginCard:(NSDictionary *)mod {
  UIView *card = [self card];
  UIStackView *inner = [self cardStack:card];
  UIStackView *top = [UIStackView new];
  top.axis = UILayoutConstraintAxisHorizontal;
  top.spacing = 12;
  top.alignment = UIStackViewAlignmentCenter;
  UIImageView *icon = [[UIImageView alloc]
      initWithImage:[UIImage systemImageNamed:mod[@"icon"]]];
  icon.tintColor = CDSettings.shared.accentColor;
  icon.contentMode = UIViewContentModeScaleAspectFit;
  [icon.widthAnchor constraintEqualToConstant:34].active = YES;
  [icon.heightAnchor constraintEqualToConstant:34].active = YES;
  [top addArrangedSubview:icon];
  UIStackView *titles = [UIStackView new];
  titles.axis = UILayoutConstraintAxisVertical;
  titles.spacing = 2;
  [titles addArrangedSubview:[self label:mod[@"name"] size:17
                                  weight:UIFontWeightBold alpha:1]];
  [titles addArrangedSubview:
      [self label:[NSString stringWithFormat:@"by %@  ·  v%@",
                      mod[@"author"], mod[@"version"]]
             size:12 weight:UIFontWeightRegular alpha:0.55]];
  [top addArrangedSubview:titles];
  BOOL implemented = [mod[@"status"] isEqualToString:@"implemented"];
  if ([mod[@"gear"] length]) {
    UIButton *gear = [UIButton buttonWithType:UIButtonTypeSystem];
    [gear setImage:[UIImage systemImageNamed:@"gearshape.fill"]
          forState:UIControlStateNormal];
    gear.tintColor = [UIColor colorWithWhite:1 alpha:0.6];
    gear.accessibilityIdentifier = mod[@"id"];
    [gear addTarget:self action:@selector(openGear:)
        forControlEvents:UIControlEventTouchUpInside];
    [top addArrangedSubview:gear];
  }
  UISwitch *toggle = [UISwitch new];
  toggle.onTintColor = CDSettings.shared.accentColor;
  toggle.on = implemented && [CDSettings.shared modEnabled:mod[@"id"]];
  toggle.enabled = implemented;
  toggle.accessibilityIdentifier = mod[@"id"];
  [toggle addTarget:self action:@selector(toggleMod:)
      forControlEvents:UIControlEventValueChanged];
  [top addArrangedSubview:toggle];
  [inner addArrangedSubview:top];
  [inner addArrangedSubview:[self label:mod[@"description"] size:14
                                  weight:UIFontWeightRegular alpha:0.75]];
  if (!implemented) {
    [inner addArrangedSubview:
        [self label:@"Coming in a later beta" size:12
               weight:UIFontWeightBold alpha:0.5]];
  }
  return card;
}

- (void)toggleMod:(UISwitch *)sender {
  [CDSettings.shared setModEnabled:sender.on forID:sender.accessibilityIdentifier];
  CDModsOnToggle(sender.accessibilityIdentifier, sender.on);
  CDFeaturesApply();
}

- (void)openGear:(UIButton *)sender {
  NSDictionary *mod = [CDData modWithID:sender.accessibilityIdentifier];
  NSString *modID = mod[@"id"];
  NSString *viewer = CDModsGearText(modID);
  if (viewer && ![modID isEqualToString:@"pin-dms"]) {
    CDTextEditorViewController *editor = [CDTextEditorViewController new];
    editor.title = mod[@"name"];
    editor.hint = viewer;
    editor.storageKey = [NSString stringWithFormat:@"cordz.viewer.%@", modID];
    [self.navigationController pushViewController:editor animated:YES];
    return;
  }
  if ([modID isEqualToString:@"text-replace"] ||
      [modID isEqualToString:@"custom-commands"] ||
      [modID isEqualToString:@"loading-quotes"] ||
      [modID isEqualToString:@"translate"] ||
      [modID isEqualToString:@"favorite-emoji-first"] ||
      [modID isEqualToString:@"pin-dms"] ||
      [modID isEqualToString:@"expression-manager"] ||
      [modID isEqualToString:@"custom-rpc"] ||
      [modID isEqualToString:@"music-rich-presence"] ||
      [modID isEqualToString:@"edit-users"]) {
    CDTextEditorViewController *editor = [CDTextEditorViewController new];
    editor.title = mod[@"name"];
    editor.hint = mod[@"gear"];
    editor.storageKey = [NSString stringWithFormat:@"cordz.mod.%@.rules", modID];
    [self.navigationController pushViewController:editor animated:YES];
    return;
  }
  if ([modID isEqualToString:@"silent-message-toggle"]) {
    NSString *key = @"cordz.mod.silent-message-toggle.always";
    BOOL always = [CDSettings.shared boolForKey:key];
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"SilentMessageToggle"
                         message:@"Always send silent, or only when you "
                                 @"type @silent yourself?"
                  preferredStyle:UIAlertControllerStyleActionSheet];
    [alert addAction:[UIAlertAction
        actionWithTitle:always ? @"Always silent (on)" : @"Always silent"
                  style:UIAlertActionStyleDefault
                handler:^(__unused UIAlertAction *a) {
      [CDSettings.shared setBool:YES forKey:key];
    }]];
    [alert addAction:[UIAlertAction
        actionWithTitle:@"Only with @silent" style:UIAlertActionStyleDefault
                handler:^(__unused UIAlertAction *a) {
      [CDSettings.shared setBool:NO forKey:key];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
    return;
  }
  if ([modID isEqualToString:@"client-theme"]) {
    CDMenuViewController *design =
        [[CDMenuViewController alloc] initWithPage:@"design"];
    [self.navigationController pushViewController:design animated:YES];
  }
}

- (void)buildPlugins {
  [self header:@"Plugins"
      subtitle:[NSString stringWithFormat:
          @"%lu mods (%lu working), plus imported astral plugins",
          (unsigned long)[CDData allMods].count,
          (unsigned long)[CDData implementedCount]]];
  [self.stack addArrangedSubview:[self searchBar:@"Search plugins"]];
  UIButton *importButton = [UIButton buttonWithType:UIButtonTypeSystem];
  [importButton setTitle:@"Import astral plugin" forState:UIControlStateNormal];
  [importButton setImage:[UIImage systemImageNamed:@"square.and.arrow.down"]
                forState:UIControlStateNormal];
  importButton.tintColor = CDSettings.shared.accentColor;
  [importButton setTitleColor:UIColor.whiteColor
                     forState:UIControlStateNormal];
  importButton.titleLabel.font =
      [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
  [importButton addTarget:self action:@selector(importPlugin)
          forControlEvents:UIControlEventTouchUpInside];
  [self.stack addArrangedSubview:importButton];

  NSArray<CDAstralPlugin *> *imported = [CDAstral shared].plugins;
  if (imported.count) {
    [self.stack addArrangedSubview:
        [self label:@"IMPORTED ASTRAL PLUGINS" size:12
               weight:UIFontWeightBold alpha:0.5]];
    for (CDAstralPlugin *plugin in imported)
      [self.stack addArrangedSubview:[self astralCard:plugin]];
  }
  NSString *query = self.query.lowercaseString;
  for (NSInteger tier = 1; tier <= 2; tier++) {
    NSArray *mods = tier == 1 ? [CDData tierOneMods] : [CDData tierTwoMods];
    [self.stack addArrangedSubview:
        [self label:[NSString stringWithFormat:@"TIER %ld MODS (%lu/%lu)",
                        (long)tier,
                        (unsigned long)[CDData implementedCountForTier:tier],
                        (unsigned long)mods.count]
               size:12 weight:UIFontWeightBold alpha:0.5]];
    for (NSDictionary *mod in mods) {
      if (query.length &&
          ![((NSString *)mod[@"name"]).lowercaseString containsString:query] &&
          ![((NSString *)mod[@"description"]).lowercaseString
              containsString:query])
        continue;
      [self.stack addArrangedSubview:[self pluginCard:mod]];
    }
  }
}

- (UIView *)astralCard:(CDAstralPlugin *)plugin {
  UIView *card = [self card];
  UIStackView *inner = [self cardStack:card];
  UIStackView *top = [UIStackView new];
  top.axis = UILayoutConstraintAxisHorizontal;
  top.spacing = 12;
  top.alignment = UIStackViewAlignmentCenter;
  UIImageView *icon = [[UIImageView alloc]
      initWithImage:[UIImage systemImageNamed:@"shippingbox.fill"]];
  icon.tintColor = CDSettings.shared.accentColor;
  [icon.widthAnchor constraintEqualToConstant:34].active = YES;
  [icon.heightAnchor constraintEqualToConstant:34].active = YES;
  [top addArrangedSubview:icon];
  UIStackView *titles = [UIStackView new];
  titles.axis = UILayoutConstraintAxisVertical;
  titles.spacing = 2;
  [titles addArrangedSubview:[self label:plugin.name size:17
                                  weight:UIFontWeightBold alpha:1]];
  NSString *authors = plugin.authors.count
      ? [plugin.authors componentsJoinedByString:@", "] : @"unknown author";
  [titles addArrangedSubview:
      [self label:[NSString stringWithFormat:@"by %@  ·  v%@",
                      authors, plugin.version]
             size:12 weight:UIFontWeightRegular alpha:0.55]];
  [top addArrangedSubview:titles];
  UISwitch *toggle = [UISwitch new];
  toggle.onTintColor = CDSettings.shared.accentColor;
  toggle.on = plugin.enabled;
  toggle.accessibilityIdentifier = plugin.pluginID;
  [toggle addTarget:self action:@selector(toggleAstral:)
      forControlEvents:UIControlEventValueChanged];
  [top addArrangedSubview:toggle];
  [inner addArrangedSubview:top];
  if (plugin.pluginDescription.length)
    [inner addArrangedSubview:[self label:plugin.pluginDescription size:14
                                    weight:UIFontWeightRegular alpha:0.75]];
  [inner addArrangedSubview:
      [self label:[NSString stringWithFormat:@"Permissions: %@",
                      plugin.permissions.count
                          ? [plugin.permissions componentsJoinedByString:@", "]
                          : @"none declared"]
             size:12 weight:UIFontWeightRegular alpha:0.5]];
  UIButton *remove = [UIButton buttonWithType:UIButtonTypeSystem];
  [remove setTitle:@"Delete plugin" forState:UIControlStateNormal];
  [remove setTitleColor:UIColor.systemRedColor forState:UIControlStateNormal];
  remove.accessibilityIdentifier = plugin.pluginID;
  [remove addTarget:self action:@selector(deleteAstral:)
      forControlEvents:UIControlEventTouchUpInside];
  [inner addArrangedSubview:remove];
  return card;
}

- (CDAstralPlugin *)astralPluginWithID:(NSString *)pluginID {
  for (CDAstralPlugin *plugin in [CDAstral shared].plugins)
    if ([plugin.pluginID isEqualToString:pluginID]) return plugin;
  return nil;
}

- (void)toggleAstral:(UISwitch *)sender {
  CDAstralPlugin *plugin = [self astralPluginWithID:sender.accessibilityIdentifier];
  if (!plugin) return;
  if (sender.on) {
    [self showPermissionSheet:plugin completion:^(BOOL granted) {
      if (granted) {
        [[CDAstral shared] setPlugin:plugin enabled:YES];
        if (!plugin.enabled) CDShowToast(@"Plugin could not start. See Diagnostics.");
      }
      [self rebuild];
    }];
  } else {
    [[CDAstral shared] setPlugin:plugin enabled:NO];
    [self rebuild];
  }
}

- (void)deleteAstral:(UIButton *)sender {
  CDAstralPlugin *plugin = [self astralPluginWithID:sender.accessibilityIdentifier];
  if (!plugin) return;
  [[CDAstral shared] deletePlugin:plugin];
  CDShowToast(@"Plugin deleted");
  [self rebuild];
}

- (void)showPermissionSheet:(CDAstralPlugin *)plugin
                 completion:(void (^)(BOOL))completion {
  NSMutableString *message = [NSMutableString stringWithFormat:
      @"%@ v%@ wants:\n", plugin.name, plugin.version];
  if (plugin.permissions.count)
    for (NSString *permission in plugin.permissions)
      [message appendFormat:@"\n- %@", permission];
  else
    [message appendString:@"\nNo permissions declared."];
  if (plugin.networkHosts.count)
    [message appendFormat:@"\n\nNetwork hosts: %@",
        [plugin.networkHosts componentsJoinedByString:@", "]];
  [message appendString:@"\n\nIt runs sandboxed in Cordz. Unsupported APIs "
                        @"are named in Diagnostics."];
  UIAlertController *alert = [UIAlertController
      alertControllerWithTitle:@"Enable plugin?" message:message
                preferredStyle:UIAlertControllerStyleAlert];
  [alert addAction:[UIAlertAction actionWithTitle:@"Enable"
                                            style:UIAlertActionStyleDefault
                                          handler:^(__unused UIAlertAction *a) {
    completion(YES);
  }]];
  [alert addAction:[UIAlertAction actionWithTitle:@"Cancel"
                                            style:UIAlertActionStyleCancel
                                          handler:^(__unused UIAlertAction *a) {
    completion(NO);
  }]];
  [self presentViewController:alert animated:YES completion:nil];
}

- (void)importPlugin {
  // Explicit types plus a data fallback so plugin zips/folders are never
  // grayed out in the picker.
  NSArray<UTType *> *types = @[ UTTypeZIP, UTTypeFolder, UTTypeData ];
  UIDocumentPickerViewController *picker =
      [[UIDocumentPickerViewController alloc]
          initForOpeningContentTypes:types asCopy:YES];
  picker.delegate = self;
  picker.allowsMultipleSelection = NO;
  [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
  NSURL *url = urls.firstObject;
  if (!url) return;
  CDShowToast(@"Importing plugin...");
  [[CDAstral shared] importFromURL:url
      completion:^(CDAstralPlugin *plugin, NSString *errorMessage) {
    if (!plugin) {
      UIAlertController *alert = [UIAlertController
          alertControllerWithTitle:@"Import failed"
                           message:errorMessage ?: @"Unknown error."
                    preferredStyle:UIAlertControllerStyleAlert];
      [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                                                style:UIAlertActionStyleDefault
                                              handler:nil]];
      [self presentViewController:alert animated:YES completion:nil];
      return;
    }
    [self showPermissionSheet:plugin completion:^(BOOL granted) {
      if (granted) {
        [[CDAstral shared] setPlugin:plugin enabled:YES];
        CDShowToast(plugin.enabled ? @"Plugin enabled"
                                   : @"Plugin could not start. See Diagnostics.");
      } else {
        CDShowToast(@"Plugin imported, left disabled");
      }
      [self rebuild];
    }];
  }];
}

- (void)buildDesign {
  [self header:@"Design" subtitle:@"Themes, icons, emoji and fonts"];
  [self.stack addArrangedSubview:[self searchBar:@"Search design"]];
  UIStackView *chips = [UIStackView new];
  chips.axis = UILayoutConstraintAxisHorizontal;
  chips.spacing = 8;
  chips.distribution = UIStackViewDistributionFillEqually;
  for (NSString *chip in @[ @"Themes", @"Icons", @"Emoji", @"Fonts" ]) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:chip forState:UIControlStateNormal];
    BOOL active = [chip isEqualToString:self.designChip];
    button.backgroundColor = active ? CDSettings.shared.accentColor
                                    : CDSettings.shared.cardColor;
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.layer.cornerRadius = 16;
    button.titleLabel.font =
        [UIFont systemFontOfSize:14 weight:UIFontWeightBold];
    button.accessibilityIdentifier = chip;
    [button addTarget:self action:@selector(pickChip:)
        forControlEvents:UIControlEventTouchUpInside];
    [chips addArrangedSubview:button];
  }
  [self.stack addArrangedSubview:chips];

  if ([self.designChip isEqualToString:@"Themes"]) {
    for (NSArray<NSString *> *theme in [CDSettings themes]) {
      UIView *card = [self card];
      UIStackView *inner = [self cardStack:card];
      UIStackView *row = [UIStackView new];
      row.axis = UILayoutConstraintAxisHorizontal;
      row.spacing = 12;
      row.alignment = UIStackViewAlignmentCenter;
      UIView *swatch = [UIView new];
      swatch.backgroundColor = [CDSettings colorFromHex:theme[1]];
      swatch.layer.cornerRadius = 12;
      [swatch.widthAnchor constraintEqualToConstant:40].active = YES;
      [swatch.heightAnchor constraintEqualToConstant:40].active = YES;
      [row addArrangedSubview:swatch];
      UIStackView *themeTexts = [UIStackView new];
      themeTexts.axis = UILayoutConstraintAxisVertical;
      themeTexts.spacing = 2;
      [themeTexts addArrangedSubview:[self label:theme[0] size:17
                                          weight:UIFontWeightBold alpha:1]];
      if (theme.count > 4)
        [themeTexts addArrangedSubview:[self label:theme[4] size:12
                                            weight:UIFontWeightRegular
                                             alpha:0.5]];
      [row addArrangedSubview:themeTexts];
      BOOL applied = [CDSettings.shared.themeName isEqualToString:theme[0]];
      UIButton *apply = [UIButton buttonWithType:UIButtonTypeSystem];
      [apply setTitle:applied ? @"Applied" : @"Apply"
             forState:UIControlStateNormal];
      apply.backgroundColor = applied ? [UIColor colorWithWhite:1 alpha:0.14]
                                      : CDSettings.shared.accentColor;
      [apply setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
      apply.layer.cornerRadius = 16;
      apply.titleLabel.font =
          [UIFont systemFontOfSize:14 weight:UIFontWeightBold];
      apply.accessibilityIdentifier = theme[0];
      apply.enabled = !applied;
      [apply addTarget:self action:@selector(applyTheme:)
          forControlEvents:UIControlEventTouchUpInside];
      [row addArrangedSubview:apply];
      [inner addArrangedSubview:row];
      [self.stack addArrangedSubview:card];
    }
    [self.stack addArrangedSubview:
        [self label:@"Themes recolour Cordz right away and tint Discord "
                    @"surfaces where the ClientTheme mod can reach them."
               size:12 weight:UIFontWeightRegular alpha:0.45]];
  } else {
    UIView *card = [self card];
    UIStackView *inner = [self cardStack:card];
    [inner addArrangedSubview:
        [self label:[NSString stringWithFormat:@"%@ packs", self.designChip]
               size:17 weight:UIFontWeightBold alpha:1]];
    [inner addArrangedSubview:
        [self label:@"Coming in a later beta. Imported astral packs will "
                    @"land here with Apply / Applied, like themes."
               size:14 weight:UIFontWeightRegular alpha:0.7]];
    [self.stack addArrangedSubview:card];
  }
}

- (void)pickChip:(UIButton *)sender {
  self.designChip = sender.accessibilityIdentifier;
  [self rebuild];
}

- (void)applyTheme:(UIButton *)sender {
  CDSettings.shared.themeName = sender.accessibilityIdentifier;
  [CDSettings.shared setModEnabled:YES forID:@"client-theme"];
  CDFeaturesApply();
  self.view.backgroundColor = CDSettings.shared.backgroundColor;
  [self rebuild];
}

- (void)buildUpdates {
  [self header:@"Updates" subtitle:@"Cordz versions and What's New"];
  UIView *card = [self card];
  UIStackView *inner = [self cardStack:card];
  [inner addArrangedSubview:
      [self label:[NSString stringWithFormat:@"Cordz %@",
                      [CDSettings versionLabel]]
             size:20 weight:UIFontWeightBold alpha:1]];
  [inner addArrangedSubview:
      [self label:@"Beta builds ship through CircleCI artifacts and ESign. "
                  @"There is no in-app updater yet, so a new beta means a "
                  @"fresh build and install over this one."
             size:14 weight:UIFontWeightRegular alpha:0.7]];
  UIButton *whatsNew = [UIButton buttonWithType:UIButtonTypeSystem];
  [whatsNew setTitle:@"What's New" forState:UIControlStateNormal];
  [whatsNew setImage:[UIImage systemImageNamed:@"sparkles"]
            forState:UIControlStateNormal];
  whatsNew.tintColor = CDSettings.shared.accentColor;
  [whatsNew setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
  whatsNew.titleLabel.font =
      [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
  [whatsNew addTarget:self action:@selector(replayWhatsNew)
      forControlEvents:UIControlEventTouchUpInside];
  [inner addArrangedSubview:whatsNew];
  [self.stack addArrangedSubview:card];
}

- (void)replayWhatsNew {
  [CDMenuViewController presentWhatsNewFrom:self];
}

- (void)buildCordz {
  [self header:@"Cordz" subtitle:@"Safe mode, diagnostics and about"];
  UIView *card = [self card];
  UIStackView *inner = [self cardStack:card];
  [inner addArrangedSubview:
      [self label:CDFeaturesSafeMode()
                      ? @"Safe mode is ON this launch. Hooks are paused; "
                        @"only this menu loaded. Restart Discord to retry."
                      : @"Safe mode is armed. If Discord crashes during "
                        @"launch, hooks pause next launch automatically."
             size:14 weight:UIFontWeightRegular alpha:0.8]];
  UISwitch *force = [UISwitch new];
  force.on = [CDSettings.shared boolForKey:@"cordz.safeMode.force"];
  force.onTintColor = CDSettings.shared.accentColor;
  [force addTarget:self action:@selector(toggleForceSafeMode:)
      forControlEvents:UIControlEventValueChanged];
  UIStackView *forceRow = [UIStackView new];
  forceRow.axis = UILayoutConstraintAxisHorizontal;
  forceRow.spacing = 12;
  [forceRow addArrangedSubview:[self label:@"Force safe mode next launch"
                                      size:15 weight:UIFontWeightSemibold
                                     alpha:1]];
  [forceRow addArrangedSubview:force];
  [inner addArrangedSubview:forceRow];
  UIButton *importButton = [UIButton buttonWithType:UIButtonTypeSystem];
  [importButton setTitle:@"Import astral plugin" forState:UIControlStateNormal];
  [importButton setImage:[UIImage systemImageNamed:@"square.and.arrow.down"]
                forState:UIControlStateNormal];
  importButton.tintColor = CDSettings.shared.accentColor;
  [importButton setTitleColor:UIColor.whiteColor
                     forState:UIControlStateNormal];
  importButton.titleLabel.font =
      [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
  [importButton addTarget:self action:@selector(importPlugin)
          forControlEvents:UIControlEventTouchUpInside];
  [inner addArrangedSubview:importButton];
  [self.stack addArrangedSubview:card];

  [self.stack addArrangedSubview:
      [self label:@"DEVELOPER" size:12 weight:UIFontWeightBold alpha:0.5]];
  UIView *devCard = [self card];
  UIStackView *devInner = [self cardStack:devCard];
  UIStackView *staffRow = [UIStackView new];
  staffRow.axis = UILayoutConstraintAxisHorizontal;
  staffRow.spacing = 12;
  staffRow.alignment = UIStackViewAlignmentCenter;
  UIStackView *staffTexts = [UIStackView new];
  staffTexts.axis = UILayoutConstraintAxisVertical;
  staffTexts.spacing = 3;
  [staffTexts addArrangedSubview:
      [self label:@"Staff DevTools" size:15
           weight:UIFontWeightSemibold alpha:1]];
  [staffTexts addArrangedSubview:
      [self label:@"Unlocks Discord's internal staff tools. Marks your "
                  @"account as staff on this device only; relaunch "
                  @"Discord after toggling."
             size:13 weight:UIFontWeightRegular alpha:0.7]];
  [staffRow addArrangedSubview:staffTexts];
  UISwitch *staff = [UISwitch new];
  staff.on = [CDSettings.shared boolForKey:@"cordz.dev.staffDevTools"];
  staff.onTintColor = CDSettings.shared.accentColor;
  [staff addTarget:self action:@selector(toggleStaffDevTools:)
      forControlEvents:UIControlEventValueChanged];
  [staffRow addArrangedSubview:staff];
  [devInner addArrangedSubview:staffRow];
  [self.stack addArrangedSubview:devCard];

  [self.stack addArrangedSubview:
      [self label:@"DIAGNOSTICS" size:12 weight:UIFontWeightBold alpha:0.5]];
  UIView *diagCard = [self card];
  UIStackView *diagInner = [self cardStack:diagCard];
  NSString *diagnostics = [NSString stringWithFormat:@"%@\n%@",
      CDFeaturesDiagnostics(), [[CDAstral shared] diagnostics]];
  UILabel *diagLabel = [self label:diagnostics size:12
                            weight:UIFontWeightRegular alpha:0.8];
  diagLabel.font = [UIFont monospacedSystemFontOfSize:12
                                               weight:UIFontWeightRegular];
  [diagInner addArrangedSubview:diagLabel];
  UIButton *copy = [UIButton buttonWithType:UIButtonTypeSystem];
  [copy setTitle:@"Copy diagnostics" forState:UIControlStateNormal];
  [copy setImage:[UIImage systemImageNamed:@"doc.on.doc"]
        forState:UIControlStateNormal];
  copy.tintColor = CDSettings.shared.accentColor;
  [copy setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
  copy.accessibilityIdentifier = diagnostics;
  [copy addTarget:self action:@selector(copyDiagnostics:)
      forControlEvents:UIControlEventTouchUpInside];
  [diagInner addArrangedSubview:copy];
  [self.stack addArrangedSubview:diagCard];

  UIView *aboutCard = [self card];
  UIStackView *aboutInner = [self cardStack:aboutCard];
  [aboutInner addArrangedSubview:
      [self label:@"About" size:17 weight:UIFontWeightBold alpha:1]];
  [aboutInner addArrangedSubview:
      [self label:[NSString stringWithFormat:
          @"Cordz %@ by Dieu. Clean-built: no astral or Vencord code. "
          @"Mod ideas inspired by Vencord's plugin catalog; astral plugin "
          @"compatibility is a clean-room shim on Pluto (MIT).",
          [CDSettings versionLabel]]
             size:13 weight:UIFontWeightRegular alpha:0.7]];
  UIButton *reset = [UIButton buttonWithType:UIButtonTypeSystem];
  [reset setTitle:@"Reset Cordz settings" forState:UIControlStateNormal];
  [reset setTitleColor:UIColor.systemRedColor forState:UIControlStateNormal];
  [reset addTarget:self action:@selector(resetSettings)
      forControlEvents:UIControlEventTouchUpInside];
  [aboutInner addArrangedSubview:reset];
  [self.stack addArrangedSubview:aboutCard];
}

- (void)toggleStaffDevTools:(UISwitch *)sender {
  [CDSettings.shared setBool:sender.on forKey:@"cordz.dev.staffDevTools"];
  CDShowToast(sender.on
      ? @"Staff DevTools on. Relaunch Discord to apply."
      : @"Staff DevTools off. Relaunch Discord to restore.");
}

- (void)toggleForceSafeMode:(UISwitch *)sender {
  [CDSettings.shared setBool:sender.on forKey:@"cordz.safeMode.force"];
}

- (void)copyDiagnostics:(UIButton *)sender {
  UIPasteboard.generalPasteboard.string = sender.accessibilityIdentifier;
  CDShowToast(@"Diagnostics copied");
}

- (void)resetSettings {
  [CDSettings.shared resetAll];
  CDShowToast(@"Cordz settings reset");
  [self rebuild];
}

// ---------------------------------------------------------------- What's New

+ (void)presentWhatsNewIfNeededFrom:(UIViewController *)presenter {
  NSString *seen = [CDSettings.shared stringForKey:@"cordz.whatsNew.seen"];
  if ([seen isEqualToString:CDVersion]) return;
  [self presentWhatsNewFrom:presenter];
}

+ (void)presentWhatsNewFrom:(UIViewController *)presenter {
  NSArray *items = [CDSettings changelog][CDVersion];
  if (!items.count || !presenter) return;
  // Grey polish style, matching Dieu's mockup 1-1: gradient sheet, grabber,
  // centered title, card rows with grey icon tiles, light Continue button.
  UIViewController *sheet = [UIViewController new];
  sheet.view.backgroundColor =
      [UIColor colorWithRed:0x15 / 255.0 green:0x15 / 255.0
                       blue:0x17 / 255.0 alpha:1];
  sheet.view.layer.cornerRadius = 26;
  sheet.view.layer.maskedCorners =
      kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
  sheet.view.clipsToBounds = YES;
  CAGradientLayer *gradient = [CAGradientLayer layer];
  gradient.colors = @[
    (id)[UIColor colorWithRed:0x20 / 255.0 green:0x20 / 255.0
                          blue:0x23 / 255.0 alpha:1].CGColor,
    (id)[UIColor colorWithRed:0x15 / 255.0 green:0x15 / 255.0
                          blue:0x17 / 255.0 alpha:1].CGColor,
    (id)[UIColor colorWithRed:0x15 / 255.0 green:0x15 / 255.0
                          blue:0x17 / 255.0 alpha:1].CGColor,
  ];
  gradient.locations = @[ @0, @0.45, @1 ];
  gradient.frame = sheet.view.bounds;
  gradient.autoresizingMask =
      kCALayerWidthSizable | kCALayerHeightSizable;
  [sheet.view.layer insertSublayer:gradient atIndex:0];
  UIView *hairline = [UIView new];
  hairline.backgroundColor =
      [UIColor colorWithRed:0x47 / 255.0 green:0x47 / 255.0
                       blue:0x4c / 255.0 alpha:1];
  hairline.translatesAutoresizingMaskIntoConstraints = NO;
  [sheet.view addSubview:hairline];
  [NSLayoutConstraint activateConstraints:@[
    [hairline.topAnchor constraintEqualToAnchor:sheet.view.topAnchor],
    [hairline.leadingAnchor constraintEqualToAnchor:sheet.view.leadingAnchor],
    [hairline.trailingAnchor constraintEqualToAnchor:sheet.view.trailingAnchor],
    [hairline.heightAnchor constraintEqualToConstant:1],
  ]];

  UIStackView *stack = [UIStackView new];
  stack.axis = UILayoutConstraintAxisVertical;
  stack.spacing = 8;
  stack.translatesAutoresizingMaskIntoConstraints = NO;
  [sheet.view addSubview:stack];
  [NSLayoutConstraint activateConstraints:@[
    [stack.topAnchor
        constraintEqualToAnchor:sheet.view.safeAreaLayoutGuide.topAnchor
                       constant:12],
    [stack.leadingAnchor constraintEqualToAnchor:sheet.view.leadingAnchor
                                        constant:20],
    [stack.trailingAnchor constraintEqualToAnchor:sheet.view.trailingAnchor
                                         constant:-20],
    [stack.bottomAnchor
        constraintLessThanOrEqualToAnchor:sheet.view.safeAreaLayoutGuide
                                              .bottomAnchor
                                 constant:-20],
  ]];

  UIView *grabberWrap = [UIView new];
  UIView *grabber = [UIView new];
  grabber.backgroundColor = [UIColor colorWithWhite:1 alpha:0.30];
  grabber.layer.cornerRadius = 2.5;
  grabber.translatesAutoresizingMaskIntoConstraints = NO;
  [grabberWrap addSubview:grabber];
  [NSLayoutConstraint activateConstraints:@[
    [grabber.widthAnchor constraintEqualToConstant:36],
    [grabber.heightAnchor constraintEqualToConstant:5],
    [grabber.centerXAnchor constraintEqualToAnchor:grabberWrap.centerXAnchor],
    [grabber.topAnchor constraintEqualToAnchor:grabberWrap.topAnchor],
    [grabber.bottomAnchor constraintEqualToAnchor:grabberWrap.bottomAnchor],
  ]];
  [stack addArrangedSubview:grabberWrap];
  [stack setCustomSpacing:20 afterView:grabberWrap];

  UILabel *title = [UILabel new];
  title.text = [NSString stringWithFormat:@"What's New in Cordz %@",
                   [CDSettings versionLabel]];
  title.font = [UIFont systemFontOfSize:28 weight:UIFontWeightBold];
  title.textColor = UIColor.whiteColor;
  title.textAlignment = NSTextAlignmentCenter;
  title.numberOfLines = 0;
  [stack addArrangedSubview:title];
  [stack setCustomSpacing:20 afterView:title];

  for (NSDictionary *item in items) {
    UIView *card = [UIView new];
    card.backgroundColor =
        [UIColor colorWithRed:0x22 / 255.0 green:0x22 / 255.0
                         blue:0x25 / 255.0 alpha:1];
    card.layer.cornerRadius = 16;
    card.layer.borderWidth = 1;
    card.layer.borderColor =
        [UIColor colorWithRed:0x32 / 255.0 green:0x32 / 255.0
                         blue:0x36 / 255.0 alpha:1].CGColor;
    UIStackView *row = [UIStackView new];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.spacing = 12;
    row.alignment = UIStackViewAlignmentTop;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:row];
    [NSLayoutConstraint activateConstraints:@[
      [row.topAnchor constraintEqualToAnchor:card.topAnchor constant:14],
      [row.bottomAnchor constraintEqualToAnchor:card.bottomAnchor
                                       constant:-14],
      [row.leadingAnchor constraintEqualToAnchor:card.leadingAnchor
                                        constant:14],
      [row.trailingAnchor constraintEqualToAnchor:card.trailingAnchor
                                         constant:-14],
    ]];
    UIView *tile = [UIView new];
    tile.backgroundColor =
        [UIColor colorWithRed:0x38 / 255.0 green:0x38 / 255.0
                         blue:0x3d / 255.0 alpha:1];
    tile.layer.cornerRadius = 12;
    [tile.widthAnchor constraintEqualToConstant:40].active = YES;
    [tile.heightAnchor constraintEqualToConstant:40].active = YES;
    UIImageSymbolConfiguration *symbolConfig = [UIImageSymbolConfiguration
        configurationWithPointSize:22 weight:UIImageSymbolWeightSemibold];
    UIImageView *icon = [[UIImageView alloc]
        initWithImage:[UIImage systemImageNamed:item[@"icon"]
                              withConfiguration:symbolConfig]];
    icon.tintColor =
        [UIColor colorWithRed:0xf4 / 255.0 green:0xf4 / 255.0
                         blue:0xf5 / 255.0 alpha:1];
    icon.contentMode = UIViewContentModeScaleAspectFit;
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    [tile addSubview:icon];
    [NSLayoutConstraint activateConstraints:@[
      [icon.centerXAnchor constraintEqualToAnchor:tile.centerXAnchor],
      [icon.centerYAnchor constraintEqualToAnchor:tile.centerYAnchor],
      [icon.widthAnchor constraintLessThanOrEqualToConstant:26],
      [icon.heightAnchor constraintLessThanOrEqualToConstant:26],
    ]];
    [row addArrangedSubview:tile];
    UIStackView *texts = [UIStackView new];
    texts.axis = UILayoutConstraintAxisVertical;
    texts.spacing = 3;
    UILabel *itemTitle = [UILabel new];
    itemTitle.text = item[@"title"];
    itemTitle.font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
    itemTitle.textColor = UIColor.whiteColor;
    itemTitle.numberOfLines = 0;
    [texts addArrangedSubview:itemTitle];
    UILabel *itemBody = [UILabel new];
    NSMutableParagraphStyle *paragraph = [NSMutableParagraphStyle new];
    paragraph.lineHeightMultiple = 1.45;
    itemBody.attributedText = [[NSAttributedString alloc]
        initWithString:item[@"description"] ?: @""
            attributes:@{
              NSParagraphStyleAttributeName : paragraph,
              NSFontAttributeName : [UIFont systemFontOfSize:14],
              NSForegroundColorAttributeName :
                  [UIColor colorWithWhite:1 alpha:0.70],
            }];
    itemBody.numberOfLines = 0;
    [texts addArrangedSubview:itemBody];
    [row addArrangedSubview:texts];
    [stack addArrangedSubview:card];
  }

  UIButton *done = [UIButton buttonWithType:UIButtonTypeSystem];
  [done setTitle:@"Continue" forState:UIControlStateNormal];
  done.backgroundColor =
      [UIColor colorWithRed:0xe4 / 255.0 green:0xe4 / 255.0
                       blue:0xe7 / 255.0 alpha:1];
  [done setTitleColor:[UIColor colorWithRed:0x18 / 255.0 green:0x18 / 255.0
                                        blue:0x1b / 255.0 alpha:1]
             forState:UIControlStateNormal];
  done.layer.cornerRadius = 16;
  done.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
  [done.heightAnchor constraintEqualToConstant:52].active = YES;
  [done addTarget:sheet action:@selector(cdDismissWhatsNew)
      forControlEvents:UIControlEventTouchUpInside];
  UIView *lastCard = stack.arrangedSubviews.lastObject;
  [stack addArrangedSubview:done];
  if (lastCard) [stack setCustomSpacing:16 afterView:lastCard];
  sheet.modalPresentationStyle = UIModalPresentationPageSheet;
  [presenter presentViewController:sheet animated:YES completion:nil];
}
@end

@implementation UIViewController (CordzWhatsNew)
- (void)cdDismissWhatsNew {
  [CDSettings.shared setString:CDVersion forKey:@"cordz.whatsNew.seen"];
  [self dismissViewControllerAnimated:YES completion:nil];
}
@end
