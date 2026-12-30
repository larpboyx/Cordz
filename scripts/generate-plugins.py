#!/usr/bin/env python3
"""Generate plugins/<mod-id>/ catalog packages from the canonical mod
catalog in tweak/Sources/CDData.m, so the packages cannot drift from
the tweak. Run after any catalog change; scripts/checks.py verifies
the generated output matches the catalog.

Each built-in package is manifest.toml + README.md only. There is
deliberately no main.lua for built-ins: these mods are built into
Cordz itself, and the astral compat shim's settings API is per-plugin
storage, so a Lua shim toggling a built-in mod would be fake. See
plugins/README.md.

Astral-source plugin folders added alongside the catalog (extra dirs
with their own manifest.toml, and astral files such as main.lua /
i18n/ inside catalog folders) are indexed with source "astral" but
never written, modified or deleted by this script. The denied .js
files in plugins/ are likewise never touched. This script only
writes generated catalog manifests/READMEs, plugins/index.json and
plugins/README.md, and deletes nothing.
"""
import json
import pathlib
import re

try:
    import tomllib
except ModuleNotFoundError:  # very old Python; manifest fields fall back to regex
    tomllib = None

ROOT = pathlib.Path(__file__).resolve().parent.parent
PLUGINS = ROOT / "plugins"

# Permissions each mod uses, in the astral manifest vocabulary.
# Default is ui.patch (defensive Discord-surface styling).
PERMISSIONS = {
    "clear-urls": ["discord.messages"],
    "anonymise-file-names": ["discord.messages", "files.read"],
    "no-reply-mention": ["discord.messages"],
    "silent-message-toggle": ["discord.messages"],
    "text-replace": ["discord.messages"],
    "send-timestamps": ["discord.messages"],
    "translate": ["discord.messages", "network"],
    "custom-commands": ["discord.messages", "ui.composer"],
    "character-counter": ["ui.composer"],
    "preview-message": ["ui.composer", "ui.dialogs"],
    "more-quick-reactions": ["ui.composer"],
    "voice-download": ["files.read"],
    "add-attachments": ["discord.messages", "discord.api", "files.read"],
    "expression-manager": ["discord.api", "ui.message_actions"],
    "copy-emoji-markdown": ["ui.message_actions"],
    "hide-media": ["ui.message_actions"],
    "message-logger": ["events.gateway", "storage"],
    "silent-typing": ["gateway.send"],
    "custom-rpc": ["gateway.send"],
    "spotify-controls": ["gateway.send", "ui.toasts"],
    "spotify-share-commands": ["discord.messages"],
    "music-rich-presence": ["gateway.send", "network"],
    "no-track": ["network"],
    "user-messages-pronouns": ["network"],
    "review-db": ["network", "ui.patch"],
    "dearrow": ["network", "ui.patch"],
    "decor": ["network", "ui.patch"],
    "usrbg": ["network", "ui.patch"],
    "message-link-embeds": ["discord.api", "ui.insert"],
    "member-count": ["discord.guilds", "ui.insert"],
    "server-info": ["discord.guilds", "ui.dialogs"],
    "permissions-viewer": ["discord.permissions", "ui.dialogs"],
    "show-hidden-channels": ["discord.guilds", "ui.dialogs"],
    "implicit-relationships": ["discord.relationships", "ui.dialogs"],
    "mutual-group-dms": ["discord.relationships", "ui.dialogs"],
    "show-connections": ["discord.relationships", "ui.dialogs"],
    "relationship-notifier": ["events.gateway", "ui.toasts"],
    "one-ping-per-dm": ["events.gateway"],
    "typing-indicator": ["events.gateway", "ui.patch"],
    "new-guild-settings": ["discord.guilds", "discord.api"],
    "keep-current-channel": ["storage", "ui.navigate"],
    "pin-dms": ["storage", "ui.patch"],
    "jump-to-top": ["ui.navigate"],
    "better-search": ["ui.insert"],
    "picture-in-picture": ["ui.patch", "media"],
    "image-zoom": ["ui.dialogs"],
    "view-icons": ["ui.dialogs"],
    "volume-booster": ["media"],
}
NETWORK_HOSTS = {
    "translate": ["translate.googleapis.com"],
    "review-db": ["manti.vendicated.dev"],
    "dearrow": ["sponsor.ajay.app"],
    "decor": ["decor.fieryflames.dev"],
    "usrbg": ["usrbg.is-hardly.online"],
    "user-messages-pronouns": ["pronoundb.org"],
    "music-rich-presence": ["ws.audioscrobbler.com"],
}

