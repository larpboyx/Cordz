# Cordz — repo rules

- **What's New, every release.** Bump `CDVersion`
  (`tweak/Sources/CDSettings.m`), `version.txt`, and `CHANGELOG.md`
  together, add the entry to `+changelog`, and update README artifact
  names — all version references change in ONE commit, never split across
  push batches (CI checks run on every intermediate commit). The sheet
  shows on first load of that version (`cordz.whatsNew.seen`), never
  reshows for the same version, and stays replayable from Updates.
- **Normal Discord Settings is the spec.** (Dieu, beta.7: "Make the cordz
  tab like the normal setting.") Sheet #1a1a1e, cards #2c2c32 radius 20 at
  16pt margins, plain white icons with no tiles, blurple #5865f2 primary
  buttons/switches, section labels like "Account Settings", lowercase
  cordz category rows cordz / plugins / design / marketplace / updates
  above Discord's Account Settings rows. Marketplace is the built-in
  catalog only (Get enables a built-in mod or applies a theme; no
  downloads, no store backend). What's New keeps its grey sheet.
- **Icons only.** SF Symbols in native code, no emoji anywhere in the UI.
- **Out of scope, always:** fake Nitro, ad blocking, premium spoofing,
  paywall removal — including imported astral plugins, which are blocked
  at import. Do not add rows for these.
- **Clean-built code.** Cordz is not a fork of astral and copies no astral
  or Vencord code. Feature ideas and plugin-format facts are fine with
  credit; implementations are original. Discord-internal hooks are
  defensive (shape guards, no-op when absent) so an update disables a
  feature, never crashes the app.
- **Never fake a feature.** A mod is "implemented" only with a defensive
  apply path in CDFeatures; otherwise the card says Coming in a later
  beta and the toggle stays disabled. Unsupported astral.* APIs are
  named in Diagnostics, never silent.
- **Stability over breadth.** Constructor arms safe mode and installs
  nothing; hooks defer until active; every mod defaults OFF; hook groups
  are isolated with counters in Diagnostics.
- Settings persist in NSUserDefaults under `cordz.*` keys
  (`cordz.mod.<id>`, `cordz.design.theme`, `cordz.whatsNew.seen`,
  `cordz.diag.*`, `cordz.astral.*`).
- Build: CircleCI (fresh Trigger Pipeline on main with `ipa_url`
  parameter, optional `bundle_id`; IPA in `build-ipa` Artifacts as
  `cordz-ipa/`; checks job on every push), or `make build` /
  `make package` locally. Pluto is fetched pinned + checksummed by
  `scripts/fetch-pluto.sh`, never vendored; `CORDZ_NO_PLUTO=1` is the
  fallback build. Static checks are not a compile; say so.
