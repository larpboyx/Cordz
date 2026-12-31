# Changelog

## 1.0.0-beta.12

- Cordz core is now Rust. New crate `rust/cordz-core` (original
  code) owns plugin lifecycle/permissions/storage model, theme
  palette resolution and color mapping, catalog counts and
  settings-key rules, unit-tested with `cargo test`. The
  Objective-C shell keeps UIKit/Phoenix integration and calls the
  core through a panic-guarded C FFI for theme palette, plugin
  enable/disable transitions, catalog counts and Diagnostics.
  `scripts/build-rust.sh` builds `aarch64-apple-ios` and stages the
  static library for the Theos link; CircleCI installs Rust, runs
  `cargo test` in checks, and requires the core in IPA builds. A
  machine without cargo still builds with identical ObjC fallbacks.
- Plugins/themes/settings behavior matched to astral's, clean-room:
  astral (astral.llc) credited in the README as inspiration, no
  astral code used, Cordz is not a fork and not AGPL.
- Design: Customize theme is real (accent color picker, palette
  derived and applied live) and Import Theme reads .css/.json/.toml
  theme files from Files (CSS variables / tint keys / hex values;
  remote @import-only files refused, nothing downloaded).

## 1.0.0-beta.11

- Fixed the cordz section in Discord Settings collapsing to icons
  only over Account Settings. The section no longer uses
  FlexibleWidth autoresizing inside Phoenix's container (which
  shrank it on resize/reparent); its frame and inner layout are
  repaired explicitly on scan, theme repaint, and its own layout,
  and shift bookkeeping adopts the current parent instead of
  giving up when Phoenix reparents the section.
- Plugin execution fixes: safe-mode launch marker now clears once
  hooks install (quick force-close/install-over no longer pauses
  every plugin next launch), toggles persist immediately, built-in
  commands register in the constructor instead of 4s after
  activation, enabling a data mod toasts the one-relaunch
  requirement, and imported plugin start failures carry their
  reason into the toast and Diagnostics.

## 1.0.0-beta.10

- Coming Soon plugins made to work where an honest path exists, and
  Partial plugins hardened. New honest counts: 64 implemented /
  44 partial / 1 coming of 109. Only VolumeBooster stays Coming
  (iOS caps app volume at the system maximum).
- New surfaces: HTTP response JSON rewriting (completion wrapper +
  protocol for Discord API GETs) and gateway frame rewriting, with
  the gateway uncompressed when a data mod is on (same compress=
  drop as Staff DevTools; one relaunch after enabling data mods).
  Discord renders rewritten data natively: blocked messages filtered,
  spoilers revealed, NSFW attachments spoiler-blurred, embeds
  unsuppressed, channel/role names renamed, author tags in chat
  ([owner]/[admin]/badges/top role/platform/in voice/pronouns),
  role colours via injected coloured roles.
- Own-surface equivalents, described on each card: typing pill and
  other-channel typing toast, who-reacted toast + gear, call timer
  overlay, loading quote pill, and commands (/pin, /pins, /reviews,
  /savevoice, /cloneemoji, /copyemoji, /mention, /status, /readall,
  /search, /favmedia, /onlinefriends, /servers, /avatar, /zoom,
  /perms, /connections, /usrbg, /roles, /pindm, /hidemedia).
  SplitLargeMessages sends a real queue of chunks. Gear viewers for
  folders, role members, online friends, server count, reactors,
  personal pins, favourite media, recent channels.
- Presence mods (CustomRPC, MusicRichPresence, custom status
  presets, game activity strip) merge into Discord's own gateway
  presence frames instead of fighting them.
- Every mod defaults OFF, safe mode pauses all of it, counters bump
  only on actual fire so Diagnostics proves each mod. Static checks
  only; device proof is the CircleCI build + screenshot.

## 1.0.0-beta.9

- Cordz pages open inside Discord Settings like normal settings
  subpages (child page over the Settings container, push-style
  slide, edge swipe-back). Back restores the full Settings list and
  scroll position; the old separate window + stripped cordz-only
  back page is gone for Settings rows. Shake/pill still present
  Cordz directly. Injected section never leaves Discord's hierarchy.
