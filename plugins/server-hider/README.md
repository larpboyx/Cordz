# ServerHider

Partial: hide servers from your server list by name or ID. BetterDiscord idea by DevilBro.

- Tier: 2
- Status: partial
- Version: 1.0.0-beta.11
- Icon: SF Symbol `eye.slash.fill`
- Permissions used: `ui.patch`

Partial: real code, unreliable surface. The card is in Cordz > Plugins with 

Gear settings: Servers to hide, one name or ID per line.

This is a catalog package for a mod built into Cordz itself, generated
from the canonical catalog in `tweak/Sources/CDData.m` by
`scripts/generate-plugins.py`. There is no `main.lua`: the apply path
lives in the tweak's native code, and a Lua shim would be fake.

Inspiration: Vencord's public plugin catalog (feature idea and name).
Implementation: original Cordz code, no Vencord or astral code copied.
