#import "CDMenu.h"
#import "CDAstral.h"
#import "CDData.h"
#import "CDFeatures.h"
#import "CDMods.h"
#import "CDSettings.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <stdlib.h>

// Menu styled like normal Discord Settings (Dieu, beta.7 screenshots):
// sheet #1a1a1e, cards #2c2c32 radius 20 at 16pt margins, plain white
// 24pt icons with no tiles, blurple #5865f2 primary buttons/switches,
// section labels like "Account Settings". Settings section rows are
// lowercase cordz / plugins / design / marketplace / updates.
// Marketplace is the built-in catalog only: Get enables a built-in mod or
// applies a theme; nothing is downloaded and no store backend exists.
// SF Symbols only, no emoji. Every row is wired or Coming-labeled.

// Beta 9 perf: rows used to re-parse hex colors (NSScanner) and re-render
// SF Symbols for every row on every rebuild. Cache both process-wide.
static UIColor *CDGrey(NSString *hex) {
  static NSMutableDictionary<NSString *, UIColor *> *cache;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
  UIColor *color = cache[hex];
  if (!color) {
    color = [CDSettings colorFromHex:hex];
    cache[hex] = color;
  }
  return color;
}
static UIImage *CDSymbol(NSString *name, CGFloat pointSize,
                         UIImageSymbolWeight weight) {
  static NSMutableDictionary<NSString *, UIImage *> *cache;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
  NSString *key = [NSString stringWithFormat:@"%@|%.0f|%ld", name,
                   pointSize, (long)weight];
  UIImage *image = cache[key];
  if (!image) {
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration
        configurationWithPointSize:pointSize weight:weight];
    image = [UIImage systemImageNamed:name withConfiguration:config];
    if (image) cache[key] = image;
  }
  return image;
}
// Cordz pages follow the selected theme (palette is cached in
// CDSettings), so the menu matches themed Discord instead of staying
// dark grey. Discord theme / safe mode = normal Discord Settings
// colors. Pages rebuild on appear, so a theme change recolors them.
static NSDictionary<NSString *, UIColor *> *CDMenuPalette(void) {
  if (CDFeaturesSafeMode() || !CDSettings.shared.themeActive) return nil;
  return CDSettings.shared.themePalette;
}
static UIColor *CDScreenColor(void) {
  NSDictionary *pal = CDMenuPalette();
  return pal ? pal[@"bg"] : CDGrey(@"#1a1a1e");
}
static UIColor *CDCardColor(void) {
  NSDictionary *pal = CDMenuPalette();
  return pal ? pal[@"card"] : CDGrey(@"#2c2c32");
}
static UIColor *CDPillColor(void) {
  NSDictionary *pal = CDMenuPalette();
  return pal ? pal[@"card"] : CDGrey(@"#1e1e24");
}
static UIColor *CDMutedColor(void) {
  NSDictionary *pal = CDMenuPalette();
  return pal ? pal[@"muted"] : CDGrey(@"#b5bac1");
}
static UIColor *CDBlurpleColor(void) {
  NSDictionary *pal = CDMenuPalette();
  return pal ? pal[@"accent"] : CDGrey(@"#5865f2");
}
static UIColor *CDBorderColor(void) {
  NSDictionary *pal = CDMenuPalette();
  return pal ? pal[@"elevated"] : CDGrey(@"#3a3a42");
}
static UIColor *CDPressedColor(void) {
  NSDictionary *pal = CDMenuPalette();
  return pal ? pal[@"elevated"] : CDGrey(@"#3f4147");
}

// Gradient-backed view: CALayer has no autoresizingMask on iOS, so the
// gradient lives in a view pinned by constraints and resizes with it.
@interface CDGradientView : UIView
@end
@implementation CDGradientView
+ (Class)layerClass { return [CAGradientLayer class]; }
@end

@interface CDTextEditorViewController : UIViewController
@property (nonatomic, copy) NSString *storageKey;
@property (nonatomic, copy) NSString *hint;
@end

@implementation CDTextEditorViewController {
  UITextView *_textView;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.accessibilityIdentifier = @"cordz.menu";
  CDThemeSuppressBegin();
  self.view.backgroundColor = CDScreenColor();
  UILabel *hint = [UILabel new];
  hint.text = self.hint;
  hint.font = [UIFont systemFontOfSize:13];
  hint.textColor = CDMutedColor();
  hint.numberOfLines = 0;
  hint.translatesAutoresizingMaskIntoConstraints = NO;
  _textView = [UITextView new];
  _textView.text = [CDSettings.shared stringForKey:self.storageKey];
  _textView.font = [UIFont monospacedSystemFontOfSize:14
                                               weight:UIFontWeightRegular];
  _textView.textColor = UIColor.whiteColor;
  _textView.backgroundColor = CDCardColor();
  _textView.layer.cornerRadius = 20;
  _textView.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:hint];
  [self.view addSubview:_textView];
  [NSLayoutConstraint activateConstraints:@[
    [hint.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:16],
    [hint.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
    [hint.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],
    [_textView.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:12],
    [_textView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
    [_textView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],
    [_textView.heightAnchor constraintEqualToConstant:260],
  ]];
  CDThemeSuppressEnd();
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

@interface CDInfoViewController : UIViewController
@property (nonatomic, copy) NSString *bodyText;
@end

@implementation CDInfoViewController
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.accessibilityIdentifier = @"cordz.menu";
  CDThemeSuppressBegin();
  self.view.backgroundColor = CDScreenColor();
  UITextView *text = [UITextView new];
  text.text = self.bodyText;
  text.editable = NO;
  text.font = [UIFont monospacedSystemFontOfSize:12
                                          weight:UIFontWeightRegular];
  text.textColor = [UIColor colorWithWhite:1 alpha:0.85];
  text.backgroundColor = CDCardColor();
  text.layer.cornerRadius = 20;
  text.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:text];
  [NSLayoutConstraint activateConstraints:@[
    [text.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:16],
    [text.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
    [text.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],
    [text.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-16],
  ]];
  CDThemeSuppressEnd();
  self.navigationController.navigationBarHidden = NO;
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
      initWithTitle:@"Copy" style:UIBarButtonItemStylePlain
             target:self action:@selector(copyBody)];
}
- (void)copyBody {
  UIPasteboard.generalPasteboard.string = self.bodyText;
  CDShowToast(@"Copied");
}
@end

@interface CDMenuViewController () <UIDocumentPickerDelegate, UITextFieldDelegate, UIColorPickerViewControllerDelegate>
@property (nonatomic, copy) NSString *page;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIStackView *stack;
@property (nonatomic, copy) NSString *query;
@property (nonatomic, copy) NSString *designChip;
@property (nonatomic, copy) NSString *marketChip;
@property (nonatomic) BOOL builtinExpanded;
@property (nonatomic, copy) NSString *pickerMode; // plugin | settings
@property (nonatomic, copy) NSString *checkedLine;
@property (nonatomic) BOOL appearedOnce;
@property (nonatomic) NSUInteger buildGeneration;
@property (nonatomic, strong) NSMutableDictionary<NSString *, CDMenuViewController *> *pageCache;
@end

@implementation CDMenuViewController

- (instancetype)initWithPage:(NSString *)page {
  self = [super init];
  if (self) {
    _page = page.length ? page : @"home";
    _query = @"";
    _designChip = @"Themes";
    _marketChip = @"Plugins";
    _builtinExpanded = NO;
    _pickerMode = @"plugin";
  }
  return self;
}

- (NSString *)pageName { return self.page; }

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.accessibilityIdentifier = @"cordz.menu";
  CDThemeSuppressBegin();
  self.view.backgroundColor = CDScreenColor();
  CDThemeSuppressEnd();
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
    [self.stack.topAnchor constraintEqualToAnchor:self.scrollView.topAnchor constant:10],
    [self.stack.bottomAnchor constraintEqualToAnchor:self.scrollView.bottomAnchor constant:-32],
    [self.stack.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
    [self.stack.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],
  ]];
  [self rebuild];
}

- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  self.navigationController.navigationBarHidden = YES;
  // Beta 9: viewDidLoad already built the page; rebuilding again here
  // built every page twice per open. Only rebuild when coming back
  // from a pushed page, where state may have changed underneath.
  if (self.appearedOnce) [self rebuild];
  self.appearedOnce = YES;
}

// ------------------------------------------------------------- view helpers

- (UILabel *)label:(NSString *)text size:(CGFloat)size
            weight:(UIFontWeight)weight color:(UIColor *)color {
  UILabel *label = [UILabel new];
  label.text = text;
  label.font = [UIFont systemFontOfSize:size weight:weight];
  label.textColor = color;
  label.numberOfLines = 0;
  return label;
}

- (UILabel *)sectionLabel:(NSString *)text {
  UILabel *label = [self label:text size:15 weight:UIFontWeightSemibold
                         color:CDGrey(@"#dbdee1")];
  // Discord section labels sit at the card margin, like Account Settings.
  UIView *wrap = [UIView new];
  label.translatesAutoresizingMaskIntoConstraints = NO;
  [wrap addSubview:label];
  [NSLayoutConstraint activateConstraints:@[
    [label.leadingAnchor constraintEqualToAnchor:wrap.leadingAnchor],
    [label.trailingAnchor constraintEqualToAnchor:wrap.trailingAnchor],
    [label.topAnchor constraintEqualToAnchor:wrap.topAnchor constant:14],
    [label.bottomAnchor constraintEqualToAnchor:wrap.bottomAnchor],
  ]];
  return (UILabel *)wrap;
}

- (UIView *)plainIcon:(NSString *)symbol cordzSection:(BOOL)cordzSection {
  // Normal Discord rows: plain white icon, no tile behind it.
  (void)cordzSection;
  UIImageView *icon = [[UIImageView alloc]
      initWithImage:CDSymbol(symbol, 24, UIImageSymbolWeightRegular)];
  icon.tintColor = UIColor.whiteColor;
  icon.contentMode = UIViewContentModeScaleAspectFit;
  [icon.widthAnchor constraintEqualToConstant:28].active = YES;
  [icon.heightAnchor constraintEqualToConstant:28].active = YES;
  return icon;
}

- (UIView *)chevron {
  UIImageView *chev = [[UIImageView alloc]
      initWithImage:CDSymbol(@"chevron.right", 15,
                             UIImageSymbolWeightSemibold)];
  chev.tintColor = CDGrey(@"#949ba4");
  chev.contentMode = UIViewContentModeScaleAspectFit;
  [chev.widthAnchor constraintEqualToConstant:12].active = YES;
  [chev.heightAnchor constraintEqualToConstant:16].active = YES;
  return chev;
}

- (UIView *)comingPill {
  UILabel *pill = [self label:@"Coming" size:10.5 weight:UIFontWeightBold
                        color:CDGrey(@"#dbdee1")];
  pill.textAlignment = NSTextAlignmentCenter;
  pill.backgroundColor = CDPressedColor();
  pill.layer.cornerRadius = 10;
  pill.clipsToBounds = YES;
  [pill.widthAnchor constraintEqualToConstant:58].active = YES;
  [pill.heightAnchor constraintEqualToConstant:20].active = YES;
  return pill;
}

// Discord switch: blurple track when on, #4e5058 when off, white knob.
- (UIButton *)toggleOn:(BOOL)on enabled:(BOOL)enabled
            identifier:(NSString *)identifier {
  UIButton *toggle = [UIButton buttonWithType:UIButtonTypeCustom];
  toggle.selected = on;
  toggle.enabled = enabled;
  toggle.alpha = enabled ? 1 : 0.45;
  toggle.accessibilityIdentifier = identifier;
  toggle.layer.cornerRadius = 15;
  [toggle.widthAnchor constraintEqualToConstant:50].active = YES;
  [toggle.heightAnchor constraintEqualToConstant:30].active = YES;
  UIView *knob = [UIView new];
  knob.tag = 99;
  knob.userInteractionEnabled = NO;
  knob.layer.cornerRadius = 13;
  knob.translatesAutoresizingMaskIntoConstraints = NO;
  [toggle addSubview:knob];
  [NSLayoutConstraint activateConstraints:@[
    [knob.widthAnchor constraintEqualToConstant:26],
    [knob.heightAnchor constraintEqualToConstant:26],
    [knob.centerYAnchor constraintEqualToAnchor:toggle.centerYAnchor],
  ]];
  [self paintToggle:toggle];
  [toggle addTarget:self action:@selector(toggleTapped:)
      forControlEvents:UIControlEventTouchUpInside];
  return toggle;
}