- Plugins page shows installed plugins at the top: imported plugins
  and enabled built-in mods, each with toggle, gear where supported,
  and delete for imports. Empty state links to Marketplace and Import.
- Themes apply live: cached resolved palette, theme color
  interception installs in the constructor when a theme is active
  (surfaces themed as Discord builds them), existing surfaces
  recolor in an incremental chunked walk (visible window first,
  already-themed nodes skipped via cached original->themed mapping,
  recorded originals mapped on theme switch). No exit/relaunch for
  themes; "Discord" theme restores exactly, also live. Injected
  cordz section and Cordz pages follow the theme palette instead of
  staying dark grey. Repeat walks on viewDidAppear skipped when the
  theme is already applied. Architecture idea (token remap at
  render time, instant apply) from astral; clean-room, no code copied.
- Page-open lag fixed: pages built twice per open (viewDidLoad +
  viewWillAppear), long lists (109 mods, marketplace grid, themes)
  built eagerly in one blocking pass, hex colors and SF Symbols
  re-rendered per row, catalog/counts rebuilt per call, search
  rebuilt per keystroke, and the theme walk ran 0.6s after every
  page open (plus synchronously on toggles) with a per-view layer
  budget and O(n^2) layer recoloring. Now: single build, chunked
  list building, cached colors/symbols/catalog, debounced search,
  theme/scans deferred until the menu closes, menu pages reused
  between opens, Marketplace Get updates in place.

## 1.0.0-beta.8

Core rearchitecture after audit: 92 "implemented" was really
3 working / 41 partial / 48 fake. Clean-room, no astral code.

- Early network core installs in the constructor (after safe mode
  arms), before Discord makes its sessions: all NSURLSession task
  variants on the private session class too, plus an NSURLProtocol
  for Discord message/attachment posts and GET /users/@me.
  HTTPBody, body streams and multipart payload_json are rewritten;
  attachment filenames anonymised in the slot JSON too.
- Send mods end-to-end: ClearURLs, SilentMessageToggle (incl.
  /silent), NoReplyMention, TextReplace, SendTimestamps,
  AnonymiseFileNames, CustomCommands, BetterFormattingRedux,
  ChatFilter, WriteUppercase, UncompressedImages,
  GoogleSearchReplace, SilentTyping. Diagnostics counts
  network.messagePostsSeen and network.rewrites.
- 2.5s mega-timer deleted. Settings/theme/gate work is
  event-driven (appear, active, menu close); layout hook scoped
  and throttled. Settings shift uses associated-object originals,
  never recaptures shifted rows.
- Honest catalog: 16 implemented / 35 partial / 58 coming of 109,
  enforced by checks.py; Partial cards keep enabled toggles and
  say Partial; Coming toggles disabled. UILabel-text mods that
  cannot fire on Phoenix demoted to Coming.

## 1.0.0-beta.7

Menu rebuilt to Dieu's trimmed grey mockup (presentation layer only;
apply paths, settings keys and catalog unchanged).

- Grey palette everywhere: #171717 screens, #222222 cards radius 20,
  #232323 search/chip pills, #a2a2a2 section labels, 34pt icon tiles,
  grey switches and buttons. Pink accent retired from the menu chrome
  (themes still recolour Discord surfaces via ClientTheme).
- Settings section is now lowercase cordz / plugins / design /
  marketplace / updates. Marketplace returns at Dieu's word as the
  built-in catalog only: horizontal chips, two-column card grid,
  Get enables a built-in mod or applies a theme, Installed state,
  Coming packs (Icons/Emoji/Fonts/Sounds/Shaders/Bundles) disabled
  and labeled. No downloads, no store backend.
- cordz page: search, hero, Restart / Updates / What's New quick
  cards, Safe Mode, Reload Plugins, Plugin Permissions, Recent
  Crashes (Diagnostics), Appearance and Backup sections (real
  settings export/import JSON), Developer (Developer Mode, real
  Staff DevTools, FPS Overlay / Record Requests Coming), About and
  reset kept reachable.
