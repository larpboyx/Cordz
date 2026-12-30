# MusicRichPresence

Partial: last.fm now-playing as your Discord presence.

- Tier: 2
- Status: partial
- Version: 1.0.0-beta.8
- Icon: SF Symbol `headphones`
- Permissions used: `gateway.send`, `network`

Partial: real code, unreliable surface. The card is in Cordz > Plugins with 

Gear settings: user= and key= (Last.fm API key) lines.

This is a catalog package for a mod built into Cordz itself, generated
from the canonical catalog in `tweak/Sources/CDData.m` by
`scripts/generate-plugins.py`. There is no `main.lua`: the apply path
lives in the tweak's native code, and a Lua shim would be fake.

Inspiration: Vencord's public plugin catalog (feature idea and name).
Implementation: original Cordz code, no Vencord or astral code copied.
