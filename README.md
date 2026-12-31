<div align="center">

<img src="assets/logo.svg" width="160" alt="Cordz logo" />

<h1>Cordz</h1>

<b>A native client mod for Discord on iOS.</b>

109 built-in plugins, themes and astral plugin support, in a grey Settings menu that feels like Discord's own.

<br />

[![Stars](https://img.shields.io/github/stars/dmanase2030/Cordz?style=for-the-badge&labelColor=0c0c0c&color=ff6fb5)](https://github.com/dmanase2030/Cordz/stargazers)
[![Version](https://img.shields.io/badge/version-1.0.0--beta.12-ff6fb5?style=for-the-badge&labelColor=0c0c0c)](CHANGELOG.md)
[![Plugins](https://img.shields.io/badge/built--in_plugins-109-ff6fb5?style=for-the-badge&labelColor=0c0c0c)](plugins/README.md)
[![Platform](https://img.shields.io/badge/platform-iOS-ff6fb5?style=for-the-badge&labelColor=0c0c0c)](#installation)

[Plugins](plugins/README.md) · [Astral compatibility](docs/astral-compat.md) · [Changelog](CHANGELOG.md)

</div>

## Contents

- **For Users:** [What Is Cordz?](#what-is-cordz) · [Features](#features) · [Installation](#installation) · [Honest Status](#honest-status)
- **For Developers:** [Plugins](#plugins) · [Developing Cordz](#developing-cordz) · [Architecture](#architecture)
- **Project:** [Contributing](#contributing) · [License](#license) · [Acknowledgements](#acknowledgements)

## For Users

### What Is Cordz?

Cordz is a clean-built iOS tweak that adds a mod menu to Discord. Shake your phone anywhere in Discord to open it, or tap the Cordz pill Cordz pins over Settings-like surfaces. The menu opens as a Settings sheet with a **cordz** category at the top — **cordz, plugins, design, marketplace, updates** — above Discord's own Account Settings rows. The marketplace is the built-in catalog only: Get enables a built-in mod or applies a theme, nothing downloads.

Inspired by [astral](https://astral.llc) ([astral-app/astral](https://github.com/astral-app/astral)): how its plugins, themes and settings behave was studied and reimplemented clean-room in Cordz. No astral code is used, Cordz is not a fork, and astral itself is AGPL-3.0. The Vencord/BetterDiscord catalogs are likewise reference and inspiration; every mod here is an original Cordz implementation.

Everything defaults OFF. Appearance mods apply across Discord surfaces defensively and restore originals when toggled off. Hook groups are isolated with Diagnostics counters, and safe mode arms in the constructor, so a bad launch pauses hooks instead of looping.

### Features

| Feature | Description |
| --- | --- |
| Plugins | [109 built-in mod cards](plugins/README.md) in Tier 1 and Tier 2 sections, with search, author, version chip, toggle, and a gear where a mod has settings or a viewer. Honest counts in beta.12: 64 working, 44 partial, 1 coming (VolumeBooster, blocked by the iOS volume cap). Working mods run on the send path, response/gateway data rewriting, or Cordz-owned command/gear/overlay surfaces; partial mods have real code on some surfaces only and say so on their card; the coming mod has a disabled toggle. Data-fed mods need one Discord relaunch after enabling so Cordz can read the uncompressed gateway feed. |
| Astral plugin support | Import an astral plugin `.zip` or folder from Files and run it sandboxed on the Pluto runtime through Cordz's clean-room compatibility layer. See [docs/astral-compat.md](docs/astral-compat.md) for coverage. |
| Native settings | A cordz category in Discord's Settings: cordz, plugins, design, marketplace, updates, in the trimmed grey style. |
| Design | Themes / Icons / Emoji / Fonts / Sounds / Shaders / Bundles chips. 28 themes including **Cordz Pink**, **Discord** (restores the original) and 22 BetterDiscord palette ports (ClearVision, Tokyo Night, Nord, SoftX, Fluent, system24 and more, credited in Design) recolor the whole Discord UI immediately with Apply / Applied; Customize theme (pick an accent, the palette follows) and Import Theme (.css/.json/.toml from Files) apply live; icon, emoji and font packs arrive in a later beta and say so in-menu. |
| Updates | Version and What's New replay. Every new version shows its What's New sheet on first load. |
| Safe mode and Diagnostics | Safe mode status with a force toggle, Diagnostics counters with Copy diagnostics, and a full reset, all on the Cordz page. |

Cordz will never ship fake Nitro, ad blocking, premium spoofing or paywall removal — not in its own mods, and not through imported plugins either: fake-nitro and adblock plugin imports are blocked at import.

### Installation

Cordz is in beta: the current version is **1.0.0-beta.12**. There is no public download yet; builds are made from this repository.

| Platform | Package |
| --- | --- |
| iOS, sideloaded | Build the IPA in CircleCI (below), sign with ESign or your usual sideloading tool, install over Discord. |
| iOS, jailbroken | `make package` builds a plain `.deb`. |

To build the sideload IPA:

1. CircleCI > Cordz > **Trigger Pipeline** on branch `main` — a fresh trigger, not Rerun.
2. Add parameter `ipa_url` = direct link to your decrypted Discord IPA. Optional `bundle_id` bakes in your certificate's App ID.
3. Download `cordz-1.0.0-beta.12.ipa` from the `build-ipa` job's Artifacts (`cordz-ipa/`), sign with ESign, install over Discord.
4. Open Discord: What's New should show on first load, and a shake opens Cordz. Screenshot the menu and Cordz > Diagnostics and send both back.

No `ipa_url` means checks only: static checks on Linux, no Mac credits spent.

### Honest Status

Beta 2 is **static-checked only**: balanced delimiters, no-emoji scan, banned-feature scan, settings-key audit, version consistency, shell and YAML validity. It has not been compiled or run on a device yet — device testing is in progress, and the first CircleCI build plus an ESign install and screenshots are the real proof. Cordz is not proven or stable yet; treat every toggle as a beta test.

If Discord crashes on launch, safe mode pauses hooks on the next launch and only the menu loads — shake to open Cordz and copy Diagnostics.

## For Developers

### Plugins

Every mod is catalogued as a package in [plugins/](plugins/): one folder per mod with `manifest.toml` + `README.md`, generated from the tweak catalog by `scripts/generate-plugins.py` so the catalog cannot drift, plus a machine-readable [plugins/index.json](plugins/index.json).

Cordz also runs astral plugins. Import a plugin `.zip` or folder from Files; Cordz parses `manifest.toml`, shows the declared permissions and network hosts before enabling, and runs the plugin sandboxed on Pluto 0.14.0 (MIT, fetched pinned and checksummed in CI, never vendored), implementing the `astral.*` surface in original code. Coverage today, from [docs/astral-compat.md](docs/astral-compat.md): 228 APIs inventoried across the 100-plugin corpus, 176 implemented, 51 partial with named limits, 1 unsupported (`web.inject`); 15 plugins expected to load, 83 partial, 2 blocked at import. Discord API calls clone Discord's own in-memory request template — tokens are never read, stored, or logged. Unsupported or partial API calls are named in Diagnostics, never silent.

### Developing Cordz

```bash
make checks                          # static checks (scripts/checks.py)
cargo test --manifest-path rust/cordz-core/Cargo.toml  # Rust core unit tests
make build IPA=path/to/discord.ipa   # build the sideload IPA locally
make package                         # plain .deb
python3 scripts/generate-plugins.py  # regenerate plugins/ from the catalog
```

`CORDZ_NO_PLUTO=1` builds without the Pluto runtime if the interpreter subset ever blocks a build; plugin import and Diagnostics still work and plugins report the runtime as unavailable.

Change every version reference in one commit (`version.txt`, the tweak version constant, CHANGELOG, this README, What's New content, the CI artifact name) and grep for the stale version before pushing. `scripts/checks.py` enforces version consistency, the plugin catalog sync, the no-emoji rule and the banned-feature wording.

### Architecture

Cordz is a Rust core with a native shell, not a UI-batch rewriter:

- **Rust core** (`rust/cordz-core`, original code): plugin lifecycle/permissions/storage model, theme palette resolution and color mapping, catalog counts, settings-key rules. Pure logic, unit-tested with `cargo test`, called from the shell through a small C FFI (`tweak/Sources/CDCore.h`, panic-guarded).
- **Objective-C shell** (`tweak/Sources`): everything UIKit/Phoenix — menu UI, Settings injection, network/gateway hooks, theme recolor walk, Pluto plugin runtime bridge. Defensive, shape-guarded hooks over Discord's own surfaces and API traffic, each mod default-off and isolated behind safe mode and Diagnostics counters.

`scripts/build-rust.sh` builds the core for `aarch64-apple-ios` and stages `tweak/vendor/rust/libcordz_core.a` for the Theos link. CI installs Rust and requires it (`CORDZ_REQUIRE_RUST=1`); a machine without cargo still builds, using identical Objective-C fallback paths for the core logic.

| Path | Contents |
| --- | --- |
| [`rust/cordz-core`](rust/cordz-core) | Rust core: plugin lifecycle/permissions, theme palette + color mapping, catalog counts, settings rules. `cargo test` runs its unit tests. |
| [`tweak/Sources`](tweak/Sources) | Objective-C shell: settings store, mod catalog (`CDData`), mod apply paths, menu UI, astral compatibility shim and Pluto runtime bridge, Rust FFI header (`CDCore.h`). |
| [`plugins`](plugins) | One package folder per mod (`manifest.toml` + `README.md`), generated from the catalog, plus `index.json`. |
| [`docs`](docs) | [Astral compatibility matrix](docs/astral-compat.md). |
| [`scripts`](scripts) | Static checks, plugin catalog generator, astral coverage inventory, IPA and Pluto fetchers, CI pipeline. |
| [`.circleci`](.circleci) | Checks on every push; IPA build when `ipa_url` is supplied. |
| [`assets`](assets) | The Cordz logo. |

## Project

### Contributing

1. Run `make checks` before committing; it must pass.
2. Keep every mod default-off, shape-guarded, and honest: a mod that cannot fire says so on its card instead of shipping a dead toggle.
3. Icons, not emoji, in every interface and document.
4. No fake Nitro, no ad blocking, no premium spoofing — in mods, plugins, or docs.
5. Keep account data, IPAs and decrypted binaries out of the repository.

### License

No license has been set for Cordz yet. Until one is added, all rights are reserved by the author.

### Acknowledgements

- [astral](https://astral.llc) ([astral-app/astral](https://github.com/astral-app/astral)) — inspired by astral: its plugin, theme and settings behavior and public plugin format were studied and reimplemented clean-room; no astral code is used. astral itself is AGPL-3.0.
- [Vencord](https://github.com/Vendicated/Vencord) — mod ideas from its public plugin catalog; original Cordz implementations.
- [BetterDiscord](https://betterdiscord.app) — theme palettes and plugin ideas from its public catalogs, authors credited in Design and on mod cards; palette ports and original Cordz implementations, no CSS or code copied.
- [Pluto](https://github.com/PlutoLang/Pluto) — the Lua runtime, MIT license.
- Menu layout: Dieu's approved Cordz mockup.