- plugins page: search + import + link buttons, imported plugins,
  expandable built-in mods card (109) with toggles, gears and
  Coming labels. design page: two chip bars, current-theme card,
  Customize/Import/Day-Night/Liquid Glass/Your Changes honestly
  Coming, all 27 themes apply. updates page: up-to-date hero,
  Check for Updates / What's New, Installed rows, update preference
  toggles with honest no-updater wording.
- Static-checked only, not compile/device proven.

## 1.0.0-beta.6

BetterDiscord batch 2: more themes and plugins Cordz can do on iOS,
original implementations, no BetterDiscord CSS/code/assets copied.

- Themes (Design, 27 total): 10 more BetterDiscord palette ports with
  author credit in Design — SoftX, Frosted Glass, Fluent and
  MinimalCord (Gibbu), Translucence (CapnKitten), Cyberpunk 2077
  (bielak), Wildberry (Daggy1234), Discord Dark (SyndiShanX), Noctis
  Viola (Goslopo), system24 (refact0r).
- Plugins (109 total, Tier 2 now 54): 14 more BetterDiscord-catalog
  mods. Implemented: UncompressedImages, GoogleSearchReplace,
  HideChatIcons, BetterNsfwTag, EditChannels, EditRoles,
  HideEmbedLink. Coming, honestly marked: GameActivityToggle,
  ReadAllNotificationsButton, OnlineFriendCount, ServerCounter,
  ChannelTabs, FavoriteMedia, TopRoleEverywhere.
- Static-checked only, not compile/device proven.

## 1.0.0-beta.5

BetterDiscord batch: themes and plugins Cordz can do on iOS, original
implementations, no BetterDiscord CSS/code/assets copied.

- Themes (Design, 17 total): 12 BetterDiscord palette ports with author
  credit in Design — ClearVision (ClearVision Team), Dark Matter
  (Tropical), Discord+ (PlusInsta), AMOLED-Cord (LuckFire), Midnight
  (refact0r, replaces the old Midnight palette), Tokyo Night
  (Ashtrath), MaterialDiscord (CapnKitten), Synthesis (Saltssaumure),
  Nord (Daggy1234), Gruvbox Sharp (passthehat), Catppuccin Mocha and
  Rose Pine (midnight flavors by refact0r). Card colour now comes from
  the theme too.
