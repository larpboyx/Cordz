#import "CDData.h"

// Catalog generated from the Vencord/BetterDiscord port lists (feature
// ideas only, original Cordz implementations, credit in README). Status
// is honest (see CDData.h): implemented = working by construction
// (network-core send path, or a surface Cordz owns); partial = real code
// that only fires on some surfaces/data; coming = no reachable apply
// path on Phoenix, card says Coming in a later beta, toggle disabled.
// UILabel-text-scan mods are coming: Phoenix does not render message
// text as UILabels, so those scans cannot fire.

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
      @{@"id": @"preview-message", @"status": @"partial", @"name": @"PreviewMessage",
        @"description": @"Partial: preview your message before sending it.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"eye", @"gear": @""},
      @{@"id": @"translate", @"status": @"implemented", @"name": @"Translate",
        @"description": @"Translate messages without leaving Discord.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"character.bubble", @"gear": @"Target language code, e.g. en or es"},
      @{@"id": @"mention-avatars", @"status": @"coming", @"name": @"MentionAvatars",
        @"description": @"Coming: shows avatars and role icons inside mentions.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"at.circle", @"gear": @""},
      @{@"id": @"typing-tweaks", @"status": @"coming", @"name": @"TypingTweaks",
        @"description": @"Coming: avatars and role colours in the typing indicator.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"ellipsis.bubble", @"gear": @""},
      @{@"id": @"who-reacted", @"status": @"coming", @"name": @"WhoReacted",
        @"description": @"Coming: renders the avatars of users who reacted to a message.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"heart.circle", @"gear": @""},
      @{@"id": @"blur-nsfw", @"status": @"partial", @"name": @"BlurNSFW",
        @"description": @"Partial: blurs attachments in NSFW channels until tapped.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"eye.trianglebadge.exclamationmark", @"gear": @""},
      @{@"id": @"no-blocked-messages", @"status": @"coming", @"name": @"NoBlockedMessages",
        @"description": @"Coming: hides blocked and ignored messages completely.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"hand.raised.slash", @"gear": @""},
      @{@"id": @"no-pending-count", @"status": @"coming", @"name": @"NoPendingCount",
        @"description": @"Coming: hides friend and message request ping counts.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"bell.slash.fill", @"gear": @""},
      @{@"id": @"no-typing-animation", @"status": @"coming", @"name": @"NoTypingAnimation",
        @"description": @"Coming: stops the typing dots animation.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"ellipsis", @"gear": @""},
      @{@"id": @"force-owner-crown", @"status": @"coming", @"name": @"ForceOwnerCrown",
        @"description": @"Coming: owner crown next to usernames, even in large servers.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"crown", @"gear": @""},
      @{@"id": @"role-color-everywhere", @"status": @"coming", @"name": @"RoleColorEverywhere",
        @"description": @"Coming: top role colour in more places.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"paintbrush", @"gear": @""},
      @{@"id": @"show-me-your-name", @"status": @"coming", @"name": @"ShowMeYourName",
        @"description": @"Coming: shows usernames next to nicknames.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.text.rectangle", @"gear": @""},
      @{@"id": @"irc-colors", @"status": @"coming", @"name": @"IrcColors",
        @"description": @"Coming: unique username colours, like IRC clients.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"swatchpalette", @"gear": @""},
      @{@"id": @"client-theme", @"status": @"implemented", @"name": @"ClientTheme",
        @"description": @"Colour theme for the whole client, Cordz Pink included.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"paintpalette", @"gear": @"Pick the theme in Design"},
      @{@"id": @"loading-quotes", @"status": @"coming", @"name": @"LoadingQuotes",
        @"description": @"Coming: your own quotes on Discord's loading screen.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"quote.bubble", @"gear": @"One quote per line"},
      @{@"id": @"reply-timestamp", @"status": @"coming", @"name": @"ReplyTimestamp",
        @"description": @"Coming: timestamp on replied-message previews.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"clock.arrow.circlepath", @"gear": @""},
      @{@"id": @"message-latency", @"status": @"partial", @"name": @"MessageLatency",
        @"description": @"Partial: marks messages that took a while to send.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"gauge.with.dots.needle.33percent", @"gear": @""},
      @{@"id": @"favorite-emoji-first", @"status": @"partial", @"name": @"FavoriteEmojiFirst",
        @"description": @"Partial: favourite emoji first in autocomplete.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"star.circle", @"gear": @"Favourite emoji names, space separated"},
      @{@"id": @"gif-paste", @"status": @"coming", @"name": @"GifPaste",
        @"description": @"Coming: picking a GIF inserts its link instead of sending instantly.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"photo.on.rectangle", @"gear": @""},
      @{@"id": @"sticker-paste", @"status": @"coming", @"name": @"StickerPaste",
        @"description": @"Coming: picking a sticker inserts it instead of sending instantly.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"face.smiling", @"gear": @""},
      @{@"id": @"better-gif-picker", @"status": @"partial", @"name": @"BetterGifPicker",
        @"description": @"Partial: GIF picker opens on your favourites.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"heart.rectangle", @"gear": @""},
      @{@"id": @"copy-emoji-markdown", @"status": @"coming", @"name": @"CopyEmojiMarkdown",
        @"description": @"Coming: copy emoji as formatted markdown text.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"doc.on.doc", @"gear": @""},
      @{@"id": @"view-icons", @"status": @"partial", @"name": @"ViewIcons",
        @"description": @"Partial: view avatars, banners and decorations full size.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.crop.circle", @"gear": @""},
      @{@"id": @"voice-download", @"status": @"coming", @"name": @"VoiceDownload",
        @"description": @"Coming: download voice messages to Files.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"arrow.down.circle", @"gear": @""},
      @{@"id": @"picture-in-picture", @"status": @"partial", @"name": @"PictureInPicture",
        @"description": @"Partial: picture in picture for videos.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"pip.enter", @"gear": @""},
      @{@"id": @"call-timer", @"status": @"coming", @"name": @"CallTimer",
        @"description": @"Coming: a timer in voice calls.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"timer", @"gear": @""},
      @{@"id": @"member-count", @"status": @"partial", @"name": @"MemberCount",
        @"description": @"Partial: online, total and in-voice counts for servers.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.3", @"gear": @""},
      @{@"id": @"server-info", @"status": @"partial", @"name": @"ServerInfo",
        @"description": @"Partial: a proper server info page.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"info.circle", @"gear": @""},
      @{@"id": @"permissions-viewer", @"status": @"partial", @"name": @"PermissionsViewer",
        @"description": @"Partial: view permissions and roles for users and channels.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"lock.shield", @"gear": @""},
      @{@"id": @"show-timeout-duration", @"status": @"coming", @"name": @"ShowTimeoutDuration",
        @"description": @"Coming: shows how long a timeout has left.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"hourglass", @"gear": @""},
      @{@"id": @"platform-indicators", @"status": @"coming", @"name": @"PlatformIndicators",
        @"description": @"Coming: desktop, mobile and web indicators on users.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"iphone.and.arrow.forward", @"gear": @""},
      @{@"id": @"user-voice-show", @"status": @"coming", @"name": @"UserVoiceShow",
        @"description": @"Coming: indicator when a user is in a voice channel.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"speaker.wave.2", @"gear": @""},
      @{@"id": @"typing-indicator", @"status": @"coming", @"name": @"TypingIndicator",
        @"description": @"Coming: see who is typing in a channel from the list.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"text.bubble", @"gear": @""},
      @{@"id": @"one-ping-per-dm", @"status": @"partial", @"name": @"OnePingPerDM",
        @"description": @"Partial: one audio ping per DM burst, not per message.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"bell.badge", @"gear": @""},
      @{@"id": @"relationship-notifier", @"status": @"partial", @"name": @"RelationshipNotifier",
        @"description": @"Partial: notifies you when a friend or server removes you.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.crop.circle.badge.minus", @"gear": @""},
      @{@"id": @"custom-commands", @"status": @"implemented", @"name": @"CustomCommands",
        @"description": @"Local slash commands and tags you define.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"command", @"gear": @"One /name = text per line"},
      @{@"id": @"user-messages-pronouns", @"status": @"coming", @"name": @"UserMessagesPronouns",
        @"description": @"Coming: pronouns next to names in chat.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.wave.2", @"gear": @""},
      @{@"id": @"review-db", @"status": @"coming", @"name": @"ReviewDB",
        @"description": @"Coming: reviews on user profiles.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"star.bubble", @"gear": @""},
      @{@"id": @"dearrow", @"status": @"coming", @"name": @"Dearrow",
        @"description": @"Coming: calmer YouTube embed titles and thumbnails.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"play.rectangle", @"gear": @""},
      @{@"id": @"hide-media", @"status": @"partial", @"name": @"HideMedia",
        @"description": @"Partial: hide attachments and embeds on single messages.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"photo.slash", @"gear": @""},
      @{@"id": @"reveal-all-spoilers", @"status": @"coming", @"name": @"RevealAllSpoilers",
        @"description": @"Coming: reveal every spoiler in a message at once.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"eye.fill", @"gear": @""},
      @{@"id": @"unsuppress-embeds", @"status": @"partial", @"name": @"UnsuppressEmbeds",
        @"description": @"Partial: bring back suppressed embeds.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"rectangle.on.rectangle", @"gear": @""},
      @{@"id": @"valid-user", @"status": @"coming", @"name": @"ValidUser",
        @"description": @"Coming: fixes mentions showing as unknown user.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.crop.circle.badge.checkmark", @"gear": @""},
      @{@"id": @"valid-reply", @"status": @"coming", @"name": @"ValidReply",
        @"description": @"Coming: fixes reply previews that fail to load.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"arrowshape.turn.up.left.circle", @"gear": @""},
      @{@"id": @"jump-to-top", @"status": @"partial", @"name": @"JumpToTop",
        @"description": @"Partial: jump to the first message in a channel.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"arrow.up.to.line", @"gear": @""},
      @{@"id": @"pin-dms", @"status": @"partial", @"name": @"PinDMs",
        @"description": @"Partial: pin private channels to the top of your DM list.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"pin", @"gear": @"Pinned usernames, one per line"},
      @{@"id": @"keep-current-channel", @"status": @"partial", @"name": @"KeepCurrentChannel",
        @"description": @"Partial: returns to your channel after switching accounts.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"arrow.uturn.backward.circle", @"gear": @""},
      @{@"id": @"new-guild-settings", @"status": @"partial", @"name": @"NewGuildSettings",
        @"description": @"Partial: auto-mute and configure servers when you join.", @"author": @"Cordz",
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
      @{@"id": @"message-logger", @"status": @"partial", @"name": @"MessageLogger",
        @"description": @"Partial: local-only log of deleted and edited messages. Gear opens the log.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"doc.text.magnifyingglass", @"gear": @"View log"},
      @{@"id": @"silent-typing", @"status": @"implemented", @"name": @"SilentTyping",
        @"description": @"Hide that you are typing. Account-risk note: client mods break Discord ToS.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"ellipsis.bubble.fill", @"gear": @""},
      @{@"id": @"custom-rpc", @"status": @"partial", @"name": @"CustomRPC",
        @"description": @"Partial: custom Rich Presence on your profile.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"gamecontroller", @"gear": @"name=, state=, details=, app_id= lines"},
      @{@"id": @"spotify-controls", @"status": @"partial", @"name": @"SpotifyControls",
        @"description": @"Partial: now Playing pill; tap to insert, presence while it plays.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"music.note", @"gear": @""},
      @{@"id": @"spotify-share-commands", @"status": @"partial", @"name": @"SpotifyShareCommands",
        @"description": @"Partial: send /track, /album or /artist to share Now Playing.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"music.note.list", @"gear": @""},
      @{@"id": @"music-rich-presence", @"status": @"partial", @"name": @"MusicRichPresence",
        @"description": @"Partial: last.fm now-playing as your Discord presence.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"headphones", @"gear": @"user= and key= (Last.fm API key) lines"},
      @{@"id": @"add-attachments", @"status": @"coming", @"name": @"AddAttachments",
        @"description": @"Coming: long-press your own message to add a file to it.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"paperclip", @"gear": @""},
      @{@"id": @"expression-manager", @"status": @"coming", @"name": @"ExpressionManager",
        @"description": @"Coming: long-press a custom emoji message to clone it to your server.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"face.smiling.inverse", @"gear": @"Your server ID"},
      @{@"id": @"better-search", @"status": @"coming", @"name": @"BetterSearch",
        @"description": @"Coming: search operator bar: from:, in:, has:, before:, after:.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"magnifyingglass", @"gear": @""},
      @{@"id": @"show-hidden-channels", @"status": @"partial", @"name": @"ShowHiddenChannels",
        @"description": @"Partial: lists channels Cordz knows about, hidden ones marked. Gear opens the list.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"eye.slash.circle", @"gear": @"View channels"},
      @{@"id": @"no-track", @"status": @"partial", @"name": @"NoTrack",
        @"description": @"Partial: blocks Discord analytics, metrics and crash reporting requests.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"hand.raised", @"gear": @""},
      @{@"id": @"always-trust", @"status": @"partial", @"name": @"AlwaysTrust",
        @"description": @"Partial: skips the untrusted domain / suspicious file popup.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"checkmark.shield", @"gear": @""},
      @{@"id": @"disable-call-idle", @"status": @"partial", @"name": @"DisableCallIdle",
        @"description": @"Partial: dismisses DM call idle/AFK prompts automatically.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"phone.connection", @"gear": @""},
      @{@"id": @"volume-booster", @"status": @"coming", @"name": @"VolumeBooster",
        @"description": @"Coming: iOS caps app volume at the system maximum, so Cordz cannot boost past it yet.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"speaker.wave.3", @"gear": @""},
      @{@"id": @"always-animate", @"status": @"coming", @"name": @"AlwaysAnimate",
        @"description": @"Coming: keeps animated avatars, decorations and GIFs animating.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"play.circle", @"gear": @""},
      @{@"id": @"edit-users", @"status": @"coming", @"name": @"EditUsers",
        @"description": @"Coming: rename how users appear in your client.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.crop.circle.badge.pencil", @"gear": @"username=New Name lines"},
      @{@"id": @"decor", @"status": @"partial", @"name": @"Decor",
        @"description": @"Partial: your Decor avatar decoration, rendered locally.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"sparkles", @"gear": @""},
      @{@"id": @"usrbg", @"status": @"coming", @"name": @"USRBG",
        @"description": @"Coming: your USRBG profile banner, rendered locally.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"photo.artframe", @"gear": @""},
      @{@"id": @"fake-profile-themes", @"status": @"coming", @"name": @"FakeProfileThemes",
        @"description": @"Coming: profile colours encoded in bios, rendered for Cordz users.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"paintpalette.fill", @"gear": @""},
      @{@"id": @"more-quick-reactions", @"status": @"partial", @"name": @"MoreQuickReactions",
        @"description": @"Partial: extra quick reactions bar over the composer.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"heart.circle.fill", @"gear": @""},
      @{@"id": @"message-link-embeds", @"status": @"partial", @"name": @"MessageLinkEmbeds",
        @"description": @"Partial: preview card for linked Discord messages.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"link.circle", @"gear": @""},
      @{@"id": @"implicit-relationships", @"status": @"partial", @"name": @"ImplicitRelationships",
        @"description": @"Partial: relationship data Cordz has cached. Gear opens it.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.2", @"gear": @"View relationships"},
      @{@"id": @"mutual-group-dms", @"status": @"partial", @"name": @"MutualGroupDMs",
        @"description": @"Partial: group DMs Cordz knows about. Gear opens the list.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.3.fill", @"gear": @"View group DMs"},
      @{@"id": @"show-connections", @"status": @"partial", @"name": @"ShowConnections",
        @"description": @"Partial: connected-account data from cached relationships. Gear opens it.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"link.badge.plus", @"gear": @"View connections"},
      @{@"id": @"better-folders", @"status": @"coming", @"name": @"BetterFolders",
        @"description": @"Coming: server counts on folder labels in the rail.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"folder", @"gear": @""},
      @{@"id": @"better-formatting-redux", @"status": @"implemented", @"name": @"BetterFormattingRedux",
        @"description": @"Formatting wrappers in outgoing messages: ^^superscript^^, %%small caps%%, ##fullwidth##, &&upside down&&. BetterDiscord idea by Zerebos.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"textformat.alt", @"gear": @""},
      @{@"id": @"hide-disabled-emojis", @"status": @"coming", @"name": @"HideDisabledEmojis",
        @"description": @"Coming: hides disabled emoji in the picker. BetterDiscord idea by Zerebos.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"face.smiling.inverse", @"gear": @""},
      @{@"id": @"write-uppercase", @"status": @"implemented", @"name": @"WriteUppercase",
        @"description": @"Capitalises the first letter of each sentence you send. BetterDiscord idea.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"textformat.abc", @"gear": @""},
      @{@"id": @"chat-filter", @"status": @"implemented", @"name": @"ChatFilter",
        @"description": @"Censors words you list in messages you send. BetterDiscord idea.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"line.3.horizontal.decrease.circle", @"gear": @"Words to censor, space separated"},
      @{@"id": @"better-chat-names", @"status": @"coming", @"name": @"BetterChatNames",
        @"description": @"Coming: channel names read clean: capitalised, dashes and underscores become spaces. BetterDiscord idea.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"text.bubble.fill", @"gear": @""},
      @{@"id": @"split-large-messages", @"status": @"coming", @"name": @"SplitLargeMessages",
        @"description": @"Coming: split over-2000-character messages into several sends. Needs a send queue Cordz does not have yet. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"text.append", @"gear": @""},
      @{@"id": @"quick-mention", @"status": @"coming", @"name": @"QuickMention",
        @"description": @"Coming: mention button on messages. Needs the author ID, which labels do not carry. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"at", @"gear": @""},
      @{@"id": @"more-role-colors", @"status": @"coming", @"name": @"MoreRoleColors",
        @"description": @"Coming: role colours on usernames everywhere. Needs member role data per server. BetterDiscord idea by DaddyBoard.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"paintbrush.fill", @"gear": @""},
      @{@"id": @"role-members", @"status": @"coming", @"name": @"RoleMembers",
        @"description": @"Coming: see the members of each role. Needs full member lists large servers do not cache. BetterDiscord idea by Zerebos.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.2.fill", @"gear": @""},
      @{@"id": @"staff-tag", @"status": @"coming", @"name": @"StaffTag",
        @"description": @"Coming: crown/tag for server owners and admins. Needs owner/admin data per user. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"crown.fill", @"gear": @""},
      @{@"id": @"show-badges-in-chat", @"status": @"coming", @"name": @"ShowBadgesInChat",
        @"description": @"Coming: profile badges next to names in chat. Needs per-user badge flags. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"rosette", @"gear": @""},
      @{@"id": @"custom-status-presets", @"status": @"coming", @"name": @"CustomStatusPresets",
        @"description": @"Coming: saved custom statuses as quick picks. BetterDiscord idea.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.crop.circle.badge.checkmark", @"gear": @""},
      @{@"id": @"personal-pins", @"status": @"coming", @"name": @"PersonalPins",
        @"description": @"Coming: pin messages locally, just for you. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"pin", @"gear": @""},
      @{@"id": @"server-hider", @"status": @"coming", @"name": @"ServerHider",
        @"description": @"Coming: hide servers from your server list. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"eye.slash.fill", @"gear": @""},
      @{@"id": @"uncompressed-images", @"status": @"implemented", @"name": @"UncompressedImages",
        @"description": @"Media links you send use the CDN host, so previews stay sharp. BetterDiscord idea by Knew.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"photo", @"gear": @""},
      @{@"id": @"google-search-replace", @"status": @"implemented", @"name": @"GoogleSearchReplace",
        @"description": @"Google search links you send become DuckDuckGo searches. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"magnifyingglass", @"gear": @""},
      @{@"id": @"hide-chat-icons", @"status": @"partial", @"name": @"HideChatIcons",
        @"description": @"Partial: hides gift, GIF, sticker and app buttons in the chat bar. BetterDiscord idea by Farcrada.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"eye.slash.circle", @"gear": @""},
      @{@"id": @"better-nsfw-tag", @"status": @"coming", @"name": @"BetterNsfwTag",
        @"description": @"Coming: NSFW channel names get a clear [NSFW] tag. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"exclamationmark.triangle", @"gear": @""},
      @{@"id": @"edit-channels", @"status": @"coming", @"name": @"EditChannels",
        @"description": @"Coming: rename channels locally with your own rules. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"pencil", @"gear": @"Rules: one old=new per line"},
      @{@"id": @"edit-roles", @"status": @"coming", @"name": @"EditRoles",
        @"description": @"Coming: rename roles locally with your own rules. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.badge.key", @"gear": @"Rules: one old=new per line"},
      @{@"id": @"hide-embed-link", @"status": @"coming", @"name": @"HideEmbedLink",
        @"description": @"Coming: hides bare link labels under embeds. BetterDiscord idea by Dastan.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"link.badge.minus", @"gear": @""},
      @{@"id": @"game-activity-toggle", @"status": @"coming", @"name": @"GameActivityToggle",
        @"description": @"Coming: quick toggle for game activity status. Needs a presence setting hook. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"gamecontroller", @"gear": @""},
      @{@"id": @"read-all-notifications-button", @"status": @"coming", @"name": @"ReadAllNotificationsButton",
        @"description": @"Coming: mark everything read in one tap. Needs Discord acknowledgement state. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"checkmark.circle", @"gear": @""},
      @{@"id": @"online-friend-count", @"status": @"coming", @"name": @"OnlineFriendCount",
        @"description": @"Coming: online friend counter in the server list. Needs a reliable online count source. BetterDiscord idea by Zerthox.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"person.2", @"gear": @""},
      @{@"id": @"server-counter", @"status": @"coming", @"name": @"ServerCounter",
        @"description": @"Coming: count of servers in your server list. Needs a reliable list count. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"server.rack", @"gear": @""},
      @{@"id": @"channel-tabs", @"status": @"coming", @"name": @"ChannelTabs",
        @"description": @"Coming: browser-style channel tabs. Desktop navigation feature with no phone equivalent yet. BetterDiscord idea by samfundev.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"rectangle.split.3x1", @"gear": @""},
      @{@"id": @"favorite-media", @"status": @"coming", @"name": @"FavoriteMedia",
        @"description": @"Coming: favourite GIFs and media into a picker. Needs local storage plus picker UI. BetterDiscord idea by Dastan.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"heart", @"gear": @""},
      @{@"id": @"top-role-everywhere", @"status": @"coming", @"name": @"TopRoleEverywhere",
        @"description": @"Coming: highest role tag next to names. Needs per-user top role data. BetterDiscord idea by DevilBro.", @"author": @"Cordz",
        @"version": @"1.0.0", @"icon": @"tag", @"gear": @""},
      @{@"id": @"image-zoom", @"status": @"partial", @"name": @"ImageZoom",
        @"description": @"Partial: long-press any image for a full-screen zoom viewer.", @"author": @"Cordz",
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

+ (NSUInteger)implementedCount {
  return [self implementedCountForTier:1] + [self implementedCountForTier:2];
}

+ (NSUInteger)partialCount {
  return [self partialCountForTier:1] + [self partialCountForTier:2];
}

+ (NSUInteger)comingCount {
  return [self comingCountForTier:1] + [self comingCountForTier:2];
}

@end
