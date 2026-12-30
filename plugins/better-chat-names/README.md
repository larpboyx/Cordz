# BetterChatNames

Channel names read clean: capitalised, dashes and underscores become spaces. BetterDiscord idea.

- Tier: 2
- Status: implemented
- Version: 1.0.0-beta.6
- Icon: SF Symbol `text.bubble.fill`
- Permissions used: `ui.patch`

Implemented in Cordz 1.0.0-beta.6. Toggle it in Cordz > Plugins; it defaults OFF like every Cordz mod.

No gear settings; the toggle is the whole control.

This is a catalog package for a mod built into Cordz itself, generated
from the canonical catalog in `tweak/Sources/CDData.m` by
`scripts/generate-plugins.py`. There is no `main.lua`: the apply path
lives in the tweak's native code, and a Lua shim would be fake.

Inspiration: Vencord's public plugin catalog (feature idea and name).
Implementation: original Cordz code, no Vencord or astral code copied.
