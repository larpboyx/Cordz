<p align="center"><img src="../assets/logo.svg" alt="Cordz logo" width="96"></p>

# Cordz plugins

81 built-in Cordz plugins, catalogued: Tier 1 55, Tier 2 26; 80 implemented, 1 coming. Catalog version 1.0.0-beta.2, matching the tweak. Plus 3 astral-source plugin folder(s) present in this directory (see Astral plugins below).

Each built-in folder is a catalog package (`manifest.toml` + `README.md`) generated from the canonical catalog in `tweak/Sources/CDData.m` by `scripts/generate-plugins.py`, so it cannot drift from the tweak. These mods are built into Cordz itself — toggle them in Cordz > Plugins, everything defaults OFF. The generated packages have no `main.lua`: the apply paths are native tweak code, and the astral compat shim's settings API is per-plugin storage, so a Lua shim toggling a built-in mod would be fake. Astral-source files added into a folder (for example `main.lua` and `i18n/`) are left exactly as added. Machine-readable index: [index.json](index.json).

## Tier 1

- [CharacterCounter](character-counter/) — Shows a character counter above the chat input. (implemented)
- [ClearURLs](clear-urls/) — Strips tracking parameters from links you send. (implemented)
- [AnonymiseFileNames](anonymise-file-names/) — Randomises uploaded file names before they send. (implemented)
- [NoReplyMention](no-reply-mention/) — Reply pings are off by default. (implemented)
- [SilentMessageToggle](silent-message-toggle/) — Send silent messages with the @silent prefix. (implemented)
- [TextReplace](text-replace/) — Replace text in your outgoing messages with your own rules. (implemented)
- [SendTimestamps](send-timestamps/) — Type {time} or {date} and Cordz swaps in a Discord timestamp. (implemented)
- [PreviewMessage](preview-message/) — Preview your message before sending it. (implemented)
- [Translate](translate/) — Translate messages without leaving Discord. (implemented)
- [MentionAvatars](mention-avatars/) — Shows avatars and role icons inside mentions. (implemented)
- [TypingTweaks](typing-tweaks/) — Avatars and role colours in the typing indicator. (implemented)
- [WhoReacted](who-reacted/) — Renders the avatars of users who reacted to a message. (implemented)
- [BlurNSFW](blur-nsfw/) — Blurs attachments in NSFW channels until tapped. (implemented)
- [NoBlockedMessages](no-blocked-messages/) — Hides blocked and ignored messages completely. (implemented)
- [NoPendingCount](no-pending-count/) — Hides friend and message request ping counts. (implemented)
- [NoTypingAnimation](no-typing-animation/) — Stops the typing dots animation. (implemented)
- [ForceOwnerCrown](force-owner-crown/) — Owner crown next to usernames, even in large servers. (implemented)
- [RoleColorEverywhere](role-color-everywhere/) — Top role colour in more places. (implemented)
- [ShowMeYourName](show-me-your-name/) — Shows usernames next to nicknames. (implemented)
- [IrcColors](irc-colors/) — Unique username colours, like IRC clients. (implemented)
- [ClientTheme](client-theme/) — Colour theme for the whole client, Cordz Pink included. (implemented)
- [LoadingQuotes](loading-quotes/) — Your own quotes on Discord's loading screen. (implemented)
- [ReplyTimestamp](reply-timestamp/) — Timestamp on replied-message previews. (implemented)
- [MessageLatency](message-latency/) — Marks messages that took a while to send. (implemented)
- [FavoriteEmojiFirst](favorite-emoji-first/) — Favourite emoji first in autocomplete. (implemented)
- [GifPaste](gif-paste/) — Picking a GIF inserts its link instead of sending instantly. (implemented)
- [StickerPaste](sticker-paste/) — Picking a sticker inserts it instead of sending instantly. (implemented)
- [BetterGifPicker](better-gif-picker/) — GIF picker opens on your favourites. (implemented)
- [CopyEmojiMarkdown](copy-emoji-markdown/) — Copy emoji as formatted markdown text. (implemented)
- [ViewIcons](view-icons/) — View avatars, banners and decorations full size. (implemented)
- [VoiceDownload](voice-download/) — Download voice messages to Files. (implemented)
- [PictureInPicture](picture-in-picture/) — Picture in picture for videos. (implemented)
- [CallTimer](call-timer/) — A timer in voice calls. (implemented)
- [MemberCount](member-count/) — Online, total and in-voice counts for servers. (implemented)
- [ServerInfo](server-info/) — A proper server info page. (implemented)
- [PermissionsViewer](permissions-viewer/) — View permissions and roles for users and channels. (implemented)
- [ShowTimeoutDuration](show-timeout-duration/) — Shows how long a timeout has left. (implemented)
- [PlatformIndicators](platform-indicators/) — Desktop, mobile and web indicators on users. (implemented)
- [UserVoiceShow](user-voice-show/) — Indicator when a user is in a voice channel. (implemented)
- [TypingIndicator](typing-indicator/) — See who is typing in a channel from the list. (implemented)
- [OnePingPerDM](one-ping-per-dm/) — One audio ping per DM burst, not per message. (implemented)
- [RelationshipNotifier](relationship-notifier/) — Notifies you when a friend or server removes you. (implemented)
- [CustomCommands](custom-commands/) — Local slash commands and tags you define. (implemented)
- [UserMessagesPronouns](user-messages-pronouns/) — Pronouns next to names in chat. (implemented)
- [ReviewDB](review-db/) — Reviews on user profiles. (implemented)
- [Dearrow](dearrow/) — Calmer YouTube embed titles and thumbnails. (implemented)
- [HideMedia](hide-media/) — Hide attachments and embeds on single messages. (implemented)
- [RevealAllSpoilers](reveal-all-spoilers/) — Reveal every spoiler in a message at once. (implemented)
- [UnsuppressEmbeds](unsuppress-embeds/) — Bring back suppressed embeds. (implemented)
- [ValidUser](valid-user/) — Fixes mentions showing as unknown user. (implemented)
- [ValidReply](valid-reply/) — Fixes reply previews that fail to load. (implemented)
- [JumpToTop](jump-to-top/) — Jump to the first message in a channel. (implemented)
- [PinDMs](pin-dms/) — Pin private channels to the top of your DM list. (implemented)
- [KeepCurrentChannel](keep-current-channel/) — Returns to your channel after switching accounts. (implemented)
- [NewGuildSettings](new-guild-settings/) — Auto-mute and configure servers when you join. (implemented)

