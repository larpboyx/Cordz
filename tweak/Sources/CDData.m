#import "CDData.h"
#if CORDZ_HAS_RUST
#import "CDCore.h"
#endif

// Catalog generated from the Vencord/BetterDiscord port lists (feature
// ideas only, original Cordz implementations, credit in README). Status
// is honest (see CDData.h): implemented = working by construction
// (network-core send path, or a surface Cordz owns); partial = real code
// that only fires on some surfaces/data; coming = no reachable apply
// path on Phoenix, card says Coming in a later beta, toggle disabled.
// Beta 10: data-rewrite mods (response/gateway JSON), own-surface
// command/gear/overlay equivalents, and label scans as fallback only.
// Phoenix text is not UILabels, so label-only mods stay partial.

@implementation CDData

+ (NSArray<NSDictionary *> *)tierOneMods {
  static NSArray *mods;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    mods = @[
      @{@"id": @"character-counter", @"status": @"implemented", @"name": @"CharacterCounter",
        @"description": @"Shows a character counter above the chat input.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"textformat.123", @"gear": @""},
      @{@"id": @"clear-urls", @"status": @"implemented", @"name": @"ClearURLs",
        @"description": @"Strips tracking parameters from links you send.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"link", @"gear": @""},
      @{@"id": @"anonymise-file-names", @"status": @"implemented", @"name": @"AnonymiseFileNames",
        @"description": @"Randomises uploaded file names before they send.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"eye.slash", @"gear": @""},
      @{@"id": @"no-reply-mention", @"status": @"implemented", @"name": @"NoReplyMention",
        @"description": @"Reply pings are off by default.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"bell.slash", @"gear": @""},
      @{@"id": @"silent-message-toggle", @"status": @"implemented", @"name": @"SilentMessageToggle",
        @"description": @"Send silent messages with the @silent prefix.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"bell.badge.slash", @"gear": @"Always silent, or only with /silent"},
      @{@"id": @"text-replace", @"status": @"implemented", @"name": @"TextReplace",
        @"description": @"Replace text in your outgoing messages with your own rules.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"text.badge.checkmark", @"gear": @"Rules: one find=replacement per line"},
      @{@"id": @"send-timestamps", @"status": @"implemented", @"name": @"SendTimestamps",
        @"description": @"Type {time} or {date} and Cordz swaps in a Discord timestamp.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"clock", @"gear": @""},
      @{@"id": @"preview-message", @"status": @"implemented", @"name": @"PreviewMessage",
        @"description": @"Live preview pill above the composer while you type.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"eye", @"gear": @""},
      @{@"id": @"translate", @"status": @"implemented", @"name": @"Translate",
        @"description": @"Translate messages without leaving Discord.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"character.bubble", @"gear": @"Target language code, e.g. en or es"},
      @{@"id": @"mention-avatars", @"status": @"partial", @"name": @"MentionAvatars",
        @"description": @"Partial: avatar pill next to usernames Cordz recognises.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"at.circle", @"gear": @""},
      @{@"id": @"typing-tweaks", @"status": @"implemented", @"name": @"TypingTweaks",
        @"description": @"Pill showing who is typing in the current channel.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"ellipsis.bubble", @"gear": @""},
      @{@"id": @"who-reacted", @"status": @"implemented", @"name": @"WhoReacted",
        @"description": @"Toast naming who reacted. Gear shows recent reactors.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"heart.circle", @"gear": @"View reactors"},
      @{@"id": @"blur-nsfw", @"status": @"implemented", @"name": @"BlurNSFW",
        @"description": @"Attachments in NSFW channels are spoiler-blurred until tapped.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"eye.trianglebadge.exclamationmark", @"gear": @""},
      @{@"id": @"no-blocked-messages", @"status": @"implemented", @"name": @"NoBlockedMessages",
        @"description": @"Blocked and ignored users' messages are hidden completely.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"hand.raised.slash", @"gear": @""},
      @{@"id": @"no-pending-count", @"status": @"partial", @"name": @"NoPendingCount",
        @"description": @"Partial: clears friend/message request badges on the tab bar.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"bell.slash.fill", @"gear": @""},
      @{@"id": @"no-typing-animation", @"status": @"implemented", @"name": @"NoTypingAnimation",
        @"description": @"Typing indicator is hidden (typing events are dropped locally).", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"ellipsis", @"gear": @""},
      @{@"id": @"force-owner-crown", @"status": @"partial", @"name": @"ForceOwnerCrown",
        @"description": @"Partial: [owner] tag next to the server owner's name in chat.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"crown", @"gear": @""},
      @{@"id": @"role-color-everywhere", @"status": @"partial", @"name": @"RoleColorEverywhere",
        @"description": @"Partial: top role colour on names in chat messages.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"paintbrush", @"gear": @""},
      @{@"id": @"show-me-your-name", @"status": @"partial", @"name": @"ShowMeYourName",
        @"description": @"Partial: (@username) next to nicknames in chat.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.text.rectangle", @"gear": @""},
      @{@"id": @"irc-colors", @"status": @"partial", @"name": @"IrcColors",
        @"description": @"Partial: unique hash colour per username in chat.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"swatchpalette", @"gear": @""},
      @{@"id": @"client-theme", @"status": @"implemented", @"name": @"ClientTheme",
        @"description": @"Colour theme for the whole client, Cordz Pink included.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"paintpalette", @"gear": @"Pick the theme in Design"},
      @{@"id": @"loading-quotes", @"status": @"implemented", @"name": @"LoadingQuotes",
        @"description": @"Your quote pill when Discord comes to the front.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"quote.bubble", @"gear": @"One quote per line"},
      @{@"id": @"reply-timestamp", @"status": @"partial", @"name": @"ReplyTimestamp",
        @"description": @"Partial: age added to replied-message previews in chat.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"clock.arrow.circlepath", @"gear": @""},
      @{@"id": @"message-latency", @"status": @"implemented", @"name": @"MessageLatency",
        @"description": @"Toast when a message takes over a second to send.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"gauge.with.dots.needle.33percent", @"gear": @""},
      @{@"id": @"favorite-emoji-first", @"status": @"implemented", @"name": @"FavoriteEmojiFirst",
        @"description": @"Your favourite emoji bar above the composer. Tap one to insert it.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"star.circle", @"gear": @"Favourite emoji names, space separated"},
      @{@"id": @"gif-paste", @"status": @"partial", @"name": @"GifPaste",
        @"description": @"Partial: sending a GIF link puts it back in the composer instead.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"photo.on.rectangle", @"gear": @""},
      @{@"id": @"sticker-paste", @"status": @"partial", @"name": @"StickerPaste",
        @"description": @"Partial: sending a sticker holds it instead of sending instantly.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"face.smiling", @"gear": @""},
      @{@"id": @"better-gif-picker", @"status": @"partial", @"name": @"BetterGifPicker",
        @"description": @"Partial: GIF picker opens on your favourites when the button is found.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"heart.rectangle", @"gear": @""},
      @{@"id": @"copy-emoji-markdown", @"status": @"implemented", @"name": @"CopyEmojiMarkdown",
        @"description": @"Send /copyemoji with a custom emoji to copy its markdown.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"doc.on.doc", @"gear": @""},
      @{@"id": @"view-icons", @"status": @"implemented", @"name": @"ViewIcons",
        @"description": @"Tap an avatar or icon to view it full size, or send /avatar username.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.crop.circle", @"gear": @""},
      @{@"id": @"voice-download", @"status": @"implemented", @"name": @"VoiceDownload",
        @"description": @"Send /savevoice to save the last voice message to Files.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"arrow.down.circle", @"gear": @""},
      @{@"id": @"picture-in-picture", @"status": @"partial", @"name": @"PictureInPicture",
        @"description": @"Partial: picture in picture when Discord uses a standard video layer.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"pip.enter", @"gear": @""},
      @{@"id": @"call-timer", @"status": @"implemented", @"name": @"CallTimer",
        @"description": @"Timer pill while you are in a voice call.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"timer", @"gear": @"View call time"},
      @{@"id": @"member-count", @"status": @"implemented", @"name": @"MemberCount",
        @"description": @"Member, online and in-voice counts pill for the current server. Gear shows details.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.3", @"gear": @"View counts"},
      @{@"id": @"server-info", @"status": @"implemented", @"name": @"ServerInfo",
        @"description": @"Server info pill and gear page for the current server.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"info.circle", @"gear": @"View server info"},
      @{@"id": @"permissions-viewer", @"status": @"implemented", @"name": @"PermissionsViewer",
        @"description": @"Your roles and permissions in the current server. Gear or /perms.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"lock.shield", @"gear": @"View permissions"},
      @{@"id": @"show-timeout-duration", @"status": @"partial", @"name": @"ShowTimeoutDuration",
        @"description": @"Partial: timeout time left next to names in chat.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"hourglass", @"gear": @""},
      @{@"id": @"platform-indicators", @"status": @"partial", @"name": @"PlatformIndicators",
        @"description": @"Partial: [desktop/mobile/web] next to names in chat.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"iphone.and.arrow.forward", @"gear": @""},
      @{@"id": @"user-voice-show", @"status": @"partial", @"name": @"UserVoiceShow",
        @"description": @"Partial: [in voice] next to names in chat.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"speaker.wave.2", @"gear": @""},
      @{@"id": @"typing-indicator", @"status": @"implemented", @"name": @"TypingIndicator",
        @"description": @"Toast when someone types in another channel.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"text.bubble", @"gear": @"Who is typing now"},
      @{@"id": @"one-ping-per-dm", @"status": @"partial", @"name": @"OnePingPerDM",
        @"description": @"Partial: one audio ping per DM burst, not per message.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"bell.badge", @"gear": @""},
      @{@"id": @"relationship-notifier", @"status": @"implemented", @"name": @"RelationshipNotifier",
        @"description": @"Toast when a friend or server removes you.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.crop.circle.badge.minus", @"gear": @""},
      @{@"id": @"custom-commands", @"status": @"implemented", @"name": @"CustomCommands",
        @"description": @"Local slash commands and tags you define.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"command", @"gear": @"One /name = text per line"},
      @{@"id": @"user-messages-pronouns", @"status": @"partial", @"name": @"UserMessagesPronouns",
        @"description": @"Partial: PronounDB pronouns next to names in chat.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.wave.2", @"gear": @""},
      @{@"id": @"review-db", @"status": @"implemented", @"name": @"ReviewDB",
        @"description": @"Send /reviews username to read ReviewDB reviews.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"star.bubble", @"gear": @""},
      @{@"id": @"dearrow", @"status": @"partial", @"name": @"Dearrow",
        @"description": @"Partial: calmer YouTube embed titles from Dearrow, once fetched.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"play.rectangle", @"gear": @""},
      @{@"id": @"hide-media", @"status": @"implemented", @"name": @"HideMedia",
        @"description": @"Send /hidemedia to hide media on the last message, locally. Long-press sheet too.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"photo.slash", @"gear": @""},
      @{@"id": @"reveal-all-spoilers", @"status": @"implemented", @"name": @"RevealAllSpoilers",
        @"description": @"Spoilers in messages are revealed automatically.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"eye.fill", @"gear": @""},
      @{@"id": @"unsuppress-embeds", @"status": @"implemented", @"name": @"UnsuppressEmbeds",
        @"description": @"Suppressed embeds are shown again in your client.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"rectangle.on.rectangle", @"gear": @""},
      @{@"id": @"valid-user", @"status": @"partial", @"name": @"ValidUser",
        @"description": @"Partial: unknown-user mentions fixed from Cordz cache.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.crop.circle.badge.checkmark", @"gear": @""},
      @{@"id": @"valid-reply", @"status": @"partial", @"name": @"ValidReply",
        @"description": @"Partial: reply previews restored from Cordz cache when possible.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"arrowshape.turn.up.left.circle", @"gear": @""},
      @{@"id": @"jump-to-top", @"status": @"partial", @"name": @"JumpToTop",
        @"description": @"Partial: Top pill scrolls the channel to the first message.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"arrow.up.to.line", @"gear": @""},
      @{@"id": @"pin-dms", @"status": @"implemented", @"name": @"PinDMs",
        @"description": @"Pinned DM bar. Tap it to open a pinned DM. /pindm username pins.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"pin", @"gear": @"Pinned usernames, one per line"},
      @{@"id": @"keep-current-channel", @"status": @"partial", @"name": @"KeepCurrentChannel",
        @"description": @"Partial: returns to your last channel after relaunch.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"arrow.uturn.backward.circle", @"gear": @""},
      @{@"id": @"new-guild-settings", @"status": @"implemented", @"name": @"NewGuildSettings",
        @"description": @"Servers you join are auto-muted with everyone/role pings off.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"gearshape.2", @"gear": @""},
    ];
  });
  return mods;
}

+ (NSArray<NSDictionary *> *)tierTwoMods {
  static NSArray *mods;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    mods = @[
      @{@"id": @"message-logger", @"status": @"implemented", @"name": @"MessageLogger",
        @"description": @"Local-only log of deleted and edited messages. Gear opens the log.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"doc.text.magnifyingglass", @"gear": @"View log"},
      @{@"id": @"silent-typing", @"status": @"implemented", @"name": @"SilentTyping",
        @"description": @"Hide that you are typing. Account-risk note: client mods break Discord ToS.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"ellipsis.bubble.fill", @"gear": @""},
      @{@"id": @"custom-rpc", @"status": @"implemented", @"name": @"CustomRPC",
        @"description": @"Custom Rich Presence on your profile.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"gamecontroller", @"gear": @"name=, state=, details=, app_id= lines"},
      @{@"id": @"spotify-controls", @"status": @"partial", @"name": @"SpotifyControls",
        @"description": @"Partial: Now Playing pill from iOS system player; tap to insert. Presence while it plays.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"music.note", @"gear": @""},
      @{@"id": @"spotify-share-commands", @"status": @"partial", @"name": @"SpotifyShareCommands",
        @"description": @"Partial: send /track, /album or /artist to share system Now Playing.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"music.note.list", @"gear": @""},
      @{@"id": @"music-rich-presence", @"status": @"implemented", @"name": @"MusicRichPresence",
        @"description": @"Last.fm now-playing as your Discord presence.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"headphones", @"gear": @"user= and key= (Last.fm API key) lines"},
      @{@"id": @"add-attachments", @"status": @"implemented", @"name": @"AddAttachments",
        @"description": @"Send /addattachment to add a file to your last message.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"paperclip", @"gear": @""},
      @{@"id": @"expression-manager", @"status": @"implemented", @"name": @"ExpressionManager",
        @"description": @"Send /cloneemoji with a custom emoji to clone it to your server.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"face.smiling.inverse", @"gear": @"Your server ID"},
      @{@"id": @"better-search", @"status": @"implemented", @"name": @"BetterSearch",
        @"description": @"Send /search with from:, has:, in: operators. Results open in a sheet.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"magnifyingglass", @"gear": @""},
      @{@"id": @"show-hidden-channels", @"status": @"partial", @"name": @"ShowHiddenChannels",
        @"description": @"Partial: channels Cordz knows about, hidden ones marked. Gear opens the list.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"eye.slash.circle", @"gear": @"View channels"},
      @{@"id": @"no-track", @"status": @"implemented", @"name": @"NoTrack",
        @"description": @"Blocks Discord analytics, metrics and crash-report requests.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"hand.raised", @"gear": @""},
      @{@"id": @"always-trust", @"status": @"partial", @"name": @"AlwaysTrust",
        @"description": @"Partial: auto-taps through untrusted-domain popups when the button is found.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"checkmark.shield", @"gear": @""},
      @{@"id": @"disable-call-idle", @"status": @"partial", @"name": @"DisableCallIdle",
        @"description": @"Partial: dismisses DM call idle prompts when the button is found.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"phone.connection", @"gear": @""},
      @{@"id": @"volume-booster", @"status": @"coming", @"name": @"VolumeBooster",
        @"description": @"Coming: iOS caps app volume at the system maximum, so Cordz cannot boost past it.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"speaker.wave.3", @"gear": @""},
      @{@"id": @"always-animate", @"status": @"partial", @"name": @"AlwaysAnimate",
        @"description": @"Partial: animated avatars load as GIFs so they keep animating.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"play.circle", @"gear": @""},
      @{@"id": @"edit-users", @"status": @"partial", @"name": @"EditUsers",
        @"description": @"Partial: rename how users appear in chat with your rules.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.crop.circle.badge.pencil", @"gear": @"username=New Name lines"},
      @{@"id": @"decor", @"status": @"partial", @"name": @"Decor",
        @"description": @"Partial: your Decor avatar decoration on your own profile surfaces.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"sparkles", @"gear": @""},
      @{@"id": @"usrbg", @"status": @"implemented", @"name": @"USRBG",
        @"description": @"Send /usrbg username to view their USRBG banner full size.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"photo.artframe", @"gear": @""},
      @{@"id": @"fake-profile-themes", @"status": @"partial", @"name": @"FakeProfileThemes",
        @"description": @"Partial: profile colours from a cordz-theme:#RRGGBB code in the bio.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"paintpalette.fill", @"gear": @""},
      @{@"id": @"more-quick-reactions", @"status": @"implemented", @"name": @"MoreQuickReactions",
        @"description": @"Quick reactions bar over the composer. Reacts to the latest message.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"heart.circle.fill", @"gear": @""},
      @{@"id": @"message-link-embeds", @"status": @"implemented", @"name": @"MessageLinkEmbeds",
        @"description": @"Preview pill for linked Discord messages.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"link.circle", @"gear": @""},
      @{@"id": @"implicit-relationships", @"status": @"implemented", @"name": @"ImplicitRelationships",
        @"description": @"Your relationships list. Gear or /relationships.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.2", @"gear": @"View relationships"},
      @{@"id": @"mutual-group-dms", @"status": @"implemented", @"name": @"MutualGroupDMs",
        @"description": @"Your group DMs list. Gear opens it.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.3.fill", @"gear": @"View group DMs"},
      @{@"id": @"show-connections", @"status": @"implemented", @"name": @"ShowConnections",
        @"description": @"Send /connections username to see connected accounts. Gear shows cached relationships.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"link.badge.plus", @"gear": @"View connections"},
      @{@"id": @"better-folders", @"status": @"implemented", @"name": @"BetterFolders",
        @"description": @"Server counts for each of your folders. Gear opens the list.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"folder", @"gear": @"View folders"},
      @{@"id": @"better-formatting-redux", @"status": @"implemented", @"name": @"BetterFormattingRedux",
        @"description": @"Formatting wrappers in outgoing messages: ^^superscript^^, %%small caps%%, ##fullwidth##, &&upside down&&. BetterDiscord idea by Zerebos.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"textformat.alt", @"gear": @""},
      @{@"id": @"hide-disabled-emojis", @"status": @"partial", @"name": @"HideDisabledEmojis",
        @"description": @"Partial: unavailable and role-locked emoji removed from picker data.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"face.smiling.inverse", @"gear": @""},
      @{@"id": @"write-uppercase", @"status": @"implemented", @"name": @"WriteUppercase",
        @"description": @"Capitalises the first letter of each sentence you send. BetterDiscord idea.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"textformat.abc", @"gear": @""},
      @{@"id": @"chat-filter", @"status": @"implemented", @"name": @"ChatFilter",
        @"description": @"Censors words you list in messages you send. BetterDiscord idea.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"line.3.horizontal.decrease.circle", @"gear": @"Words to censor, space separated"},
      @{@"id": @"better-chat-names", @"status": @"partial", @"name": @"BetterChatNames",
        @"description": @"Partial: channel names read clean: capitalised, dashes become spaces. BetterDiscord idea.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"text.bubble.fill", @"gear": @""},
      @{@"id": @"split-large-messages", @"status": @"implemented", @"name": @"SplitLargeMessages",
        @"description": @"Over-2000-character messages send as several messages in order.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"text.append", @"gear": @""},
      @{@"id": @"quick-mention", @"status": @"implemented", @"name": @"QuickMention",
        @"description": @"Send /mention username to insert their mention in the composer.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"at", @"gear": @""},
      @{@"id": @"more-role-colors", @"status": @"partial", @"name": @"MoreRoleColors",
        @"description": @"Partial: role colours on usernames in chat. BetterDiscord idea by DaddyBoard.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"paintbrush.fill", @"gear": @""},
      @{@"id": @"role-members", @"status": @"implemented", @"name": @"RoleMembers",
        @"description": @"Members grouped by role. Gear or /roles.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.2.fill", @"gear": @"View role members"},
      @{@"id": @"staff-tag", @"status": @"partial", @"name": @"StaffTag",
        @"description": @"Partial: [owner]/[admin] tag next to names in chat. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"crown.fill", @"gear": @""},
      @{@"id": @"show-badges-in-chat", @"status": @"partial", @"name": @"ShowBadgesInChat",
        @"description": @"Partial: real profile badges as text tags next to names in chat. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"rosette", @"gear": @""},
      @{@"id": @"custom-status-presets", @"status": @"implemented", @"name": @"CustomStatusPresets",
        @"description": @"Saved custom statuses. Send /status name to set one.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.crop.circle.badge.checkmark", @"gear": @"Presets: one name=status text per line"},
      @{@"id": @"personal-pins", @"status": @"implemented", @"name": @"PersonalPins",
        @"description": @"Pin messages locally with /pin. /pins or gear lists them.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"pin", @"gear": @"View personal pins"},
      @{@"id": @"server-hider", @"status": @"partial", @"name": @"ServerHider",
        @"description": @"Partial: hide servers from your server list by name or ID. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"eye.slash.fill", @"gear": @"Servers to hide, one name or ID per line"},
      @{@"id": @"uncompressed-images", @"status": @"implemented", @"name": @"UncompressedImages",
        @"description": @"Media links you send use the CDN host, so previews stay sharp. BetterDiscord idea by Knew.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"photo", @"gear": @""},
      @{@"id": @"google-search-replace", @"status": @"implemented", @"name": @"GoogleSearchReplace",
        @"description": @"Google search links you send become DuckDuckGo searches. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"magnifyingglass", @"gear": @""},
      @{@"id": @"hide-chat-icons", @"status": @"partial", @"name": @"HideChatIcons",
        @"description": @"Partial: hides gift, GIF, sticker and app buttons in the chat bar.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"eye.slash.circle", @"gear": @""},
      @{@"id": @"better-nsfw-tag", @"status": @"partial", @"name": @"BetterNsfwTag",
        @"description": @"Partial: NSFW channel names get a clear [NSFW] tag. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"exclamationmark.triangle", @"gear": @""},
      @{@"id": @"edit-channels", @"status": @"partial", @"name": @"EditChannels",
        @"description": @"Partial: rename channels locally with your own rules. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"pencil", @"gear": @"Rules: one old=new per line"},
      @{@"id": @"edit-roles", @"status": @"partial", @"name": @"EditRoles",
        @"description": @"Partial: rename roles locally with your own rules. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.badge.key", @"gear": @"Rules: one old=new per line"},
      @{@"id": @"hide-embed-link", @"status": @"partial", @"name": @"HideEmbedLink",
        @"description": @"Partial: embeds on bare-link messages are suppressed locally. BetterDiscord idea by Dastan.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"link.badge.minus", @"gear": @""},
      @{@"id": @"game-activity-toggle", @"status": @"partial", @"name": @"GameActivityToggle",
        @"description": @"Partial: game activity is stripped from your presence. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"gamecontroller", @"gear": @""},
      @{@"id": @"read-all-notifications-button", @"status": @"implemented", @"name": @"ReadAllNotificationsButton",
        @"description": @"Send /readall to mark cached channels read.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"checkmark.circle", @"gear": @"How it works"},
      @{@"id": @"online-friend-count", @"status": @"implemented", @"name": @"OnlineFriendCount",
        @"description": @"Online friends count and names. Gear or /onlinefriends.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.2", @"gear": @"View online friends"},
      @{@"id": @"server-counter", @"status": @"implemented", @"name": @"ServerCounter",
        @"description": @"How many servers you are in, with names. Gear or /servers.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"server.rack", @"gear": @"View server count"},
      @{@"id": @"channel-tabs", @"status": @"partial", @"name": @"ChannelTabs",
        @"description": @"Partial: recent-channel tab bar over chat. BetterDiscord idea by samfundev.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"rectangle.split.3x1", @"gear": @"Recent channels"},
      @{@"id": @"favorite-media", @"status": @"implemented", @"name": @"FavoriteMedia",
        @"description": @"Send /favmedia with a link to save it. /favmedia lists and inserts.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"heart", @"gear": @"View favourite media"},
      @{@"id": @"top-role-everywhere", @"status": @"partial", @"name": @"TopRoleEverywhere",
        @"description": @"Partial: [TopRole] tag next to names in chat. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"tag", @"gear": @""},
      @{@"id": @"image-zoom", @"status": @"implemented", @"name": @"ImageZoom",
        @"description": @"Long-press an image, or send /zoom, for a full-screen viewer.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"magnifyingglass.circle", @"gear": @""},
    ];
  });
  return mods;
}

+ (NSArray<NSDictionary *> *)allMods {
  // Beta 9: was a fresh 109-entry array on every call (several per page
  // open). Build once, reuse.
  static NSArray<NSDictionary *> *mods;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    mods = [[self tierOneMods]
        arrayByAddingObjectsFromArray:[self tierTwoMods]];
  });
  return mods;
}

+ (NSUInteger)countForStatus:(NSString *)status tier:(NSInteger)tier {
  static NSMutableDictionary<NSString *, NSNumber *> *cache;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
  NSString *key = [NSString stringWithFormat:@"%ld:%@", (long)tier, status];
  NSNumber *cached = cache[key];
  if (cached) return cached.unsignedIntegerValue;
  NSUInteger count = 0;
  for (NSDictionary *mod in (tier == 2 ? [self tierTwoMods]
                                        : [self tierOneMods]))
    if ([mod[@"status"] isEqualToString:status]) count++;
  cache[key] = @(count);
  return count;
}

+ (NSUInteger)implementedCountForTier:(NSInteger)tier {
  return [self countForStatus:@"implemented" tier:tier];
}

+ (NSUInteger)partialCountForTier:(NSInteger)tier {
  return [self countForStatus:@"partial" tier:tier];
}

+ (NSUInteger)comingCountForTier:(NSInteger)tier {
  return [self countForStatus:@"coming" tier:tier];
}

+ (NSDictionary *)modWithID:(NSString *)modID {
  static NSDictionary<NSString *, NSDictionary *> *byID;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableDictionary *map = [NSMutableDictionary dictionary];
    for (NSDictionary *mod in [self allMods]) map[mod[@"id"]] = mod;
    byID = [map copy];
  });
  return byID[modID];
}

#if CORDZ_HAS_RUST
// One pass through the Rust core counter; unknown statuses land in
// their own bucket and never inflate the implemented count.
+ (void)rustCounts:(int *)out {
  NSMutableArray<NSString *> *statuses = [NSMutableArray array];
  for (NSDictionary *mod in [self allMods])
    [statuses addObject:mod[@"status"] ?: @"unknown"];
  if (!cordz_catalog_counts([statuses componentsJoinedByString:@","].UTF8String,
                            out)) {
    out[0] = (int)([self implementedCountForTier:1] +
                   [self implementedCountForTier:2]);
    out[1] = (int)([self partialCountForTier:1] +
                   [self partialCountForTier:2]);
    out[2] = (int)([self comingCountForTier:1] +
                   [self comingCountForTier:2]);
    out[3] = 0;
  }
}
#endif

+ (NSUInteger)implementedCount {
#if CORDZ_HAS_RUST
  int counts[4];
  [self rustCounts:counts];
  return (NSUInteger)counts[0];
#else
  return [self implementedCountForTier:1] + [self implementedCountForTier:2];
#endif
}

+ (NSUInteger)partialCount {
#if CORDZ_HAS_RUST
  int counts[4];
  [self rustCounts:counts];
  return (NSUInteger)counts[1];
#else
  return [self partialCountForTier:1] + [self partialCountForTier:2];
#endif
}

+ (NSUInteger)comingCount {
#if CORDZ_HAS_RUST
  int counts[4];
  [self rustCounts:counts];
  return (NSUInteger)counts[2];
#else
  return [self comingCountForTier:1] + [self comingCountForTier:2];
#endif
}

@end