- (void)paintToggle:(UIButton *)toggle {
  CDThemeSuppressBegin();
  toggle.backgroundColor = toggle.selected ? CDBlurpleColor()
                                           : CDGrey(@"#4e5058");
  UIView *knob = [toggle viewWithTag:99];
  knob.backgroundColor = UIColor.whiteColor;
  for (NSLayoutConstraint *c in toggle.constraints)
    if (c.firstItem == knob &&
        (c.firstAttribute == NSLayoutAttributeLeading ||
         c.firstAttribute == NSLayoutAttributeTrailing))
      c.active = NO;
  if (toggle.selected)
    [knob.trailingAnchor constraintEqualToAnchor:toggle.trailingAnchor
                                        constant:-3].active = YES;
  else
    [knob.leadingAnchor constraintEqualToAnchor:toggle.leadingAnchor
                                       constant:3].active = YES;
  CDThemeSuppressEnd();
}

// One Discord row: plain icon, title (+subtitle), value/Coming/accessory.
- (UIView *)rowIcon:(NSString *)icon title:(NSString *)title
                sub:(NSString *)sub value:(NSString *)value
          accessory:(UIView *)accessory action:(SEL)action
         identifier:(NSString *)identifier coming:(BOOL)coming
      cordzSection:(BOOL)cordzSection {
  UIControl *row = action ? [UIButton buttonWithType:UIButtonTypeCustom]
                          : (UIControl *)[UIView new];
  if (action) {
    [(UIButton *)row addTarget:self action:action
              forControlEvents:UIControlEventTouchUpInside];
    row.accessibilityIdentifier = identifier;
  }
  UIStackView *inner = [UIStackView new];
  inner.axis = UILayoutConstraintAxisHorizontal;
  inner.spacing = 12;
  inner.alignment = UIStackViewAlignmentCenter;
  inner.translatesAutoresizingMaskIntoConstraints = NO;
  [row addSubview:inner];
  [NSLayoutConstraint activateConstraints:@[
    [inner.topAnchor constraintEqualToAnchor:row.topAnchor constant:10],
    [inner.bottomAnchor constraintEqualToAnchor:row.bottomAnchor constant:-10],
    [inner.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:16],
    [inner.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-16],
    [row.heightAnchor constraintGreaterThanOrEqualToConstant:56],
  ]];
  [inner addArrangedSubview:[self plainIcon:icon cordzSection:cordzSection]];
  UIStackView *texts = [UIStackView new];
  texts.axis = UILayoutConstraintAxisVertical;
  texts.spacing = 2;
  UILabel *titleLabel = [self label:title size:16.5
                             weight:UIFontWeightRegular
                              color:UIColor.whiteColor];
  titleLabel.numberOfLines = 1;
  titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
  [texts addArrangedSubview:titleLabel];
  if (sub.length) {
    UILabel *subLabel = [self label:sub size:13.5
                             weight:UIFontWeightRegular
                              color:CDMutedColor()];
    subLabel.numberOfLines = 2;
    subLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [texts addArrangedSubview:subLabel];
  }
  [texts setContentHuggingPriority:UILayoutPriorityDefaultLow
                           forAxis:UILayoutConstraintAxisHorizontal];
  [texts setContentCompressionResistancePriority:UILayoutPriorityDefaultLow
                                         forAxis:UILayoutConstraintAxisHorizontal];
  [inner addArrangedSubview:texts];
  if (value.length) {
    UILabel *valueLabel = [self label:value size:15
                               weight:UIFontWeightRegular
                                color:CDMutedColor()];
    valueLabel.numberOfLines = 1;
    [valueLabel setContentHuggingPriority:UILayoutPriorityRequired
                                  forAxis:UILayoutConstraintAxisHorizontal];
    [valueLabel setContentCompressionResistancePriority:UILayoutPriorityRequired
                                               forAxis:UILayoutConstraintAxisHorizontal];
    [inner addArrangedSubview:valueLabel];
  }
  if (coming) {
    // Coming rows: small pill only, never a disabled switch beside it.
    UIView *pill = [self comingPill];
    [pill setContentHuggingPriority:UILayoutPriorityRequired
                            forAxis:UILayoutConstraintAxisHorizontal];
    [inner addArrangedSubview:pill];
  } else if (accessory) {
    [accessory setContentHuggingPriority:UILayoutPriorityRequired
                                 forAxis:UILayoutConstraintAxisHorizontal];
    accessory.userInteractionEnabled = [accessory isKindOfClass:UIButton.class];
    [inner addArrangedSubview:accessory];
  } else if (action && !coming) {
    [inner addArrangedSubview:[self chevron]];
  }
  return row;
}