## Tier 2

- [MessageLogger](message-logger/) — Local-only log of deleted and edited messages. Gear opens the log. (implemented)
- [SilentTyping](silent-typing/) — Hide that you are typing. Account-risk note: client mods break Discord ToS. (implemented)
- [CustomRPC](custom-rpc/) — Custom Rich Presence on your profile. (implemented)
- [SpotifyControls](spotify-controls/) — Now Playing pill; tap to insert, presence while it plays. (implemented)
- [SpotifyShareCommands](spotify-share-commands/) — Send /track, /album or /artist to share Now Playing. (implemented)
- [MusicRichPresence](music-rich-presence/) — Last.fm now-playing as your Discord presence. (implemented)
- [AddAttachments](add-attachments/) — Long-press your own message to add a file to it. (implemented)
- [ExpressionManager](expression-manager/) — Long-press a custom emoji message to clone it to your server. (implemented)
- [BetterSearch](better-search/) — Search operator bar: from:, in:, has:, before:, after:. (implemented)
- [ShowHiddenChannels](show-hidden-channels/) — Partial: lists channels Cordz knows about, hidden ones marked. Gear opens the list. (implemented)
- [NoTrack](no-track/) — Blocks Discord analytics, metrics and crash reporting requests. (implemented)
- [AlwaysTrust](always-trust/) — Skips the untrusted domain / suspicious file popup. (implemented)
- [DisableCallIdle](disable-call-idle/) — Dismisses DM call idle/AFK prompts automatically. (implemented)
- [VolumeBooster](volume-booster/) — Coming: iOS caps app volume at the system maximum, so Cordz cannot boost past it yet. (coming)
- [AlwaysAnimate](always-animate/) — Keeps animated avatars, decorations and GIFs animating. (implemented)
- [EditUsers](edit-users/) — Rename how users appear in your client. (implemented)
- [Decor](decor/) — Your Decor avatar decoration, rendered locally. (implemented)
- [USRBG](usrbg/) — Your USRBG profile banner, rendered locally. (implemented)
- [FakeProfileThemes](fake-profile-themes/) — Profile colours encoded in bios, rendered for Cordz users. (implemented)
- [MoreQuickReactions](more-quick-reactions/) — Extra quick reactions bar over the composer. (implemented)
- [MessageLinkEmbeds](message-link-embeds/) — Preview card for linked Discord messages. (implemented)
- [ImplicitRelationships](implicit-relationships/) — Relationship data Cordz has cached. Gear opens it. (implemented)
- [MutualGroupDMs](mutual-group-dms/) — Group DMs Cordz knows about. Gear opens the list. (implemented)
- [ShowConnections](show-connections/) — Connected-account data from cached relationships. Gear opens it. (implemented)
- [BetterFolders](better-folders/) — Server counts on folder labels in the rail. (implemented)
- [ImageZoom](image-zoom/) — Long-press any image for a full-screen zoom viewer. (implemented)

## Astral plugins

Cordz also runs third-party astral plugins through its clean-room compatibility layer. Astral-source plugin folders present in this directory are credited to the astral project (https://github.com/astral-app/astral, AGPL-3.0); Cordz itself is clean-built and not a fork. Coverage: [docs/astral-compat.md](../docs/astral-compat.md) inventories all 228 `astral.*` APIs across the 100-plugin corpus (176 implemented, 51 partial, 1 unsupported; 15 plugins expected to load, 83 partial, 2 blocked at import).

Astral-source folders currently in `plugins/`:

- [Avatar Radius](avatar-radius/) — Changes avatar corner radius (importable, compat expectation: partial)
- [Fake Nitro](fake-nitro/) — Sends emojis and stickers you can't use as links, shows other people's as real ones, and unlocks Nitro themes and app icons on this device. (blocked at import in Cordz (premium bypass / adblock), will not load)
- [Larpcord Larp](larp/) — Larpcord larp plugin (placeholder) (importable, compat expectation: unknown)

To import one: download the plugin `.zip` or folder, then in Discord open Cordz > Cordz > Import astral plugin, pick it in Files, review the declared permissions and network hosts on the permission sheet, and enable it. Unsupported API calls are named in Cordz > Diagnostics, never silent. Fake-nitro and adblock plugins are blocked at import, always.