ENTRY = re.compile(
    r'@\{@"id": @"(?P<id>[a-z0-9-]+)", @"status": @"(?P<status>implemented|partial|coming)", '
    r'@"name": @"(?P<name>[^"]+)",\s*\n\s*@"description": @"(?P<description>[^"]+)", '
    r'@"author": @"(?P<author>[^"]+)",\s*\n\s*@"version": @"(?P<version>[^"]+)", '
    r'@"icon": @"(?P<icon>[^"]+)", @"gear": @"(?P<gear>[^"]*)"\}'
)

# Astral-source plugins blocked at import in the tweak (premium bypass /
# adblock). Indexed as blocked; the import block itself lives in
# tweak/Sources/CDAstral.m and is not touched here.
BLOCKED_ASTRAL = {"fake-nitro", "youtube-adblock"}


def parse_manifest(path):
    """Best-effort manifest.toml fields; {} when unparseable."""
    try:
        text = path.read_text(errors="ignore")
    except OSError:
        return {}
    if tomllib is not None:
        try:
            data = tomllib.loads(text)
            return {k: data[k] for k in ("id", "name", "description", "version")
                    if isinstance(data.get(k), str)}
        except Exception:
            return {}
    out = {}
    for key in ("id", "name", "description", "version"):
        m = re.search(rf'^{key}\s*=\s*"([^"]*)"', text, re.M)
        if m:
            out[key] = m.group(1)
    return out


def compat_expectations():
    """Per-plugin load/partial/blocked lists from docs/astral-compat.md."""
    doc = ROOT / "docs" / "astral-compat.md"
    out = {}
    if not doc.exists():
        return out
    section = None
    for line in doc.read_text(errors="ignore").splitlines():
        if line.startswith("### "):
            section = {"Expected to load": "load", "Partial": "partial",
                       "Blocked": "blocked"}.get(line[4:].strip())
        elif section and line.startswith("`"):
            for pid in re.findall(r"`([a-z0-9-]+)`", line):
                out[pid] = section
    return out


def astral_plugins(catalog_ids):
    """Extra plugin dirs that are not Cordz catalog packages."""
    compat = compat_expectations()
    found = []
    if not PLUGINS.is_dir():
        return found
    for folder in sorted(p for p in PLUGINS.iterdir() if p.is_dir()):
        if folder.name in catalog_ids:
            continue
        fields = parse_manifest(folder / "manifest.toml")
        blocked = folder.name in BLOCKED_ASTRAL
        entry = {
            "id": folder.name,
            "name": fields.get("name", folder.name),
            "description": fields.get("description", ""),
            "version": fields.get("version", ""),
            "source": "astral",
            "status": "blocked" if blocked else "importable",
            "compat": compat.get(folder.name, "unknown"),
        }
        if blocked:
            entry["reason"] = "blocked at import in Cordz (premium bypass / adblock)"
        found.append(entry)
    return found


def catalog():
    data = (ROOT / "tweak/Sources/CDData.m").read_text()
    tier_two_at = data.index("tierTwoMods")
    mods = []
    for m in ENTRY.finditer(data):
        mod = m.groupdict()
        mod["tier"] = 2 if m.start() > tier_two_at else 1
        mods.append(mod)
    return mods