- Plugins (95 total, Tier 2 now 40): 14 BetterDiscord-catalog mods.
  Implemented: BetterFormattingRedux (^^super^^ %%small caps%%
  ##fullwidth## &&upside down&& wrappers), HideDisabledEmojis,
  WriteUppercase, ChatFilter, BetterChatNames. Coming, honestly
  marked: SplitLargeMessages, QuickMention, MoreRoleColors,
  RoleMembers, StaffTag, ShowBadgesInChat, CustomStatusPresets,
  PersonalPins, ServerHider.
- Static-checked only, not compile/device proven.

## 1.0.0-beta.4

Staff DevTools, original Cordz implementation (astral is the reference
for what the surface is; no astral code copied, astral is AGPL-3.0).

- New Developer section on the Cordz page with a Staff DevTools toggle,
  default OFF, persisted as cordz.dev.staffDevTools. While on, Cordz
  marks the signed-in user with the staff flag bit locally: the
  GET /users/@me response and the gateway READY payload get the bit
  OR-ed into flags and public_flags before Discord parses them, and the
  gateway socket drops its compress= item so READY arrives readable.
  Nothing is sent to Discord; toggle off and relaunch to restore.
- Relaunch required after toggling (toast + in-menu note). Safe mode
  pauses it like other hooks. Diagnostics shows Staff DevTools state
  plus staff-devtools.meMarked / readyMarked / skipped counters, so a
  screenshot names which path fired.

## 1.0.0-beta.3

Settings entry fixed: Cordz was not appearing in Discord Settings.

- The Cordz category (Cordz / Plugins / Design / Updates) is now inserted
  inside Discord's Settings sheet above Account Settings, matching the
  approved mockup, and each row opens that Cordz page. Previously only a
  pill existed, gated on exact UILabel text in a shallow one-window scan,
  which Phoenix surfaces can miss silently.
- Detection reads label text, button titles, placeholders and
  accessibility label/value/elements across every normal window, deeper,
  and re-scans on layout and appearance (throttled, coalesced), not only
  on the timer. Insertion is tagged and idempotent, re-shifts if Discord
  relayouts over it, and the pill shows only when insertion fails.
- Works in safe mode (menu entry is safe mode's purpose); shake unchanged.
- Diagnostics shows Settings entry detected/inserted/pill plus the last
  state/miss reason, with settingsDetected/settingsInserted/pillShown
  counters.
- What's New sheet restyled to Dieu's grey mockup: gradient sheet,
  grabber, centered title, card rows with grey icon tiles, light
  Continue button.

## 1.0.0-beta.2

"Make it support all": every Tier 1 mod implemented, Tier 2 added, astral
compatibility expanded. Static-checked only, not compile/device proven.

- Tier 1: 55/55 implemented with defensive apply paths (hierarchy scans,
  cache-backed data, API/gateway observation), originals restored on
  toggle off, everything defaults OFF.
- Tier 2: 26 catalogued, 25 implemented (MessageLogger local-only,
  SilentTyping, CustomRPC, SpotifyControls, SpotifyShareCommands,
  MusicRichPresence, AddAttachments, ExpressionManager, BetterSearch,
  ShowHiddenChannels partial, NoTrack, AlwaysTrust, DisableCallIdle,
  AlwaysAnimate, EditUsers, Decor, USRBG, FakeProfileThemes,
  MoreQuickReactions, MessageLinkEmbeds, ImplicitRelationships,
  MutualGroupDMs, ShowConnections, BetterFolders, ImageZoom).
  VolumeBooster marked Coming: iOS caps app volume at the system maximum.
- Astral compat: 228 astral.* APIs inventoried across the 100-plugin
  corpus (docs/astral-compat.md): 176 implemented, 51 partial with named
  limits, 1 unsupported (web.inject). 15 plugins expected to load, 83
  partial, 2 blocked at import (fake Nitro / adblock). Discord API calls
  clone Discord's own in-memory request template; tokens are never read,
  stored, or logged. Gateway events flow when the socket is capturable.
- Plugins page now shows Tier 1 and Tier 2 sections with working counts;
  gear viewers for MessageLogger, ServerInfo, hidden channels,
  relationships and more.
- No fake Nitro, ad blocking, premium spoofing, or store screen. Cordz
  remains clean-built, not an astral fork.

## 1.0.0-beta.1

First Cordz beta, clean-built from Dieu's approved mockup.

- Settings-sheet menu: Cordz category (Cordz, Plugins, Design, Updates)
  above Discord's Account Settings rows. Shake anywhere to open; a Cordz
  pill pins over Settings-like surfaces. No store screen.
- Plugins: 55 Tier 1 mod cards with search, authors, version chips,
  toggles and gear settings. 13 implemented with defensive apply paths
  (CharacterCounter, ClearURLs, AnonymiseFileNames, NoReplyMention,
  SilentMessageToggle, TextReplace, SendTimestamps, NoPendingCount,
  NoTypingAnimation, ClientTheme, LoadingQuotes, PictureInPicture,
  CustomCommands); 42 honestly marked Coming in a later beta.
- Design: Themes / Icons / Emoji / Fonts chips; six themes including
  Cordz Pink with Apply / Applied; packs marked coming.
- Updates: version + What's New replay; What's New shows on first load
  of every version.
- Cordz page: safe mode, Diagnostics with counters + Copy diagnostics,
  astral plugin import, About/credits, reset.
- Astral plugin support v1: zip/folder import with exact failure reasons,
  manifest.toml parsing, permission sheet, sandboxed Pluto 0.14.0 runtime
  (fetched pinned + checksummed in CI), clean-room astral.* shim,
  unsupported APIs named in Diagnostics, premium-bypass/ad-blocking
  plugins blocked at import.
- Staged launch + crash-loop safe mode; every mod defaults OFF.
- CircleCI: checks on every push; ipa_url pipeline parameter builds
  cordz-1.0.0-beta.1.ipa on a Mac job for ESign signing.
