# LoadingQuotes

Coming: your own quotes on Discord's loading screen.

- Tier: 1
- Status: coming
- Version: 1.0.0-beta.8
- Icon: SF Symbol `quote.bubble`
- Permissions used: `ui.patch`

Coming in a later beta. The card is in Cordz > Plugins with the toggle disabled; it is not faked as working.

Gear settings: One quote per line.

This is a catalog package for a mod built into Cordz itself, generated
from the canonical catalog in `tweak/Sources/CDData.m` by
`scripts/generate-plugins.py`. There is no `main.lua`: the apply path
lives in the tweak's native code, and a Lua shim would be fake.

Inspiration: Vencord's public plugin catalog (feature idea and name).
Implementation: original Cordz code, no Vencord or astral code copied.