def toml_str(value):
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def manifest(mod, version):
    perms = PERMISSIONS.get(mod["id"], ["ui.patch"])
    lines = [
        "# Generated by scripts/generate-plugins.py from tweak/Sources/CDData.m.",
        "# Do not edit by hand; edit the catalog and re-run the generator.",
        f"id = {toml_str(mod['id'])}",
        f"name = {toml_str(mod['name'])}",
        f"description = {toml_str(mod['description'])}",
        f"version = {toml_str(version)}",
        f"tier = {mod['tier']}",
        f"status = {toml_str(mod['status'])}",
        f"icon = {toml_str(mod['icon'])}",
        "built_in = true",
        "permissions = [" + ", ".join(toml_str(p) for p in perms) + "]",
    ]
    hosts = NETWORK_HOSTS.get(mod["id"])
    if hosts:
        lines.append(
            "network_hosts = [" + ", ".join(toml_str(h) for h in hosts) + "]"
        )
    lines += ["", "[[authors]]", f"name = {toml_str(mod['author'])}", ""]
    return "\n".join(lines)


def readme(mod, version):
    status = (
        "Implemented in Cordz " + version + ". Toggle it in Cordz > Plugins; "
        "it defaults OFF like every Cordz mod."
        if mod["status"] == "implemented"
        else "Partial: real code, unreliable surface. The card is in Cordz > Plugins with "
        if mod["status"] == "partial"
        else "Coming in a later beta. The card is in Cordz > Plugins with "
        "the toggle disabled; it is not faked as working."
    )
    gear = (
        f"Gear settings: {mod['gear']}."
        if mod["gear"]
        else "No gear settings; the toggle is the whole control."
    )
    perms = ", ".join(f"`{p}`" for p in PERMISSIONS.get(mod["id"], ["ui.patch"]))
    return f"""# {mod['name']}

{mod['description']}

- Tier: {mod['tier']}
- Status: {mod['status']}
- Version: {version}
- Icon: SF Symbol `{mod['icon']}`
- Permissions used: {perms}

{status}

{gear}

This is a catalog package for a mod built into Cordz itself, generated
from the canonical catalog in `tweak/Sources/CDData.m` by
`scripts/generate-plugins.py`. There is no `main.lua`: the apply path
lives in the tweak's native code, and a Lua shim would be fake.

Inspiration: Vencord's public plugin catalog (feature idea and name).
Implementation: original Cordz code, no Vencord or astral code copied.
"""


