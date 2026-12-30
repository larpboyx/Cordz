# SpotifyControls

Partial: Now Playing pill from iOS system player; tap to insert. Presence while it plays.

- Tier: 2
- Status: partial
- Version: 1.0.0-beta.11
- Icon: SF Symbol `music.note`
- Permissions used: `gateway.send`, `ui.toasts`

Partial: real code, unreliable surface. The card is in Cordz > Plugins with 

No gear settings; the toggle is the whole control.

This is a catalog package for a mod built into Cordz itself, generated
from the canonical catalog in `tweak/Sources/CDData.m` by
`scripts/generate-plugins.py`. There is no `main.lua`: the apply path
lives in the tweak's native code, and a Lua shim would be fake.

Inspiration: Vencord's public plugin catalog (feature idea and name).
Implementation: original Cordz code, no Vencord or astral code copied.
