# SplitLargeMessages

Coming: split over-2000-character messages into several sends. Needs a send queue Cordz does not have yet. BetterDiscord idea by DevilBro.

- Tier: 2
- Status: coming
- Version: 1.0.0-beta.7
- Icon: SF Symbol `text.append`
- Permissions used: `ui.patch`

Coming in a later beta. The card is in Cordz > Plugins with the toggle disabled; it is not faked as working.

No gear settings; the toggle is the whole control.

This is a catalog package for a mod built into Cordz itself, generated
from the canonical catalog in `tweak/Sources/CDData.m` by
`scripts/generate-plugins.py`. There is no `main.lua`: the apply path
lives in the tweak's native code, and a Lua shim would be fake.

Inspiration: Vencord's public plugin catalog (feature idea and name).
Implementation: original Cordz code, no Vencord or astral code copied.