def index_readme(mods, version, astral):
    lines = [
        '<p align="center"><img src="../assets/logo.svg" alt="Cordz logo" width="96"></p>',
        "",
        "# Cordz plugins",
        "",
        f"{len(mods)} built-in Cordz plugins, catalogued: "
        f"Tier 1 {sum(1 for m in mods if m['tier'] == 1)}, "
        f"Tier 2 {sum(1 for m in mods if m['tier'] == 2)}; "
        f"{sum(1 for m in mods if m['status'] == 'implemented')} implemented, "
        f"{sum(1 for m in mods if m['status'] == 'partial')} partial, "
        f"{sum(1 for m in mods if m['status'] == 'coming')} coming. "
        f"Catalog version {version}, matching the tweak. "
        f"Plus {len(astral)} astral-source plugin folder(s) present in "
        "this directory (see Astral plugins below).",
        "",
        "Each built-in folder is a catalog package (`manifest.toml` + "
        "`README.md`) generated from the canonical catalog in "
        "`tweak/Sources/CDData.m` by `scripts/generate-plugins.py`, so it "
        "cannot drift from the tweak. These mods are built into Cordz "
        "itself — toggle them in Cordz > Plugins, everything defaults "
        "OFF. The generated packages have no `main.lua`: the apply paths "
        "are native tweak code, and the astral compat shim's settings "
        "API is per-plugin storage, so a Lua shim toggling a built-in "
        "mod would be fake. Astral-source files added into a folder "
        "(for example `main.lua` and `i18n/`) are left exactly as "
        "added. Machine-readable index: [index.json](index.json).",
        "",
    ]
    for tier in (1, 2):
        lines += [f"## Tier {tier}", ""]
        for mod in mods:
            if mod["tier"] != tier:
                continue
            lines.append(
                f"- [{mod['name']}]({mod['id']}/) — {mod['description']} "
                f"({mod['status']})"
            )
        lines.append("")
    lines += [
        "## Astral plugins",
        "",
        "Cordz also runs third-party astral plugins through its clean-room "
        "compatibility layer. Astral-source plugin folders present in "
        "this directory are credited to the astral project "
        "(https://github.com/astral-app/astral, AGPL-3.0); Cordz itself "
        "is clean-built and not a fork. Coverage: "
        "[docs/astral-compat.md](../docs/astral-compat.md) inventories all "
        "228 `astral.*` APIs across the 100-plugin corpus "
        "(176 implemented, 51 partial, 1 unsupported; 15 plugins expected "
        "to load, 83 partial, 2 blocked at import).",
        "",
    ]
    if astral:
        lines += ["Astral-source folders currently in `plugins/`:", ""]
        for entry in astral:
            note = (
                "blocked at import in Cordz (premium bypass / adblock), "
                "will not load"
                if entry["status"] == "blocked"
                else f"importable, compat expectation: {entry['compat']}"
            )
            desc = f" — {entry['description']}" if entry["description"] else ""
            lines.append(
                f"- [{entry['name']}]({entry['id']}/){desc} ({note})"
            )
        lines.append("")
    lines += [
        "To import one: download the plugin `.zip` or folder, then in "
        "Discord open Cordz > Cordz > Import astral plugin, pick it in "
        "Files, review the declared permissions and network hosts on the "
        "permission sheet, and enable it. Unsupported API calls are named "
        "in Cordz > Diagnostics, never silent. Fake-nitro and adblock "
        "plugins are blocked at import, always.",
        "",
    ]
    return "\n".join(lines)


def main():
    version = (ROOT / "version.txt").read_text().strip()
    mods = catalog()
    if not mods:
        raise SystemExit("no catalog entries parsed from CDData.m; refusing to generate")
    PLUGINS.mkdir(exist_ok=True)
    for mod in mods:
        folder = PLUGINS / mod["id"]
        folder.mkdir(exist_ok=True)
        # Never overwrite a manifest that is not ours (astral-source
        # overlay added into a catalog folder, e.g. always-animate).
        manifest_path = folder / "manifest.toml"
        existing = manifest_path.read_text(errors="ignore") if manifest_path.exists() else ""
        if not existing or "Generated by scripts/generate-plugins.py" in existing:
            manifest_path.write_text(manifest(mod, version))
        readme_path = folder / "README.md"
        existing_readme = readme_path.read_text(errors="ignore") if readme_path.exists() else ""
        if not existing_readme or "catalog package for a mod built into Cordz" in existing_readme:
            readme_path.write_text(readme(mod, version))
    astral = astral_plugins({m["id"] for m in mods})
    entries = [
        {
            "id": m["id"],
            "name": m["name"],
            "tier": m["tier"],
            "status": m["status"],
            "source": "cordz",
            "description": m["description"],
            "icon": m["icon"],
            "permissions": PERMISSIONS.get(m["id"], ["ui.patch"]),
        }
        for m in mods
    ] + astral
    index = {
        "version": version,
        "count": len(entries),
        "built_in_count": len(mods),
        "astral_count": len(astral),
        "plugins": entries,
    }
    (PLUGINS / "index.json").write_text(json.dumps(index, indent=2) + "\n")
    (PLUGINS / "README.md").write_text(index_readme(mods, version, astral))
    print(
        f"generated {len(mods)} built-in plugin packages + indexed "
        f"{len(astral)} astral-source folder(s) at version {version}"
    )


if __name__ == "__main__":
    main()