- (UIView *)cardWithRows:(NSArray<UIView *> *)rows {
  UIView *card = [UIView new];
  card.backgroundColor = CDCardColor();
  card.layer.cornerRadius = 20;
  card.clipsToBounds = YES;
  UIStackView *inner = [UIStackView new];
  inner.axis = UILayoutConstraintAxisVertical;
  inner.spacing = 0;
  inner.translatesAutoresizingMaskIntoConstraints = NO;
  [card addSubview:inner];
  [NSLayoutConstraint activateConstraints:@[
    [inner.topAnchor constraintEqualToAnchor:card.topAnchor],
    [inner.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
    [inner.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
    [inner.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
  ]];
  NSInteger index = 0;
  for (UIView *row in rows) {
    if (index > 0) {
      UIView *hairWrap = [UIView new];
      [hairWrap.heightAnchor constraintEqualToConstant:1].active = YES;
      UIView *hair = [UIView new];
      hair.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
      hair.translatesAutoresizingMaskIntoConstraints = NO;
      [hairWrap addSubview:hair];
      [NSLayoutConstraint activateConstraints:@[
        [hair.leadingAnchor constraintEqualToAnchor:hairWrap.leadingAnchor constant:56],
        [hair.trailingAnchor constraintEqualToAnchor:hairWrap.trailingAnchor constant:-16],
        [hair.topAnchor constraintEqualToAnchor:hairWrap.topAnchor],
        [hair.bottomAnchor constraintEqualToAnchor:hairWrap.bottomAnchor],
      ]];
      [inner addArrangedSubview:hairWrap];
    }
    [inner addArrangedSubview:row];
    index++;
  }
  return card;
}

// Card whose rows can be appended over several runloop turns, so a long
// list (109 mods, marketplace grid) never blocks the open animation.
- (UIStackView *)cardStack {
  UIView *card = [UIView new];
  card.backgroundColor = CDCardColor();
  card.layer.cornerRadius = 20;
  card.clipsToBounds = YES;
  UIStackView *inner = [UIStackView new];
  inner.axis = UILayoutConstraintAxisVertical;
  inner.spacing = 0;
  inner.translatesAutoresizingMaskIntoConstraints = NO;
  [card addSubview:inner];
  [NSLayoutConstraint activateConstraints:@[
    [inner.topAnchor constraintEqualToAnchor:card.topAnchor],
    [inner.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
    [inner.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
    [inner.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
  ]];
  [self.stack addArrangedSubview:card];
  return inner;
}

- (void)appendRow:(UIView *)row toCardStack:(UIStackView *)inner {
  if (inner.arrangedSubviews.count > 0) {
    UIView *hairWrap = [UIView new];
    [hairWrap.heightAnchor constraintEqualToConstant:1].active = YES;
    UIView *hair = [UIView new];
    hair.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
    hair.translatesAutoresizingMaskIntoConstraints = NO;
    [hairWrap addSubview:hair];
    [NSLayoutConstraint activateConstraints:@[
      [hair.leadingAnchor constraintEqualToAnchor:hairWrap.leadingAnchor constant:56],
      [hair.trailingAnchor constraintEqualToAnchor:hairWrap.trailingAnchor constant:-16],
      [hair.topAnchor constraintEqualToAnchor:hairWrap.topAnchor],
      [hair.bottomAnchor constraintEqualToAnchor:hairWrap.bottomAnchor],
    ]];
    [inner addArrangedSubview:hairWrap];
  }
  [inner addArrangedSubview:row];
}

// Run view-builder blocks in small batches, one batch per runloop turn.
// A rebuild bumps buildGeneration, which cancels stale batches.
- (void)scheduleBuilders:(NSArray<UIView *(^)(void)> *)builders
                   chunk:(NSUInteger)chunk
                   apply:(void (^)(UIView *view))apply {
  [self scheduleBuilders:builders chunk:chunk apply:apply done:nil];
}

- (void)scheduleBuilders:(NSArray<UIView *(^)(void)> *)builders
                   chunk:(NSUInteger)chunk
                   apply:(void (^)(UIView *view))apply
                    done:(void (^)(void))done {
  if (!builders.count) {
    if (done) done();
    return;
  }
  NSUInteger generation = self.buildGeneration;
  __block NSUInteger index = 0;
  __weak typeof(self) weakSelf = self;
  __block void (^step)(void);
  step = ^{
    typeof(self) strongSelf = weakSelf;
    if (!strongSelf || strongSelf.buildGeneration != generation) return;
    CDThemeSuppressBegin();
    NSUInteger end = MIN(index + chunk, builders.count);
    for (; index < end; index++) {
      UIView *view = builders[index]();
      if (view) apply(view);
    }
    CDThemeSuppressEnd();
    if (index < builders.count)
      dispatch_async(dispatch_get_main_queue(), step);
    else if (done)
      done();
  };
  // First batch synchronously so the page never opens empty.
  step();
}

- (UIButton *)roundButton:(NSString *)symbol action:(SEL)action
               identifier:(NSString *)identifier {
  UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
  button.backgroundColor = CDCardColor();
  button.layer.cornerRadius = 20;
  button.accessibilityIdentifier = identifier;
  [button.widthAnchor constraintEqualToConstant:40].active = YES;
  [button.heightAnchor constraintEqualToConstant:40].active = YES;
  [button setImage:CDSymbol(symbol, 18, UIImageSymbolWeightSemibold)
          forState:UIControlStateNormal];
  button.tintColor = UIColor.whiteColor;
  if (action)
    [button addTarget:self action:action
        forControlEvents:UIControlEventTouchUpInside];
  return button;
}

- (void)topBar:(NSString *)title {
  UIStackView *bar = [UIStackView new];
  bar.axis = UILayoutConstraintAxisHorizontal;
  bar.spacing = 6;
  bar.alignment = UIStackViewAlignmentCenter;
  // Discord top bar: plain X / back chevron, no button background.
  UIButton *nav = [UIButton buttonWithType:UIButtonTypeCustom];
  BOOL home = [self.page isEqualToString:@"home"];
  [nav setImage:CDSymbol(home ? @"xmark" : @"chevron.left", 17,
                         UIImageSymbolWeightSemibold)
       forState:UIControlStateNormal];
  nav.tintColor = CDGrey(@"#dbdee1");
  [nav.widthAnchor constraintEqualToConstant:32].active = YES;
  [nav.heightAnchor constraintEqualToConstant:40].active = YES;
  [nav addTarget:self
          action:home ? @selector(cdCloseMenu) : @selector(goBack)
      forControlEvents:UIControlEventTouchUpInside];
  [bar addArrangedSubview:nav];
  [bar addArrangedSubview:[self label:title size:20
                               weight:UIFontWeightBold
                                color:UIColor.whiteColor]];
  [self.stack addArrangedSubview:bar];
}

- (void)goBack {
  if (self.navigationController.viewControllers.count > 1) {
    [self.navigationController popViewControllerAnimated:YES];
    return;
  }
  // Root of the in-Settings page: slide back to the full Discord
  // Settings list underneath (never a stripped cordz-only page).
  [[NSNotificationCenter defaultCenter]
      postNotificationName:@"cordz.closeMenuOverlay" object:nil];
}

- (UIView *)searchRow:(NSString *)placeholder
        roundButtons:(NSArray<UIButton *> *)buttons {
  UIStackView *row = [UIStackView new];
  row.axis = UILayoutConstraintAxisHorizontal;
  row.spacing = 10;
  row.alignment = UIStackViewAlignmentCenter;
  UIView *pill = [UIView new];
  pill.backgroundColor = CDPillColor();
  pill.layer.cornerRadius = 12;
  pill.layer.borderWidth = 1;
  pill.layer.borderColor = CDBorderColor().CGColor;
  [pill.heightAnchor constraintEqualToConstant:44].active = YES;
  UIImageView *mag = [[UIImageView alloc]
      initWithImage:CDSymbol(@"magnifyingglass", 17,
                             UIImageSymbolWeightRegular)];
  mag.tintColor = CDGrey(@"#949ba4");
  mag.translatesAutoresizingMaskIntoConstraints = NO;
  [pill addSubview:mag];
  UITextField *field = [UITextField new];
  field.tag = 777;
  field.placeholder = placeholder;
  field.text = self.query;
  field.textColor = UIColor.whiteColor;
  field.font = [UIFont systemFontOfSize:16];
  field.delegate = self;
  field.autocorrectionType = UITextAutocorrectionTypeNo;
  field.returnKeyType = UIReturnKeySearch;
  [field addTarget:self action:@selector(searchChanged:)
      forControlEvents:UIControlEventEditingChanged];
  field.translatesAutoresizingMaskIntoConstraints = NO;
  [pill addSubview:field];
  [NSLayoutConstraint activateConstraints:@[
    [mag.leadingAnchor constraintEqualToAnchor:pill.leadingAnchor constant:16],
    [mag.centerYAnchor constraintEqualToAnchor:pill.centerYAnchor],
    [mag.widthAnchor constraintEqualToConstant:18],
    [mag.heightAnchor constraintEqualToConstant:18],
    [field.leadingAnchor constraintEqualToAnchor:mag.trailingAnchor constant:10],
    [field.trailingAnchor constraintEqualToAnchor:pill.trailingAnchor constant:-16],
    [field.centerYAnchor constraintEqualToAnchor:pill.centerYAnchor],
  ]];
  [row addArrangedSubview:pill];
  for (UIButton *button in buttons) [row addArrangedSubview:button];
  return row;
}

- (void)searchChanged:(UITextField *)field {
  self.query = field.text ?: @"";
  // Debounce: rebuilding a 109-row list per keystroke froze typing.
  [NSObject cancelPreviousPerformRequestsWithTarget:self
      selector:@selector(applySearch) object:nil];
  [self performSelector:@selector(applySearch) withObject:nil
             afterDelay:0.25];
}

- (void)applySearch {
  [self rebuild];
  UITextField *next = [self findSearchField:self.stack];
  if (next) {
    next.text = self.query;
    dispatch_async(dispatch_get_main_queue(), ^{
      [next becomeFirstResponder];
    });
  }
}

- (UITextField *)findSearchField:(UIView *)view {
  if (view.tag == 777 && [view isKindOfClass:UITextField.class])
    return (UITextField *)view;
  for (UIView *sub in view.subviews) {
    UITextField *found = [self findSearchField:sub];
    if (found) return found;
  }
  return nil;
}

- (BOOL)matches:(NSString *)text {
  if (!self.query.length) return YES;
  if (!text.length) return NO;
  return [text rangeOfString:self.query
                     options:NSCaseInsensitiveSearch].location != NSNotFound;
}

- (void)note:(NSString *)text {
  UIView *card = [UIView new];
  card.backgroundColor = CDCardColor();
  card.layer.cornerRadius = 20;
  UILabel *label = [self label:text size:14 weight:UIFontWeightRegular
                         color:CDGrey(@"#dbdee1")];
  label.translatesAutoresizingMaskIntoConstraints = NO;
  [card addSubview:label];
  [NSLayoutConstraint activateConstraints:@[
    [label.topAnchor constraintEqualToAnchor:card.topAnchor constant:12],
    [label.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-12],
    [label.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
    [label.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
  ]];
  [self.stack addArrangedSubview:card];
}

- (void)openPage:(UIButton *)sender {
  // Reuse built pages: a fresh VC per tap rebuilt the whole page.
  NSString *page = sender.accessibilityIdentifier;
  if (!self.pageCache) self.pageCache = [NSMutableDictionary dictionary];
  CDMenuViewController *next = self.pageCache[page];
  if (!next) {
    next = [[CDMenuViewController alloc] initWithPage:page];
    self.pageCache[page] = next;
  }
  if (next.navigationController == self.navigationController &&
      [self.navigationController.viewControllers containsObject:next]) {
    [self.navigationController popToViewController:next animated:YES];
    return;
  }
  [self.navigationController pushViewController:next animated:YES];
}

- (void)pushInfo:(NSString *)title body:(NSString *)body {
  CDInfoViewController *info = [CDInfoViewController new];
  info.title = title;
  info.bodyText = body;
  [self.navigationController pushViewController:info animated:YES];
}

- (NSString *)diagnosticsText {
  return [NSString stringWithFormat:@"%@\n%@",
      CDFeaturesDiagnostics(), [[CDAstral shared] diagnostics]];
}

// -------------------------------------------------------------------- pages

- (void)rebuild {
  self.buildGeneration++;
  CDThemeSuppressBegin();
  self.view.backgroundColor = CDScreenColor();
  for (UIView *view in [self.stack.arrangedSubviews copy]) {
    [self.stack removeArrangedSubview:view];
    [view removeFromSuperview];
  }
  if ([self.page isEqualToString:@"plugins"]) [self buildPlugins];
  else if ([self.page isEqualToString:@"design"]) [self buildDesign];
  else if ([self.page isEqualToString:@"marketplace"]) [self buildMarketplace];
  else if ([self.page isEqualToString:@"updates"]) [self buildUpdates];
  else if ([self.page isEqualToString:@"cordz"]) [self buildCordz];
  else [self buildHome];
  CDThemeSuppressEnd();
}

- (void)buildHome {
  [self topBar:@"Settings"];
  [self.stack addArrangedSubview:[self sectionLabel:@"cordz"]];
  NSArray *rows = @[
    @[ @"cordz", @"sparkles" ], @[ @"plugins", @"puzzlepiece.extension" ],
    @[ @"design", @"paintpalette" ], @[ @"marketplace", @"storefront" ],
    @[ @"updates", @"arrow.down.circle" ],
  ];
  NSMutableArray *views = [NSMutableArray array];
  for (NSArray *row in rows)
    [views addObject:[self rowIcon:row[1] title:row[0] sub:nil value:nil
                         accessory:nil action:@selector(openPage:)
                        identifier:row[0] coming:NO cordzSection:YES]];
  [self.stack addArrangedSubview:[self cardWithRows:views]];
  [self note:@"Shake your phone anywhere in Discord to open Cordz."];
}

// Generic toggle routing by identifier prefix:
// key:<defaults key> | mod:<id> | astral:<pluginID>
- (void)toggleTapped:(UIButton *)sender {
  sender.selected = !sender.selected;
  [self paintToggle:sender];
  NSString *identifier = sender.accessibilityIdentifier ?: @"";
  if ([identifier hasPrefix:@"key:"]) {
    NSString *key = [identifier substringFromIndex:4];
    [CDSettings.shared setBool:sender.selected forKey:key];
    if ([key isEqualToString:@"cordz.dev.staffDevTools"])
      CDShowToast(sender.selected
          ? @"Staff DevTools on. Relaunch Discord to apply."
          : @"Staff DevTools off. Relaunch Discord to restore.");
    if ([key isEqualToString:@"cordz.dev.mode"] ||
        [key isEqualToString:@"cordz.safeMode.force"])
      [self rebuild];
  } else if ([identifier hasPrefix:@"mod:"]) {
    NSString *modID = [identifier substringFromIndex:4];
    [CDSettings.shared setModEnabled:sender.selected forID:modID];
    [self syncTogglesWithIdentifier:identifier selected:sender.selected];
    if (sender.selected && CDModsNeedsGatewayData())
      CDShowToast(@"Relaunch Discord once so this plugin can read live data.");
    CDModsOnToggle(modID, sender.selected);
    CDFeaturesApply();
  } else if ([identifier hasPrefix:@"astral:"]) {
    NSString *pluginID = [identifier substringFromIndex:7];
    CDAstralPlugin *plugin = [self astralPluginWithID:pluginID];
    if (!plugin) return;
    if (sender.selected) {
      [self showPermissionSheet:plugin completion:^(BOOL granted) {
        if (granted) {
          [[CDAstral shared] setPlugin:plugin enabled:YES];
          if (!plugin.enabled)
            CDShowToast(plugin.lastError.length
                ? [NSString stringWithFormat:@"Plugin could not start: %@",
                                             plugin.lastError]
                : @"Plugin could not start. See Diagnostics.");
        }
        [self rebuild];
      }];
    } else {
      [[CDAstral shared] setPlugin:plugin enabled:NO];
      [self rebuild];
    }
  }
}

- (void)syncTogglesWithIdentifier:(NSString *)identifier
                         selected:(BOOL)selected {
  NSMutableArray<UIView *> *stack =
      [NSMutableArray arrayWithObject:self.stack];
  while (stack.count) {
    UIView *view = stack.lastObject;
    [stack removeLastObject];
    if ([view isKindOfClass:UIButton.class] &&
        [view.accessibilityIdentifier isEqualToString:identifier]) {
      UIButton *toggle = (UIButton *)view;
      if (toggle.selected != selected) {
        toggle.selected = selected;
        [self paintToggle:toggle];
      }
    }
    [stack addObjectsFromArray:view.subviews];
  }
}

- (UIButton *)quickCard:(NSString *)title icon:(NSString *)icon
                 action:(SEL)action identifier:(NSString *)identifier {
  UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
  button.backgroundColor = CDCardColor();
  button.layer.cornerRadius = 20;
  button.accessibilityIdentifier = identifier;
  [button.heightAnchor constraintGreaterThanOrEqualToConstant:72].active = YES;
  UIStackView *inner = [UIStackView new];
  inner.axis = UILayoutConstraintAxisVertical;
  inner.spacing = 7;
  inner.alignment = UIStackViewAlignmentCenter;
  inner.userInteractionEnabled = NO;
  inner.translatesAutoresizingMaskIntoConstraints = NO;
  [button addSubview:inner];
  [NSLayoutConstraint activateConstraints:@[
    [inner.centerXAnchor constraintEqualToAnchor:button.centerXAnchor],
    [inner.centerYAnchor constraintEqualToAnchor:button.centerYAnchor],
    [inner.leadingAnchor constraintGreaterThanOrEqualToAnchor:button.leadingAnchor constant:6],
    [inner.trailingAnchor constraintLessThanOrEqualToAnchor:button.trailingAnchor constant:-6],
  ]];
  UIImageView *image = [[UIImageView alloc]
      initWithImage:CDSymbol(icon, 22, UIImageSymbolWeightRegular)];
  image.tintColor = UIColor.whiteColor;
  [inner addArrangedSubview:image];
  [inner addArrangedSubview:[self label:title size:14
                                 weight:UIFontWeightSemibold
                                  color:UIColor.whiteColor]];
  [button addTarget:self action:action
      forControlEvents:UIControlEventTouchUpInside];
  return button;
}

- (void)buildCordz {
  [self topBar:@"cordz"];
  [self.stack addArrangedSubview:
      [self searchRow:@"Search addons and settings" roundButtons:@[]]];

  // Hero: plain plug mark, name, version, kept small like Discord.
  UIStackView *hero = [UIStackView new];
  hero.axis = UILayoutConstraintAxisVertical;
  hero.spacing = 4;
  hero.alignment = UIStackViewAlignmentCenter;
  UIView *mark = [UIView new];
  [mark.widthAnchor constraintEqualToConstant:48].active = YES;
  [mark.heightAnchor constraintEqualToConstant:48].active = YES;
  UIImageView *plug = [[UIImageView alloc]
      initWithImage:CDSymbol(@"powerplug.fill", 40,
                             UIImageSymbolWeightRegular)];
  plug.tintColor = UIColor.whiteColor;
  plug.translatesAutoresizingMaskIntoConstraints = NO;
  [mark addSubview:plug];
  [NSLayoutConstraint activateConstraints:@[
    [plug.centerXAnchor constraintEqualToAnchor:mark.centerXAnchor],
    [plug.centerYAnchor constraintEqualToAnchor:mark.centerYAnchor],
  ]];
  [hero addArrangedSubview:mark];
  [hero addArrangedSubview:[self label:@"cordz" size:20
                                weight:UIFontWeightBold
                                 color:UIColor.whiteColor]];
  [hero addArrangedSubview:
      [self label:[NSString stringWithFormat:@"v%@", CDVersion] size:14
           weight:UIFontWeightRegular color:CDMutedColor()]];
  [self.stack addArrangedSubview:hero];

  UIStackView *quick = [UIStackView new];
  quick.axis = UILayoutConstraintAxisHorizontal;
  quick.spacing = 10;
  quick.distribution = UIStackViewDistributionFillEqually;
  [quick addArrangedSubview:[self quickCard:@"Restart" icon:@"arrow.clockwise"
                                     action:@selector(restartDiscord)
                                 identifier:nil]];
  [quick addArrangedSubview:[self quickCard:@"Updates" icon:@"arrow.down.circle"
                                     action:@selector(openPage:)
                                 identifier:@"updates"]];
  [quick addArrangedSubview:[self quickCard:@"What's New" icon:@"bell"
                                     action:@selector(replayWhatsNew)
                                 identifier:nil]];
  [self.stack addArrangedSubview:quick];

  if (CDFeaturesSafeMode())
    [self note:@"Safe mode is ON this launch. Hooks are paused; only this "
               @"menu loaded. Restart Discord to retry."];

  NSMutableArray *main = [NSMutableArray array];
  if ([self matches:@"Safe Mode"])
    [main addObject:[self rowIcon:@"shield" title:@"Safe Mode"
        sub:@"Skips plugins on the next launch." value:nil
        accessory:[self toggleOn:[CDSettings.shared
                        boolForKey:@"cordz.safeMode.force"]
                         enabled:YES
                      identifier:@"key:cordz.safeMode.force"]
        action:nil identifier:nil coming:NO cordzSection:NO]];
  if ([self matches:@"Reload Plugins"])
    [main addObject:[self rowIcon:@"puzzlepiece.extension"
        title:@"Reload Plugins" sub:nil value:nil accessory:nil
        action:@selector(reloadPlugins) identifier:nil coming:NO
        cordzSection:NO]];
  if ([self matches:@"Plugin Permissions"])
    [main addObject:[self rowIcon:@"lock.shield" title:@"Plugin Permissions"
        sub:nil value:nil accessory:nil
        action:@selector(showPluginPermissions) identifier:nil coming:NO
        cordzSection:NO]];
  if ([self matches:@"Recent Crashes"])
    [main addObject:[self rowIcon:@"clock" title:@"Recent Crashes" sub:nil
        value:nil accessory:nil action:@selector(showDiagnostics)
        identifier:nil coming:NO cordzSection:NO]];
  if ([self matches:@"Pop-up Messages"])
    [main addObject:[self rowIcon:@"message" title:@"Pop-up Messages"
        sub:@"Where they appear, how long they stay and how they look"
        value:nil accessory:nil action:nil identifier:nil coming:YES
        cordzSection:NO]];
  if (main.count)
    [self.stack addArrangedSubview:[self cardWithRows:main]];

  [self.stack addArrangedSubview:[self sectionLabel:@"Appearance"]];
  NSMutableArray *appearance = [NSMutableArray array];
  if ([self matches:@"App Icon"])
    [appearance addObject:[self rowIcon:@"iphone" title:@"App Icon"
        sub:@"Home screen icon." value:@"Discord"
        accessory:nil action:nil identifier:nil coming:YES
        cordzSection:NO]];
  if ([self matches:@"Add an icon with your own picture"])
    [appearance addObject:[self rowIcon:@"photo"
        title:@"Add an icon with your own picture"
        sub:@"Pick a picture and Cordz builds a home screen icon from it."
        value:nil accessory:nil action:nil identifier:nil coming:YES
        cordzSection:NO]];
  if ([self matches:@"Cutout Logo"])
    [appearance addObject:[self rowIcon:@"sparkles" title:@"Cutout Logo"
        sub:@"Shows the Cordz logo in the screen cutout while Discord is open."
        value:nil
        accessory:[self toggleOn:NO enabled:NO identifier:nil]
        action:nil identifier:nil coming:YES cordzSection:NO]];
  if ([self matches:@"Composer Buttons"])
    [appearance addObject:[self rowIcon:@"message" title:@"Composer Buttons"
        sub:@"Order the composer buttons and choose which ones show."
        value:nil accessory:nil action:nil identifier:nil coming:YES
        cordzSection:NO]];
  if ([self matches:@"Message Menu Items"])
    [appearance addObject:[self rowIcon:@"list.bullet"
        title:@"Message Menu Items"
        sub:@"Order or hide the rows in a message's long-press menu."
        value:nil accessory:nil action:nil identifier:nil coming:YES
        cordzSection:NO]];
  if (appearance.count)
    [self.stack addArrangedSubview:[self cardWithRows:appearance]];

  [self.stack addArrangedSubview:[self sectionLabel:@"Backup"]];
  NSMutableArray *backup = [NSMutableArray array];
  if ([self matches:@"Sync"])
    [backup addObject:[self rowIcon:@"arrow.triangle.2.circlepath"
        title:@"Sync" sub:nil value:@"Signed out" accessory:nil action:nil
        identifier:nil coming:YES cordzSection:NO]];
  if ([self matches:@"Export Settings"])
    [backup addObject:[self rowIcon:@"square.and.arrow.up"
        title:@"Export Settings" sub:nil value:nil accessory:nil
        action:@selector(exportSettings) identifier:nil coming:NO
        cordzSection:NO]];
  if ([self matches:@"Import Settings"])
    [backup addObject:[self rowIcon:@"square.and.arrow.down"
        title:@"Import Settings" sub:nil value:nil accessory:nil
        action:@selector(importSettings) identifier:nil coming:NO
        cordzSection:NO]];
  if (backup.count)
    [self.stack addArrangedSubview:[self cardWithRows:backup]];

  [self.stack addArrangedSubview:[self sectionLabel:@"Developer"]];
  NSMutableArray *dev = [NSMutableArray array];
  if ([self matches:@"Developer Mode"])
    [dev addObject:[self rowIcon:@"chevron.left.forwardslash.chevron.right"
        title:@"Developer Mode"
        sub:@"Extra diagnostics and plugin tooling." value:nil
        accessory:[self toggleOn:[CDSettings.shared
                        boolForKey:@"cordz.dev.mode"]
                         enabled:YES identifier:@"key:cordz.dev.mode"]
        action:nil identifier:nil coming:NO cordzSection:NO]];
  if ([self matches:@"Staff DevTools"])
    [dev addObject:[self rowIcon:@"hammer" title:@"Staff DevTools"
        sub:@"Unlocks Discord's internal staff tools. Marks your account "
            @"as staff on this device only; relaunch Discord after toggling."
        value:nil
        accessory:[self toggleOn:[CDSettings.shared
                        boolForKey:@"cordz.dev.staffDevTools"]
                         enabled:YES
                      identifier:@"key:cordz.dev.staffDevTools"]
        action:nil identifier:nil coming:NO cordzSection:NO]];
  if ([self matches:@"FPS Overlay"])
    [dev addObject:[self rowIcon:@"gauge" title:@"FPS Overlay" sub:nil
        value:nil accessory:[self toggleOn:NO enabled:NO identifier:nil]
        action:nil identifier:nil coming:YES cordzSection:NO]];
  if ([self matches:@"Record Requests"])
    [dev addObject:[self rowIcon:@"record.circle" title:@"Record Requests"
        sub:nil value:nil
        accessory:[self toggleOn:NO enabled:NO identifier:nil]
        action:nil identifier:nil coming:YES cordzSection:NO]];
  if ([self matches:@"Recorded Requests"])
    [dev addObject:[self rowIcon:@"list.bullet" title:@"Recorded Requests"
        sub:nil value:nil accessory:nil action:nil identifier:nil
        coming:YES cordzSection:NO]];
  if ([self matches:@"Diagnostics"])
    [dev addObject:[self rowIcon:@"stethoscope" title:@"Diagnostics"
        sub:@"Hook counters, settings entry state, plugin runtime."
        value:nil accessory:nil action:@selector(showDiagnostics)
        identifier:nil coming:NO cordzSection:NO]];
  if (dev.count)
    [self.stack addArrangedSubview:[self cardWithRows:dev]];

  [self note:[NSString stringWithFormat:
      @"Cordz %@ by Dieu. Clean-built: no astral, Vencord or BetterDiscord "
      @"code. Mod ideas inspired by their catalogs; astral plugin "
      @"compatibility is a clean-room shim on Pluto (MIT).",
      [CDSettings versionLabel]]];
  UIButton *reset = [UIButton buttonWithType:UIButtonTypeCustom];
  // UIButtonConfiguration (iOS 15+, the deployment target) instead of the
  // deprecated contentEdgeInsets. Same look: card background, radius 20,
  // left-aligned red 16pt title, 16pt side insets.
  UIButtonConfiguration *resetConfig =
      [UIButtonConfiguration plainButtonConfiguration];
  resetConfig.title = @"Reset Cordz settings";
  resetConfig.baseForegroundColor = CDGrey(@"#fa777c");
  resetConfig.background.backgroundColor = CDCardColor();
  resetConfig.background.cornerRadius = 20;
  resetConfig.contentInsets = NSDirectionalEdgeInsetsMake(0, 16, 0, 16);
  resetConfig.titleAlignment = UIButtonConfigurationTitleAlignmentLeading;
  resetConfig.titleTextAttributesTransformer =
      ^NSDictionary<NSAttributedStringKey, id> *(
          NSDictionary<NSAttributedStringKey, id> *attrs) {
        NSMutableDictionary *out = [attrs mutableCopy];
        out[NSFontAttributeName] =
            [UIFont systemFontOfSize:16 weight:UIFontWeightRegular];
        return out;
      };
  reset.configuration = resetConfig;
  reset.contentHorizontalAlignment =
      UIControlContentHorizontalAlignmentLeft;
  [reset.heightAnchor constraintEqualToConstant:56].active = YES;
  [reset addTarget:self action:@selector(resetSettings)
      forControlEvents:UIControlEventTouchUpInside];
  [self.stack addArrangedSubview:reset];
}

- (void)restartDiscord {
  UIAlertController *alert = [UIAlertController
      alertControllerWithTitle:@"Restart Discord?"
                       message:@"Cordz will close Discord. Reopen it and "
                               @"Cordz loads fresh."
                preferredStyle:UIAlertControllerStyleAlert];
  [alert addAction:[UIAlertAction actionWithTitle:@"Restart"
                                            style:UIAlertActionStyleDestructive
                                          handler:^(__unused UIAlertAction *a) {
    exit(0);
  }]];
  [alert addAction:[UIAlertAction actionWithTitle:@"Cancel"
                                            style:UIAlertActionStyleCancel
                                          handler:nil]];
  [self presentViewController:alert animated:YES completion:nil];
}

- (void)reloadPlugins {
  NSInteger count = 0;
  for (CDAstralPlugin *plugin in [CDAstral shared].plugins) {
    if (!plugin.enabled) continue;
    [[CDAstral shared] setPlugin:plugin enabled:NO];
    [[CDAstral shared] setPlugin:plugin enabled:YES];
    count++;
  }
  CDFeaturesApply();
  CDShowToast(count ? [NSString stringWithFormat:
                  @"Reloaded %ld plugin(s)", (long)count]
                    : @"No enabled plugins to reload");
}

- (void)showPluginPermissions {
  NSMutableString *body = [NSMutableString string];
  NSArray<CDAstralPlugin *> *plugins = [CDAstral shared].plugins;
  if (!plugins.count)
    [body appendString:@"No imported plugins. Import one from Plugins; "
                       @"its declared permissions show here and in the "
                       @"enable prompt before anything runs."];
  for (CDAstralPlugin *plugin in plugins) {
    [body appendFormat:@"%@ v%@ (%@)\nPermissions: %@\nNetwork hosts: %@\n\n",
        plugin.name, plugin.version,
        plugin.enabled ? @"enabled" : @"disabled",
        plugin.permissions.count
            ? [plugin.permissions componentsJoinedByString:@", "]
            : @"none declared",
        plugin.networkHosts.count
            ? [plugin.networkHosts componentsJoinedByString:@", "]
            : @"none"];
  }
  [self pushInfo:@"Plugin Permissions" body:body];
}

- (void)showDiagnostics {
  [self pushInfo:@"Diagnostics" body:[self diagnosticsText]];
}

- (void)exportSettings {
  NSMutableDictionary *exported = [NSMutableDictionary dictionary];
  NSDictionary *all = NSUserDefaults.standardUserDefaults
                          .dictionaryRepresentation;
  for (NSString *key in all)
    if ([key hasPrefix:@"cordz."]) exported[key] = all[key];
  NSError *error = nil;
  NSData *data = [NSJSONSerialization dataWithJSONObject:exported
                                                 options:NSJSONWritingPrettyPrinted
                                                   error:&error];
  if (!data) {
    CDShowToast(@"Export failed");
    return;
  }
  NSString *path = [NSTemporaryDirectory()
      stringByAppendingPathComponent:@"cordz-settings.json"];
  [data writeToFile:path atomically:YES];
  UIActivityViewController *share = [[UIActivityViewController alloc]
      initWithActivityItems:@[ [NSURL fileURLWithPath:path] ]
      applicationActivities:nil];
  [self presentViewController:share animated:YES completion:nil];
}

- (void)importSettings {
  self.pickerMode = @"settings";
  NSArray<UTType *> *types = @[ UTTypeJSON, UTTypeData ];
  UIDocumentPickerViewController *picker =
      [[UIDocumentPickerViewController alloc]
          initForOpeningContentTypes:types asCopy:YES];
  picker.delegate = self;
  picker.allowsMultipleSelection = NO;
  [self presentViewController:picker animated:YES completion:nil];
}

- (void)applyImportedSettings:(NSURL *)url {
  NSData *data = [NSData dataWithContentsOfURL:url];
  id parsed = data ? [NSJSONSerialization JSONObjectWithData:data
                                                     options:0 error:nil]
                   : nil;
  if (![parsed isKindOfClass:NSDictionary.class]) {
    CDShowToast(@"Import failed: not a Cordz settings file");
    return;
  }
  NSInteger count = 0;
  for (NSString *key in (NSDictionary *)parsed) {
    if (![key hasPrefix:@"cordz."]) continue;
    id value = parsed[key];
    if ([value isKindOfClass:NSString.class] ||
        [value isKindOfClass:NSNumber.class] ||
        [value isKindOfClass:NSArray.class] ||
        [value isKindOfClass:NSDictionary.class]) {
      [NSUserDefaults.standardUserDefaults setObject:value forKey:key];
      count++;
    }
  }
  CDFeaturesApply();
  CDShowToast([NSString stringWithFormat:@"Imported %ld setting(s)",
                                          (long)count]);
  [self rebuild];
}

- (void)resetSettings {
  UIAlertController *alert = [UIAlertController
      alertControllerWithTitle:@"Reset Cordz settings?"
                       message:@"Every Cordz toggle, theme and counter "
                               @"goes back to defaults."
                preferredStyle:UIAlertControllerStyleAlert];
  [alert addAction:[UIAlertAction actionWithTitle:@"Reset"
                                            style:UIAlertActionStyleDestructive
                                          handler:^(__unused UIAlertAction *a) {
    [CDSettings.shared resetAll];
    CDShowToast(@"Cordz settings reset");
    [self rebuild];
  }]];
  [alert addAction:[UIAlertAction actionWithTitle:@"Cancel"
                                            style:UIAlertActionStyleCancel
                                          handler:nil]];
  [self presentViewController:alert animated:YES completion:nil];
}

// --------------------------------------------------------------- plugins

- (UIView *)modRow:(NSDictionary *)mod {
  BOOL implemented = [mod[@"status"] isEqualToString:@"implemented"];
  BOOL partial = [mod[@"status"] isEqualToString:@"partial"];
  BOOL usable = implemented || partial;
  UIStackView *accessory = [UIStackView new];
  accessory.axis = UILayoutConstraintAxisHorizontal;
  accessory.spacing = 10;
  accessory.alignment = UIStackViewAlignmentCenter;
  if ([mod[@"gear"] length]) {
    UIButton *gear = [UIButton buttonWithType:UIButtonTypeCustom];
    [gear setImage:CDSymbol(@"gearshape", 20, UIImageSymbolWeightRegular)
          forState:UIControlStateNormal];
    gear.tintColor = CDGrey(@"#dbdee1");
    gear.accessibilityIdentifier = mod[@"id"];
    [gear.widthAnchor constraintEqualToConstant:32].active = YES;
    [gear.heightAnchor constraintEqualToConstant:32].active = YES;
    [gear addTarget:self action:@selector(openGear:)
        forControlEvents:UIControlEventTouchUpInside];
    [accessory addArrangedSubview:gear];
  }
  [accessory addArrangedSubview:
      [self toggleOn:usable &&
                     [CDSettings.shared modEnabled:mod[@"id"]]
             enabled:usable
          identifier:[@"mod:" stringByAppendingString:mod[@"id"]]]];
  NSString *sub = [NSString stringWithFormat:@"%@\nby %@ · v%@",
      mod[@"description"], mod[@"author"], mod[@"version"]];
  return [self rowIcon:mod[@"icon"] title:mod[@"name"] sub:sub value:nil
             accessory:accessory action:nil identifier:nil
                coming:!usable cordzSection:NO];
}

- (UIView *)importedPluginRow:(CDAstralPlugin *)plugin {
  UIStackView *accessory = [UIStackView new];
  accessory.axis = UILayoutConstraintAxisHorizontal;
  accessory.spacing = 10;
  accessory.alignment = UIStackViewAlignmentCenter;
  UIButton *remove = [UIButton buttonWithType:UIButtonTypeCustom];
  [remove setImage:CDSymbol(@"trash", 20, UIImageSymbolWeightRegular)
          forState:UIControlStateNormal];
  remove.tintColor = CDGrey(@"#fa777c");
  remove.accessibilityIdentifier = plugin.pluginID;
  [remove.widthAnchor constraintEqualToConstant:32].active = YES;
  [remove.heightAnchor constraintEqualToConstant:32].active = YES;
  [remove addTarget:self action:@selector(deleteAstral:)
      forControlEvents:UIControlEventTouchUpInside];
  [accessory addArrangedSubview:remove];
  [accessory addArrangedSubview:
      [self toggleOn:plugin.enabled enabled:YES
          identifier:[@"astral:" stringByAppendingString:plugin.pluginID]]];
  NSString *authors = plugin.authors.count
      ? [plugin.authors componentsJoinedByString:@", "]
      : @"unknown author";
  NSString *sub = [NSString stringWithFormat:
      @"%@\nby %@ · v%@ · Permissions: %@",
      plugin.pluginDescription ?: @"", authors, plugin.version,
      plugin.permissions.count
          ? [plugin.permissions componentsJoinedByString:@", "]
          : @"none declared"];
  return [self rowIcon:@"shippingbox" title:plugin.name
                  sub:sub value:nil accessory:accessory
               action:nil identifier:nil coming:NO
        cordzSection:NO];
}

- (void)buildPlugins {
  [self topBar:@"Plugins"];
  UIButton *importButton = [self roundButton:@"arrow.down.circle"
                                      action:@selector(importPlugin)
                                  identifier:nil];
  UIButton *linkButton = [self roundButton:@"link"
                                    action:@selector(linkPlugin)
                                identifier:nil];
  [self.stack addArrangedSubview:
      [self searchRow:@"Search plugins"
         roundButtons:@[ importButton, linkButton ]]];

  // Installed: imported plugins + enabled built-in mods, right here on
  // the Plugins page (Dieu, beta.9). Real state only: imports come from
  // CDAstral (cordz.astral.plugins), built-ins from cordz.mod.<id>.
  NSMutableArray<UIView *(^)(void)> *installed =
      [NSMutableArray array];
  for (CDAstralPlugin *plugin in [CDAstral shared].plugins) {
    if (![self matches:plugin.name] &&
        ![self matches:plugin.pluginDescription])
      continue;
    [installed addObject:^UIView * {
      return [self importedPluginRow:plugin];
    }];
  }
  for (NSDictionary *mod in [CDData allMods]) {
    if (![CDSettings.shared modEnabled:mod[@"id"]]) continue;
    if (![self matches:mod[@"name"]] &&
        ![self matches:mod[@"description"]])
      continue;
    [installed addObject:^UIView * { return [self modRow:mod]; }];
  }
  [self.stack addArrangedSubview:[self sectionLabel:@"Installed"]];
  if (installed.count) {
    UIStackView *card = [self cardStack];
    [self scheduleBuilders:installed chunk:10 apply:^(UIView *row) {
      [self appendRow:row toCardStack:card];
    }];
  } else if (self.query.length) {
    [self note:@"No installed plugins match your search."];
  } else {
    [self note:@"No plugins installed yet. Get one from Marketplace, or "
               @"import a plugin .zip or folder from Files."];
    UIStackView *actions = [UIStackView new];
    actions.axis = UILayoutConstraintAxisHorizontal;
    actions.spacing = 10;
    actions.distribution = UIStackViewDistributionFillEqually;
    [actions addArrangedSubview:[self quickCard:@"Browse Marketplace"
        icon:@"storefront" action:@selector(openPage:)
        identifier:@"marketplace"]];
    [actions addArrangedSubview:[self quickCard:@"Import Plugin"
        icon:@"arrow.down.circle" action:@selector(importPlugin)
        identifier:nil]];
    [self.stack addArrangedSubview:actions];
  }

  [self.stack addArrangedSubview:[self sectionLabel:@"Built-in mods"]];
  NSString *headerTitle = [NSString stringWithFormat:@"%lu built-in mods",
      (unsigned long)[CDData allMods].count];
  NSString *headerSub = [NSString stringWithFormat:
      @"%lu working, %lu partial, %lu coming. All default off.",
      (unsigned long)[CDData implementedCount],
      (unsigned long)[CDData partialCount],
      (unsigned long)[CDData comingCount]];
  UIStackView *builtinCard = [self cardStack];
  [self appendRow:[self rowIcon:@"puzzlepiece.extension"
      title:headerTitle sub:headerSub value:nil
      accessory:[self chevron] action:@selector(toggleBuiltin)
      identifier:nil coming:NO cordzSection:NO]
      toCardStack:builtinCard];
  BOOL expanded = self.builtinExpanded || self.query.length > 0;
  if (expanded) {
    NSMutableArray<UIView *(^)(void)> *rows = [NSMutableArray array];
    for (NSDictionary *mod in [CDData allMods]) {
      if (![self matches:mod[@"name"]] &&
          ![self matches:mod[@"description"]])
        continue;
      [rows addObject:^UIView * { return [self modRow:mod]; }];
    }
    if (!rows.count)
      [self appendRow:[self rowIcon:@"magnifyingglass"
          title:@"No built-in mods match your search" sub:nil value:nil
          accessory:nil action:nil identifier:nil coming:NO
          cordzSection:NO]
          toCardStack:builtinCard];
    else
      [self scheduleBuilders:rows chunk:10 apply:^(UIView *row) {
        [self appendRow:row toCardStack:builtinCard];
      }];
  }
}

- (void)toggleBuiltin {
  self.builtinExpanded = !self.builtinExpanded;
  [self rebuild];
}

- (void)linkPlugin {
  [self note:@"Link import is coming in a later beta. Use the download "
             @"button to import a plugin .zip or folder from Files; its "
             @"permissions show before anything runs."];
}

- (CDAstralPlugin *)astralPluginWithID:(NSString *)pluginID {
  for (CDAstralPlugin *plugin in [CDAstral shared].plugins)
    if ([plugin.pluginID isEqualToString:pluginID]) return plugin;
  return nil;
}

- (void)deleteAstral:(UIButton *)sender {
  CDAstralPlugin *plugin =
      [self astralPluginWithID:sender.accessibilityIdentifier];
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
  self.pickerMode = @"plugin";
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
  if ([self.pickerMode isEqualToString:@"settings"]) {
    [self applyImportedSettings:url];
    return;
  }
  if ([self.pickerMode isEqualToString:@"theme"]) {
    [self applyImportedTheme:url];
    return;
  }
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
        CDShowToast(plugin.enabled
            ? @"Plugin enabled"
            : @"Plugin could not start. See Diagnostics.");
      } else {
        CDShowToast(@"Plugin imported, left disabled");
      }
      [self rebuild];
    }];
  }];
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
      [modID isEqualToString:@"edit-users"] ||
      [modID isEqualToString:@"chat-filter"] ||
      [modID isEqualToString:@"edit-channels"] ||
      [modID isEqualToString:@"edit-roles"]) {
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
    return;
  }
  if ([mod[@"gear"] length]) {
    CDTextEditorViewController *editor = [CDTextEditorViewController new];
    editor.title = mod[@"name"];
    editor.hint = mod[@"gear"];
    editor.storageKey = [NSString stringWithFormat:@"cordz.mod.%@.rules", modID];
    [self.navigationController pushViewController:editor animated:YES];
  }
}

// ---------------------------------------------------------------- design

- (UIView *)chipBar:(NSArray<NSString *> *)chips active:(NSString *)active
             action:(SEL)action {
  UIView *bar = [UIView new];
  bar.backgroundColor = CDPillColor();
  bar.layer.cornerRadius = 12;
  bar.layer.borderWidth = 1;
  bar.layer.borderColor = CDBorderColor().CGColor;
  UIStackView *inner = [UIStackView new];
  inner.axis = UILayoutConstraintAxisHorizontal;
  inner.spacing = 0;
  inner.distribution = UIStackViewDistributionFillEqually;
  inner.translatesAutoresizingMaskIntoConstraints = NO;
  [bar addSubview:inner];
  [NSLayoutConstraint activateConstraints:@[
    [inner.topAnchor constraintEqualToAnchor:bar.topAnchor constant:4],
    [inner.bottomAnchor constraintEqualToAnchor:bar.bottomAnchor constant:-4],
    [inner.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:4],
    [inner.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor constant:-4],
  ]];
  for (NSString *chip in chips) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    [button setTitle:chip forState:UIControlStateNormal];
    BOOL isActive = [chip isEqualToString:active];
    button.backgroundColor = isActive ? CDPressedColor()
                                      : UIColor.clearColor;
    [button setTitleColor:isActive ? UIColor.whiteColor : CDMutedColor()
                 forState:UIControlStateNormal];
    button.layer.cornerRadius = 9;
    button.titleLabel.font =
        [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold];
    button.accessibilityIdentifier = chip;
    [button.heightAnchor constraintEqualToConstant:38].active = YES;
    [button addTarget:self action:action
        forControlEvents:UIControlEventTouchUpInside];
    [inner addArrangedSubview:button];
  }
  return bar;
}

- (void)pickDesignChip:(UIButton *)sender {
  self.designChip = sender.accessibilityIdentifier;
  [self rebuild];
}

- (UIButton *)applyButton:(NSString *)title applied:(BOOL)applied
               identifier:(NSString *)identifier action:(SEL)action {
  UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
  [button setTitle:title forState:UIControlStateNormal];
  button.backgroundColor = applied ? CDPressedColor() : CDBlurpleColor();
  [button setTitleColor:applied ? CDGrey(@"#dbdee1") : UIColor.whiteColor
               forState:UIControlStateNormal];
  button.layer.cornerRadius = 10;
  button.titleLabel.font =
      [UIFont systemFontOfSize:14 weight:UIFontWeightBold];
  button.accessibilityIdentifier = identifier;
  button.enabled = !applied;
  // Fixed compact width, right-aligned: never stretches with name length.
  [button.widthAnchor constraintEqualToConstant:96].active = YES;
  [button.heightAnchor constraintEqualToConstant:36].active = YES;
  [button setContentHuggingPriority:UILayoutPriorityRequired
                            forAxis:UILayoutConstraintAxisHorizontal];
  [button setContentCompressionResistancePriority:UILayoutPriorityRequired
                                          forAxis:UILayoutConstraintAxisHorizontal];
  if (action)
    [button addTarget:self action:action
        forControlEvents:UIControlEventTouchUpInside];
  return button;
}

- (void)applyTheme:(UIButton *)sender {
  NSString *name = sender.accessibilityIdentifier;
  if ([name hasPrefix:@"theme:"]) name = [name substringFromIndex:6];
  CDSettings.shared.themeName = name;
  [CDSettings.shared setModEnabled:![name isEqualToString:@"Discord"]
                             forID:@"client-theme"];
  // Live apply: Discord + Settings + cordz section recolor now,
  // incrementally. No exit or relaunch needed, ever, for themes.
  CDFeaturesApplyThemeNow();
  CDShowToast([NSString stringWithFormat:@"%@ applied", name]);
  [self rebuild];
}

// Customize theme: pick an accent color, Cordz derives the rest of
// the palette from it (Rust core) and applies live. Same behavior
// shape as astral's on-phone Customize; original implementation.
- (void)customizeTheme {
  UIColorPickerViewController *picker = [UIColorPickerViewController new];
  picker.delegate = self;
  picker.supportsAlpha = NO;
  picker.selectedColor = CDSettings.shared.accentColor;
  picker.title = @"Theme accent";
  [self presentViewController:picker animated:YES completion:nil];
}

- (void)colorPickerViewControllerDidFinish:
    (UIColorPickerViewController *)viewController {
  CGFloat r, g, b, a;
  if (![viewController.selectedColor getRed:&r green:&g blue:&b alpha:&a])
    return;
  NSString *hex = [NSString stringWithFormat:@"#%02x%02x%02x",
      (int)round(r * 255), (int)round(g * 255), (int)round(b * 255)];
  [CDSettings.shared setString:hex forKey:@"cordz.design.customAccent"];
  // Keep the current surfaces unless the user imported their own.
  if (![CDSettings.shared stringForKey:@"cordz.design.customBg"].length) {
    [CDSettings.shared setString:@"#0b0b10" forKey:@"cordz.design.customBg"];
    [CDSettings.shared setString:@"#17161a" forKey:@"cordz.design.customCard"];
  }
  CDSettings.shared.themeName = @"Custom";
  [CDSettings.shared setModEnabled:YES forID:@"client-theme"];
  CDFeaturesApplyThemeNow();
  CDShowToast(@"Custom theme applied");
  [self rebuild];
}

// Import Theme: a .css / .json / .toml theme file. Cordz reads its
// color values (CSS variables, tint/accent keys, or plain hexes) and
// builds a Custom theme from them. Remote @import-only files are
// refused, nothing is downloaded.
- (void)importTheme {
  self.pickerMode = @"theme";
  NSArray<UTType *> *types = @[ UTTypeData, UTTypeText, UTTypeJSON ];
  UIDocumentPickerViewController *picker =
      [[UIDocumentPickerViewController alloc]
          initForOpeningContentTypes:types asCopy:YES];
  picker.delegate = self;
  picker.allowsMultipleSelection = NO;
  [self presentViewController:picker animated:YES completion:nil];
}

- (void)applyImportedTheme:(NSURL *)url {
  BOOL scoped = [url startAccessingSecurityScopedResource];
  NSString *text = [NSString stringWithContentsOfURL:url
                                            encoding:NSUTF8StringEncoding
                                               error:nil];
  if (scoped) [url stopAccessingSecurityScopedResource];
  if (!text.length) {
    CDShowToast(@"That theme file could not be read");
    return;
  }
  if ([text containsString:@"@import"] &&
      ![text containsString:@"--"]) {
    CDShowToast(@"That theme only imports a remote file. "
                @"Download the full theme and import it instead.");
    return;
  }
  // Named values first, in the order theme authors declare them.
  NSArray<NSString *> *accentKeys = @[
    @"--brand-experiment", @"--accent", @"accent", @"tint", @"--text-link" ];
  NSArray<NSString *> *bgKeys = @[
    @"--background-primary", @"--background", @"background" ];
  NSArray<NSString *> *cardKeys = @[
    @"--background-secondary", @"--background-tertiary", @"card",
    @"--channeltextarea-background" ];
  NSRegularExpression *hexRegex = [NSRegularExpression
      regularExpressionWithPattern:@"#[0-9a-fA-F]{6}" options:0 error:nil];
  NSString *(^valueForKeys)(NSArray<NSString *> *) =
      ^NSString *(NSArray<NSString *> *keys) {
    for (NSString *key in keys) {
      NSRange keyRange = [text rangeOfString:key];
      if (keyRange.location == NSNotFound) continue;
      NSRange rest = NSMakeRange(NSMaxRange(keyRange),
          MIN((NSUInteger)80, text.length - NSMaxRange(keyRange)));
      NSTextCheckingResult *match =
          [hexRegex firstMatchInString:text options:0 range:rest];
      if (match) return [text substringWithRange:match.range];
    }
    return nil;
  };
  NSString *accent = valueForKeys(accentKeys);
  NSString *bg = valueForKeys(bgKeys);
  NSString *card = valueForKeys(cardKeys);
  if (!accent) {
    // Fall back to the first hex colors in the file.
    NSMutableArray<NSString *> *hexes = [NSMutableArray array];
    for (NSTextCheckingResult *match in
         [hexRegex matchesInString:text options:0
                             range:NSMakeRange(0, text.length)]) {
      NSString *hex = [text substringWithRange:match.range];
      if (![hexes containsObject:hex]) [hexes addObject:hex];
      if (hexes.count >= 3) break;
    }
    if (hexes.count) accent = hexes[0];
    if (hexes.count > 1 && !bg) bg = hexes[1];
    if (hexes.count > 2 && !card) card = hexes[2];
  }
  if (!accent) {
    CDShowToast(@"No colors found in that theme file");
    return;
  }
  [CDSettings.shared setString:accent forKey:@"cordz.design.customAccent"];
  [CDSettings.shared setString:bg ?: @"#0b0b10"
                        forKey:@"cordz.design.customBg"];
  [CDSettings.shared setString:card ?: @"#17161a"
                        forKey:@"cordz.design.customCard"];
  CDSettings.shared.themeName = @"Custom";
  [CDSettings.shared setModEnabled:YES forID:@"client-theme"];
  CDFeaturesApplyThemeNow();
  CDShowToast(@"Imported theme applied");
  [self rebuild];
}

- (void)designComing:(UIButton *)sender {
  [self note:[NSString stringWithFormat:
      @"%@ is coming in a later beta. Imported astral packs will land "
      @"here with Apply / Applied, like themes.",
      sender.accessibilityIdentifier ?: @"That"]];
}

- (UIView *)themeRow:(NSArray<NSString *> *)theme
              current:(NSString *)current {
  BOOL isApplied = [current isEqualToString:theme[0]];
  UIView *swatch = [UIView new];
  swatch.backgroundColor = [CDSettings colorFromHex:theme[1]];
  swatch.layer.cornerRadius = 10;
  [swatch.widthAnchor constraintEqualToConstant:40].active = YES;
  [swatch.heightAnchor constraintEqualToConstant:40].active = YES;
  [swatch setContentHuggingPriority:UILayoutPriorityRequired
                            forAxis:UILayoutConstraintAxisHorizontal];
  UIStackView *rowInner = [UIStackView new];
  rowInner.axis = UILayoutConstraintAxisHorizontal;
  rowInner.spacing = 12;
  rowInner.alignment = UIStackViewAlignmentCenter;
  rowInner.translatesAutoresizingMaskIntoConstraints = NO;
  UIView *row = [UIView new];
  [row addSubview:rowInner];
  [NSLayoutConstraint activateConstraints:@[
    [rowInner.topAnchor constraintEqualToAnchor:row.topAnchor constant:8],
    [rowInner.bottomAnchor constraintEqualToAnchor:row.bottomAnchor constant:-8],
    [rowInner.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:16],
    [rowInner.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-16],
    [row.heightAnchor constraintGreaterThanOrEqualToConstant:64],
  ]];
  [rowInner addArrangedSubview:swatch];
  UIStackView *texts = [UIStackView new];
  texts.axis = UILayoutConstraintAxisVertical;
  texts.spacing = 2;
  [texts setContentHuggingPriority:UILayoutPriorityDefaultLow
                           forAxis:UILayoutConstraintAxisHorizontal];
  [texts setContentCompressionResistancePriority:UILayoutPriorityDefaultLow
                                         forAxis:UILayoutConstraintAxisHorizontal];
  UILabel *nameLabel = [self label:theme[0] size:16.5
                            weight:UIFontWeightRegular
                             color:UIColor.whiteColor];
  nameLabel.numberOfLines = 1;
  nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
  [texts addArrangedSubview:nameLabel];
  if (theme.count > 4) {
    UILabel *authorLabel = [self label:theme[4] size:13.5
                                weight:UIFontWeightRegular
                                 color:CDMutedColor()];
    authorLabel.numberOfLines = 1;
    authorLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [texts addArrangedSubview:authorLabel];
  }
  [rowInner addArrangedSubview:texts];
  [rowInner addArrangedSubview:
      [self applyButton:isApplied ? @"Applied" : @"Apply"
                applied:isApplied identifier:theme[0]
                 action:@selector(applyTheme:)]];
  return row;
}

- (void)buildDesign {
  [self topBar:@"Design"];
  UIButton *importButton = [self roundButton:@"arrow.down.circle"
                                      action:@selector(importTheme)
                                  identifier:@"Import"];
  [self.stack addArrangedSubview:
      [self searchRow:@"Search design" roundButtons:@[ importButton ]]];
  [self.stack addArrangedSubview:
      [self chipBar:@[ @"Themes", @"Icons", @"Emoji", @"Fonts" ]
             active:self.designChip action:@selector(pickDesignChip:)]];
  [self.stack addArrangedSubview:
      [self chipBar:@[ @"Sounds", @"Shaders", @"Bundles" ]
             active:self.designChip action:@selector(pickDesignChip:)]];

  if (![self.designChip isEqualToString:@"Themes"]) {
    [self.stack addArrangedSubview:[self cardWithRows:@[
      [self rowIcon:@"paintpalette"
              title:[NSString stringWithFormat:@"%@ packs", self.designChip]
                sub:@"Coming in a later beta, with Apply / Applied like themes."
              value:nil accessory:nil action:nil identifier:nil
             coming:YES cordzSection:NO],
    ]]];
    return;
  }

  // Current theme card (mockup: Discord card with Applied pill).
  NSString *current = CDSettings.shared.themeName;
  NSString *credit = @"Cordz";
  for (NSArray<NSString *> *theme in [CDSettings themes])
    if ([theme[0] isEqualToString:current] && theme.count > 4)
      credit = theme[4];
  UIView *themeCard = [UIView new];
  themeCard.backgroundColor = CDCardColor();
  themeCard.layer.cornerRadius = 20;
  UIStackView *themeInner = [UIStackView new];
  themeInner.axis = UILayoutConstraintAxisVertical;
  themeInner.spacing = 10;
  themeInner.translatesAutoresizingMaskIntoConstraints = NO;
  [themeCard addSubview:themeInner];
  [NSLayoutConstraint activateConstraints:@[
    [themeInner.topAnchor constraintEqualToAnchor:themeCard.topAnchor constant:16],
    [themeInner.bottomAnchor constraintEqualToAnchor:themeCard.bottomAnchor constant:-16],
    [themeInner.leadingAnchor constraintEqualToAnchor:themeCard.leadingAnchor constant:16],
    [themeInner.trailingAnchor constraintEqualToAnchor:themeCard.trailingAnchor constant:-16],
  ]];
  UIStackView *themeTop = [UIStackView new];
  themeTop.axis = UILayoutConstraintAxisHorizontal;
  themeTop.spacing = 14;
  themeTop.alignment = UIStackViewAlignmentCenter;
  [themeTop addArrangedSubview:[self plainIcon:@"paintpalette"
                               cordzSection:NO]];
  [themeTop addArrangedSubview:[self label:current size:17
                                    weight:UIFontWeightBold
                                     color:UIColor.whiteColor]];
  UIView *spacer = [UIView new];
  [spacer setContentHuggingPriority:UILayoutPriorityDefaultLow
                            forAxis:UILayoutConstraintAxisHorizontal];
  [themeTop addArrangedSubview:spacer];
  UILabel *applied = [self label:@"Applied" size:12
                          weight:UIFontWeightBold color:UIColor.whiteColor];
  applied.textAlignment = NSTextAlignmentCenter;
  applied.backgroundColor = CDBlurpleColor();
  applied.layer.cornerRadius = 12;
  applied.clipsToBounds = YES;
  [applied.widthAnchor constraintEqualToConstant:76].active = YES;
  [applied.heightAnchor constraintEqualToConstant:24].active = YES;
  [themeTop addArrangedSubview:applied];
  [themeInner addArrangedSubview:themeTop];
  [themeInner addArrangedSubview:
      [self label:[NSString stringWithFormat:
          @"%@. Recolours all of Discord right away. "
          @"Pick Discord to restore the original.", credit]
             size:14.5 weight:UIFontWeightRegular
            color:CDMutedColor()]];
  [self.stack addArrangedSubview:themeCard];

  NSMutableArray *rows = [NSMutableArray array];
  [rows addObject:[self rowIcon:@"paintpalette" title:@"Customize theme"
      sub:@"Pick an accent color. The rest of the theme follows it."
      value:nil accessory:[self chevron] action:@selector(customizeTheme)
      identifier:@"Customize theme" coming:NO cordzSection:NO]];
  [rows addObject:[self rowIcon:@"arrow.down.circle" title:@"Import Theme"
      sub:@"A .css, .json or .toml theme file from Files."
      value:nil accessory:[self chevron] action:@selector(importTheme)
      identifier:@"Import Theme" coming:NO cordzSection:NO]];
  [rows addObject:[self rowIcon:@"sun.max" title:@"Day and Night Themes"
      sub:@"Switches between your day and night themes."
      value:nil accessory:[self toggleOn:NO enabled:NO identifier:nil]
      action:nil identifier:nil coming:YES cordzSection:NO]];
  [rows addObject:[self rowIcon:@"iphone" title:@"Follow Light and Dark Mode"
      sub:@"Day theme in light mode, night theme in dark mode."
      value:nil accessory:[self toggleOn:NO enabled:NO identifier:nil]
      action:nil identifier:nil coming:YES cordzSection:NO]];
  [rows addObject:[self rowIcon:@"sunrise" title:@"Follow Sunrise and Sunset"
      sub:@"Switches at sunrise and sunset in your time zone."
      value:nil accessory:[self toggleOn:NO enabled:NO identifier:nil]
      action:nil identifier:nil coming:YES cordzSection:NO]];
  [rows addObject:[self rowIcon:@"drop" title:@"Liquid Glass"
      sub:@"Apple glass for the tab bar, voice controls and sheets."
      value:nil accessory:[self toggleOn:NO enabled:NO identifier:nil]
      action:nil identifier:nil coming:YES cordzSection:NO]];
  [rows addObject:[self rowIcon:@"wand.and.stars" title:@"Your Changes"
      sub:@"Hide, resize or recolor parts of Discord."
      value:nil accessory:nil action:@selector(designComing:)
      identifier:@"Your Changes" coming:YES cordzSection:NO]];
  [self.stack addArrangedSubview:[self cardWithRows:rows]];

  [self.stack addArrangedSubview:[self sectionLabel:@"All themes"]];
  NSMutableArray<UIView *(^)(void)> *themeBuilders =
      [NSMutableArray array];
  for (NSArray<NSString *> *theme in [CDSettings themes]) {
    if (![self matches:theme[0]]) continue;
    [themeBuilders addObject:^UIView * {
      return [self themeRow:theme current:current];
    }];
  }
  if (themeBuilders.count) {
    UIStackView *themeCardStack = [self cardStack];
    [self scheduleBuilders:themeBuilders chunk:8 apply:^(UIView *row) {
      [self appendRow:row toCardStack:themeCardStack];
    }];
  } else
    [self note:@"No themes match your search."];
}

// ----------------------------------------------------------- marketplace
// Built-in catalog only. Get enables a built-in mod / applies a theme.
// Icons/Emoji/Fonts/Sounds/Shaders/Bundles cards are Coming until packs
// are real; their Get buttons stay disabled and labeled.

- (void)pickMarketChip:(UIButton *)sender {
  self.marketChip = sender.accessibilityIdentifier;
  [self rebuild];
}

- (void)marketGet:(UIButton *)sender {
  NSString *identifier = sender.accessibilityIdentifier ?: @"";
  if ([identifier hasPrefix:@"mod:"]) {
    NSString *modID = [identifier substringFromIndex:4];
    BOOL on = ![CDSettings.shared modEnabled:modID];
    [CDSettings.shared setModEnabled:on forID:modID];
    CDModsOnToggle(modID, on);
    CDFeaturesApply();
    // Update just this card; rebuilding the whole grid per tap lagged.
    [sender setTitle:on ? @"Installed" : @"Get"
            forState:UIControlStateNormal];
    sender.backgroundColor = on ? CDPressedColor() : CDBlurpleColor();
    [sender setTitleColor:on ? CDGrey(@"#dbdee1") : UIColor.whiteColor
                 forState:UIControlStateNormal];
  } else if ([identifier hasPrefix:@"theme:"]) {
    [self applyTheme:sender];
  }
}

- (UIView *)marketCardIcon:(NSString *)icon name:(NSString *)name
                      desc:(NSString *)desc identifier:(NSString *)identifier
                 installed:(BOOL)installed coming:(BOOL)coming {
  UIView *card = [UIView new];
  card.backgroundColor = CDCardColor();
  card.layer.cornerRadius = 20;
  UIStackView *inner = [UIStackView new];
  inner.axis = UILayoutConstraintAxisVertical;
  inner.spacing = 8;
  inner.translatesAutoresizingMaskIntoConstraints = NO;
  [card addSubview:inner];
  [NSLayoutConstraint activateConstraints:@[
    [inner.topAnchor constraintEqualToAnchor:card.topAnchor constant:14],
    [inner.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-14],
    [inner.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:14],
    [inner.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-14],
  ]];
  UIImageView *image = [[UIImageView alloc]
      initWithImage:CDSymbol(icon, 28, UIImageSymbolWeightRegular)];
  image.tintColor = UIColor.whiteColor;
  image.contentMode = UIViewContentModeScaleAspectFit;
  [image.widthAnchor constraintEqualToConstant:32].active = YES;
  [image.heightAnchor constraintEqualToConstant:32].active = YES;
  UIStackView *iconRow = [UIStackView new];
  iconRow.axis = UILayoutConstraintAxisHorizontal;
  iconRow.alignment = UIStackViewAlignmentCenter;
  [iconRow addArrangedSubview:image];
  UIView *spacer = [UIView new];
  [spacer setContentHuggingPriority:UILayoutPriorityDefaultLow
                            forAxis:UILayoutConstraintAxisHorizontal];
  [iconRow addArrangedSubview:spacer];
  if (coming) [iconRow addArrangedSubview:[self comingPill]];
  [inner addArrangedSubview:iconRow];
  [inner addArrangedSubview:[self label:name size:15.5
                                 weight:UIFontWeightBold
                                  color:UIColor.whiteColor]];
  UILabel *descLabel = [self label:desc size:13
                            weight:UIFontWeightRegular
                             color:CDMutedColor()];
  [descLabel setContentHuggingPriority:UILayoutPriorityDefaultLow
                               forAxis:UILayoutConstraintAxisVertical];
  [inner addArrangedSubview:descLabel];
  UIButton *get = [UIButton buttonWithType:UIButtonTypeCustom];
  [get setTitle:coming ? @"Coming" : (installed ? @"Installed" : @"Get")
       forState:UIControlStateNormal];
  get.backgroundColor = (installed || coming) ? CDPressedColor()
                                               : CDBlurpleColor();
  [get setTitleColor:(installed || coming) ? CDGrey(@"#dbdee1")
                                           : UIColor.whiteColor
            forState:UIControlStateNormal];
  get.layer.cornerRadius = 10;
  get.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
  get.accessibilityIdentifier = identifier;
  get.enabled = !coming;
  [get.heightAnchor constraintEqualToConstant:38].active = YES;
  if (!coming)
    [get addTarget:self action:@selector(marketGet:)
        forControlEvents:UIControlEventTouchUpInside];
  [inner addArrangedSubview:get];
  return card;
}

- (void)addMarketGrid:(NSArray<UIView *(^)(void)> *)builders {
  if (!builders.count) {
    [self note:@"No addons match your search."];
    return;
  }
  // Cards build in batches of 8 so opening Marketplace never freezes
  // on 109 eagerly-built cards.
  __block UIView *pending = nil;
  __block BOOL hasPending = NO;
  [self scheduleBuilders:builders chunk:8 apply:^(UIView *card) {
    if (!hasPending) {
      pending = card;
      hasPending = YES;
      return;
    }
    UIStackView *row = [UIStackView new];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.spacing = 10;
    row.distribution = UIStackViewDistributionFillEqually;
    row.alignment = UIStackViewAlignmentFill;
    [row addArrangedSubview:pending];
    [row addArrangedSubview:card];
    [self.stack addArrangedSubview:row];
    pending = nil;
    hasPending = NO;
  } done:^{
    if (!hasPending) return;
    UIStackView *row = [UIStackView new];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.spacing = 10;
    row.distribution = UIStackViewDistributionFillEqually;
    row.alignment = UIStackViewAlignmentFill;
    [row addArrangedSubview:pending];
    [row addArrangedSubview:[UIView new]];
    [self.stack addArrangedSubview:row];
    pending = nil;
    hasPending = NO;
  }];
}

- (void)buildMarketplace {
  [self topBar:@"Marketplace"];
  [self.stack addArrangedSubview:
      [self searchRow:@"Search addons" roundButtons:@[]]];

  // Horizontal scrolling chips.
  UIScrollView *chipScroll = [UIScrollView new];
  chipScroll.showsHorizontalScrollIndicator = NO;
  [chipScroll.heightAnchor constraintEqualToConstant:42].active = YES;
  UIStackView *chips = [UIStackView new];
  chips.axis = UILayoutConstraintAxisHorizontal;
  chips.spacing = 8;
  chips.translatesAutoresizingMaskIntoConstraints = NO;
  [chipScroll addSubview:chips];
  [NSLayoutConstraint activateConstraints:@[
    [chips.topAnchor constraintEqualToAnchor:chipScroll.topAnchor],
    [chips.bottomAnchor constraintEqualToAnchor:chipScroll.bottomAnchor],
    [chips.leadingAnchor constraintEqualToAnchor:chipScroll.leadingAnchor],
    [chips.trailingAnchor constraintEqualToAnchor:chipScroll.trailingAnchor],
    [chips.heightAnchor constraintEqualToAnchor:chipScroll.heightAnchor],
  ]];
  for (NSString *chip in @[ @"Plugins", @"Themes", @"Icons", @"Emoji",
                            @"Fonts", @"Sounds", @"Shaders", @"Bundles" ]) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    UIButtonConfiguration *chipConfig =
        [UIButtonConfiguration plainButtonConfiguration];
    chipConfig.contentInsets =
        NSDirectionalEdgeInsetsMake(0, 16, 0, 16);
    button.configuration = chipConfig;
    [button setTitle:chip forState:UIControlStateNormal];
    BOOL active = [chip isEqualToString:self.marketChip];
    button.backgroundColor = active ? CDBlurpleColor() : CDCardColor();
    [button setTitleColor:active ? UIColor.whiteColor : CDMutedColor()
                 forState:UIControlStateNormal];
    button.layer.cornerRadius = 19;
    button.titleLabel.font =
        [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold];
    button.accessibilityIdentifier = chip;
    [button.heightAnchor constraintEqualToConstant:38].active = YES;
    [button addTarget:self action:@selector(pickMarketChip:)
        forControlEvents:UIControlEventTouchUpInside];
    [chips addArrangedSubview:button];
  }
  [self.stack addArrangedSubview:chipScroll];

  NSMutableArray<UIView *(^)(void)> *cards = [NSMutableArray array];
  if ([self.marketChip isEqualToString:@"Plugins"]) {
    for (NSDictionary *mod in [CDData allMods]) {
      if (![self matches:mod[@"name"]] &&
          ![self matches:mod[@"description"]])
        continue;
      BOOL usable = ![mod[@"status"] isEqualToString:@"coming"];
      [cards addObject:^UIView * {
        return [self marketCardIcon:mod[@"icon"] name:mod[@"name"]
            desc:mod[@"description"]
            identifier:[@"mod:" stringByAppendingString:mod[@"id"]]
            installed:usable &&
                      [CDSettings.shared modEnabled:mod[@"id"]]
            coming:!usable];
      }];
    }
  } else if ([self.marketChip isEqualToString:@"Themes"]) {
    for (NSArray<NSString *> *theme in [CDSettings themes]) {
      if (![self matches:theme[0]]) continue;
      NSString *desc = theme.count > 4 ? theme[4] : @"Cordz theme";
      [cards addObject:^UIView * {
        return [self marketCardIcon:@"paintpalette" name:theme[0]
            desc:[desc stringByAppendingString:@". Applies right away."]
            identifier:[@"theme:" stringByAppendingString:theme[0]]
            installed:[CDSettings.shared.themeName isEqualToString:theme[0]]
            coming:NO];
      }];
    }
  } else {
    NSDictionary *packs = @{
      @"Icons" : @[
        @[ @"sparkles", @"Liquid Glass",
           @"A glassy Cordz icon that matches iOS 26." ],
        @[ @"powerplug.fill", @"Cordz Plug", @"Grey plug on near-black." ],
      ],
      @"Emoji" : @[
        @[ @"face.smiling", @"Fluent",
           @"Flat, rounded emoji in the Fluent style." ],
        @[ @"face.smiling", @"System", @"Your iPhone emoji set, untouched." ],
      ],
      @"Fonts" : @[
        @[ @"textformat", @"Avenir Next",
           @"Clean geometric text across Discord." ],
        @[ @"textformat", @"Rounded", @"SF Rounded everywhere." ],
      ],
      @"Sounds" : @[
        @[ @"music.note", @"Soft Bells",
           @"Gentle bell chimes for messages and calls." ],
      ],
      @"Shaders" : @[
        @[ @"square.3.layers.3d", @"Glass Blur",
           @"Frosted glass behind sheets and menus." ],
      ],
      @"Bundles" : @[
        @[ @"wand.and.stars", @"Campfire",
           @"Warm amber colours, Avenir Next text and soft bell chimes, "
           @"together in one tap." ],
        @[ @"wand.and.stars", @"Cordz Starter",
           @"Cordz Pink theme, plug icon and rounded font in one tap." ],
      ],
    };
    for (NSArray *pack in packs[self.marketChip] ?: @[]) {
      if (![self matches:pack[1]]) continue;
      [cards addObject:^UIView * {
        return [self marketCardIcon:pack[0] name:pack[1]
            desc:pack[2] identifier:nil installed:NO coming:YES];
      }];
    }
  }
  [self addMarketGrid:cards];
}

