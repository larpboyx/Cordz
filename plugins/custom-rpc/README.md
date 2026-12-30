# CustomRPC

Partial: custom Rich Presence on your profile.

- Tier: 2
- Status: partial
- Version: 1.0.0-beta.9
- Icon: SF Symbol `gamecontroller`
- Permissions used: `gateway.send`

Partial: real code, unreliable surface. The card is in Cordz > Plugins with 

Gear settings: name=, state=, details=, app_id= lines.

This is a catalog package for a mod built into Cordz itself, generated
from the canonical catalog in `tweak/Sources/CDData.m` by
`scripts/generate-plugins.py`. There is no `main.lua`: the apply path
lives in the tweak's native code, and a Lua shim would be fake.

Inspiration: Vencord's public plugin catalog (feature idea and name).
Implementation: original Cordz code, no Vencord or astral code copied.
