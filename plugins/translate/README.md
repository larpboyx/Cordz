# Translate

Translate messages without leaving Discord.

- Tier: 1
- Status: implemented
- Version: 1.0.0-beta.11
- Icon: SF Symbol `character.bubble`
- Permissions used: `discord.messages`, `network`

Implemented in Cordz 1.0.0-beta.11. Toggle it in Cordz > Plugins; it defaults OFF like every Cordz mod.

Gear settings: Target language code, e.g. en or es.

This is a catalog package for a mod built into Cordz itself, generated
from the canonical catalog in `tweak/Sources/CDData.m` by
`scripts/generate-plugins.py`. There is no `main.lua`: the apply path
lives in the tweak's native code, and a Lua shim would be fake.

Inspiration: Vencord's public plugin catalog (feature idea and name).
Implementation: original Cordz code, no Vencord or astral code copied.