// --------------------------------------------------------------- updates

- (void)replayWhatsNew {
  [CDMenuViewController presentWhatsNewFrom:self];
}

- (NSString *)todayLine {
  NSDateFormatter *formatter = [NSDateFormatter new];
  formatter.dateFormat = @"yyyy-MM-dd";
  return [NSString stringWithFormat:@"Checked %@",
      [formatter stringFromDate:[NSDate date]]];
}

- (void)checkUpdates {
  self.checkedLine = [self todayLine];
  CDShowToast(@"No in-app updater yet. New betas ship through CircleCI "
              @"artifacts and ESign.");
  [self rebuild];
}

- (void)buildUpdates {
  [self topBar:@"Updates"];
  if (!self.checkedLine) self.checkedLine = [self todayLine];

  UIStackView *hero = [UIStackView new];
  hero.axis = UILayoutConstraintAxisVertical;
  hero.spacing = 6;
  hero.alignment = UIStackViewAlignmentCenter;
  UIView *outer = [UIView new];
  outer.backgroundColor = [CDGrey(@"#23a55a") colorWithAlphaComponent:0.18];
  outer.layer.cornerRadius = 32;
  [outer.widthAnchor constraintEqualToConstant:64].active = YES;
  [outer.heightAnchor constraintEqualToConstant:64].active = YES;
  UIView *innerCircle = [UIView new];
  innerCircle.backgroundColor = CDGrey(@"#23a55a");
  innerCircle.layer.cornerRadius = 22;
  innerCircle.translatesAutoresizingMaskIntoConstraints = NO;
  [outer addSubview:innerCircle];
  UIImageView *check = [[UIImageView alloc]
      initWithImage:CDSymbol(@"checkmark", 22, UIImageSymbolWeightBold)];
  check.tintColor = UIColor.whiteColor;
  check.translatesAutoresizingMaskIntoConstraints = NO;
  [innerCircle addSubview:check];
  [NSLayoutConstraint activateConstraints:@[
    [innerCircle.widthAnchor constraintEqualToConstant:44],
    [innerCircle.heightAnchor constraintEqualToConstant:44],
    [innerCircle.centerXAnchor constraintEqualToAnchor:outer.centerXAnchor],
    [innerCircle.centerYAnchor constraintEqualToAnchor:outer.centerYAnchor],
    [check.centerXAnchor constraintEqualToAnchor:innerCircle.centerXAnchor],
    [check.centerYAnchor constraintEqualToAnchor:innerCircle.centerYAnchor],
  ]];
  [hero addArrangedSubview:outer];
  [hero addArrangedSubview:[self label:@"Everything Is Up to Date" size:20
                                weight:UIFontWeightBold
                                 color:UIColor.whiteColor]];
  [hero addArrangedSubview:[self label:self.checkedLine size:14.5
                                weight:UIFontWeightRegular
                                 color:CDMutedColor()]];
  [self.stack addArrangedSubview:hero];

  UIStackView *quick = [UIStackView new];
  quick.axis = UILayoutConstraintAxisHorizontal;
  quick.spacing = 10;
  quick.distribution = UIStackViewDistributionFillEqually;
  [quick addArrangedSubview:[self quickCard:@"Check for Updates"
                                       icon:@"arrow.triangle.2.circlepath"
                                     action:@selector(checkUpdates)
                                 identifier:nil]];
  [quick addArrangedSubview:[self quickCard:@"What's New" icon:@"bell"
                                     action:@selector(replayWhatsNew)
                                 identifier:nil]];
  [self.stack addArrangedSubview:quick];

  [self.stack addArrangedSubview:[self sectionLabel:@"Installed"]];
  [self.stack addArrangedSubview:[self cardWithRows:@[
    [self rowIcon:@"sparkles" title:@"cordz" sub:nil
            value:[NSString stringWithFormat:@"v%@", CDVersion]
        accessory:nil action:nil identifier:nil coming:NO
     cordzSection:NO],
    [self rowIcon:@"message" title:@"Discord"
              sub:@"Installed beside Cordz" value:@"Supported"
        accessory:nil action:nil identifier:nil coming:NO
     cordzSection:NO],
  ]]];

  [self.stack addArrangedSubview:[self sectionLabel:@"Settings"]];
  // Preference toggles only: there is no in-app updater yet, and the
  // subtitles say so instead of pretending these download anything.
  if (![CDSettings.shared stringForKey:@"cordz.updates.autoSet"].length) {
    [CDSettings.shared setBool:YES forKey:@"cordz.updates.auto"];
    [CDSettings.shared setString:@"1" forKey:@"cordz.updates.autoSet"];
  }
  if (![CDSettings.shared stringForKey:@"cordz.updates.notifySet"].length) {
    [CDSettings.shared setBool:YES forKey:@"cordz.updates.notify"];
    [CDSettings.shared setString:@"1" forKey:@"cordz.updates.notifySet"];
  }
  BOOL autoOn = [CDSettings.shared boolForKey:@"cordz.updates.auto"];
  BOOL notifyOn = [CDSettings.shared boolForKey:@"cordz.updates.notify"];
  [self.stack addArrangedSubview:[self cardWithRows:@[
    [self rowIcon:@"arrow.down.circle" title:@"Automatic Updates"
        sub:@"Saved for when in-app updates land." value:nil
        accessory:[self toggleOn:autoOn enabled:YES
                      identifier:@"key:cordz.updates.auto"]
        action:nil identifier:nil coming:NO cordzSection:NO],
    [self rowIcon:@"bell" title:@"Update Notifications"
        sub:@"Saved for when in-app updates land." value:nil
        accessory:[self toggleOn:notifyOn enabled:YES
                      identifier:@"key:cordz.updates.notify"]
        action:nil identifier:nil coming:NO cordzSection:NO],
    [self rowIcon:@"clock" title:@"One Update a Day"
        sub:@"At most one update prompt a day, so you are never spammed."
        value:nil
        accessory:[self toggleOn:[CDSettings.shared
                        boolForKey:@"cordz.updates.onePerDay"]
                         enabled:YES
                      identifier:@"key:cordz.updates.onePerDay"]
        action:nil identifier:nil coming:NO cordzSection:NO],
  ]]];
  [self note:@"Beta builds ship through CircleCI artifacts and ESign. "
             @"There is no in-app updater yet, so a new beta means a "
             @"fresh build and install over this one."];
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
  CDThemeSuppressBegin();
  // Grey polish style, matching Dieu's mockup 1-1: gradient sheet, grabber,
  // centered title, card rows with grey icon tiles, light Continue button.
  UIViewController *sheet = [UIViewController new];
  sheet.view.accessibilityIdentifier = @"cordz.menu";
  sheet.view.backgroundColor =
      [UIColor colorWithRed:0x15 / 255.0 green:0x15 / 255.0
                       blue:0x17 / 255.0 alpha:1];
  sheet.view.layer.cornerRadius = 26;
  sheet.view.layer.maskedCorners =
      kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
  sheet.view.clipsToBounds = YES;
  CDGradientView *gradientView = [CDGradientView new];
  CAGradientLayer *gradient = (CAGradientLayer *)gradientView.layer;
  gradient.colors = @[
    (id)[UIColor colorWithRed:0x20 / 255.0 green:0x20 / 255.0
                          blue:0x23 / 255.0 alpha:1].CGColor,
    (id)[UIColor colorWithRed:0x15 / 255.0 green:0x15 / 255.0
                          blue:0x17 / 255.0 alpha:1].CGColor,
    (id)[UIColor colorWithRed:0x15 / 255.0 green:0x15 / 255.0
                          blue:0x17 / 255.0 alpha:1].CGColor,
  ];
  gradient.locations = @[ @0, @0.45, @1 ];
  gradientView.translatesAutoresizingMaskIntoConstraints = NO;
  gradientView.userInteractionEnabled = NO;
  [sheet.view insertSubview:gradientView atIndex:0];
  [NSLayoutConstraint activateConstraints:@[
    [gradientView.topAnchor constraintEqualToAnchor:sheet.view.topAnchor],
    [gradientView.bottomAnchor
        constraintEqualToAnchor:sheet.view.bottomAnchor],
    [gradientView.leadingAnchor
        constraintEqualToAnchor:sheet.view.leadingAnchor],
    [gradientView.trailingAnchor
        constraintEqualToAnchor:sheet.view.trailingAnchor],
  ]];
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
  CDThemeSuppressEnd();
  [presenter presentViewController:sheet animated:YES completion:nil];
}
@end

@implementation UIViewController (CordzWhatsNew)
- (void)cdDismissWhatsNew {
  [CDSettings.shared setString:CDVersion forKey:@"cordz.whatsNew.seen"];
  [self dismissViewControllerAnimated:YES completion:nil];
}
@end
