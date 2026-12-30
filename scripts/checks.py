#!/usr/bin/env python3
"""Cordz static checks. Run locally (make checks) and in CI on every push.

These are static checks only: they do not prove the tweak compiles or runs.
Compile/device proof is Dieu's CircleCI build + ESign install + screenshot.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
errors = []


def read(rel):
    p = ROOT / rel
    return p.read_text() if p.exists() else ""


version = read("version.txt").strip()
settings = read("tweak/Sources/CDSettings.m")
m = re.search(r'CDVersion = @"([^"]+)"', settings)
if not m or m.group(1) != version:
    errors.append(f"CDVersion {m.group(1) if m else 'missing'} != version.txt {version}")
if f"## {version}" not in read("CHANGELOG.md"):
    errors.append(f"CHANGELOG.md has no '## {version}' entry")
if f'@"{version}"' not in settings:
    errors.append(f"CDSettings.m changelog has no entry for {version}")
if f"cordz-{version}.ipa" not in read("README.md"):
    errors.append(f"README.md does not name cordz-{version}.ipa")

plist = read("tweak/Cordz.plist")
if "com.hammerandchisel.discord" not in plist:
    errors.append("tweak/Cordz.plist is missing com.hammerandchisel.discord")

# Stale version strings anywhere except the changelog history.
for path in sorted(ROOT.rglob("*")):
    if path.is_dir() or "vendor" in path.parts or ".git" in path.parts:
        continue
    if path.suffix not in {".m", ".mm", ".x", ".h", ".md", ".yml", ".sh", ".py", ".txt", ".toml", ".json"}:
        continue
    if path.name in {"CHANGELOG.md", "checks.py"}:
        continue
    rel_parts = path.relative_to(ROOT).parts
    if rel_parts[0] == "plugins" and len(rel_parts) > 2:
        # Astral-source files inside plugin folders (main.lua, i18n/,
        # lib/, tests/, astral manifests) carry their own versions.
        manifest_text = read(f"plugins/{rel_parts[1]}/manifest.toml")
        if "built_in = true" not in manifest_text:
            continue
        if path.name not in {"manifest.toml", "README.md"}:
            continue
    if path.name in {"better-youtube-embeds.js", "fake-nitro.js", "spotify-crack.js"}:
        continue
    text = path.read_text(errors="ignore")
    if path.name == "CDSettings.m":
        # What's New history entries keep their own version keys.
        text = re.sub(r'@"1\.0\.0-beta\.\d+"\s*:', "", text)
    for found in re.findall(r"1\.0\.0-beta\.\d+", text):
        if found != version:
            errors.append(f"{path.relative_to(ROOT)}: stale version {found}")

EMOJI = re.compile(
    "[\U0001F300-\U0001FAFF\u2600-\u27BF\uFE0F]"
)
# Marketplace returned at Dieu's word (beta.7) as the built-in catalog
# only; the premium/adblock bans stay.
BANNED = re.compile(r"fake[- ]?nitro|adblock|spotifycrack", re.I)
BANNED_OK = re.compile(r"block|exclud|never|no |not |without|refus", re.I)

sources = sorted((ROOT / "tweak/Sources").glob("*.[mhx]")) + sorted(
    (ROOT / "tweak/Sources").glob("*.mm")
)
for src in sources:
    text = src.read_text()
    # Balanced delimiters, ignoring string/char literals and comments.
    stripped = re.sub(r'@"(?:\\.|[^"\\])*"', '""', text)
    stripped = re.sub(r'"(?:\\.|[^"\\])*"', '""', stripped)
    stripped = re.sub(r"//[^\n]*", "", stripped)
    stripped = re.sub(r"/\*.*?\*/", "", stripped, flags=re.S)
    for open_c, close_c in [("{", "}"), ("(", ")"), ("[", "]")]:
        if stripped.count(open_c) != stripped.count(close_c):
            errors.append(f"{src.name}: unbalanced {open_c}{close_c}")
    if EMOJI.search(text):
        errors.append(f"{src.name}: emoji found (SF Symbols only)")
    for i, line in enumerate(text.splitlines(), 1):
        if BANNED.search(line) and not BANNED_OK.search(line):
            errors.append(f"{src.name}:{i}: banned feature wording: {line.strip()[:80]}")

# Settings-key audit: every catalog mod id must be wired or honestly marked.
# Statuses: implemented (working by construction), partial (real code,
# only fires on some surfaces/data), coming (no reachable apply path).
# Implemented and partial ids must appear in the feature sources; coming
# ids may be absent (no code yet) or present (dead-on-Phoenix code kept
# for a future surface). Partial is never counted as implemented.
data = read("tweak/Sources/CDData.m")
features = read("tweak/Sources/CDFeatures.m") + read("tweak/Sources/CDMods.m") + read("tweak/Sources/CDModsUI.m")
catalog = re.findall(
    r'@"id": @"([a-z0-9-]+)", @"status": @"(implemented|partial|coming)"', data
)
if not catalog:
    errors.append("CDData.m: no catalog entries parsed")
# Any catalog-shaped entry with an unknown status would be silently
# dropped by the regex above; catch it instead of miscounting.
for mid, status in re.findall(r'@"id": @"([a-z0-9-]+)", @"status": @"([^"]+)"', data):
    if status not in {"implemented", "partial", "coming"}:
        errors.append(f"mod {mid} has unknown status {status!r}")
implemented = {mid for mid, status in catalog if status == "implemented"}
partial = {mid for mid, status in catalog if status == "partial"}
coming = {mid for mid, status in catalog if status == "coming"}
for mid in sorted(implemented | partial):
    if f'@"{mid}"' not in features:
        status = "implemented" if mid in implemented else "partial"
        errors.append(f"mod {mid} marked {status} but absent from feature sources")
ids = [mid for mid, _ in catalog]
if len(ids) != len(set(ids)):
    errors.append("CDData.m: duplicate mod ids")

# plugins/: the built-in Cordz catalog packages must match CDData
# exactly. Extra plugin dirs are allowed as astral-source plugins when
# they carry a parseable manifest.toml, and extra files inside any
# plugin dir (main.lua, i18n/, lib/, tests/, ...) are allowed, so
# astral plugins can be added without breaking CI. The denied .js
# files and astral-source folders are exempt from the emoji/banned
# scans (those scans guard Cordz's own code/catalog/docs). The
# fake-nitro/adblock import block in the tweak is separate and stays.
DENIED_JS = {"better-youtube-embeds.js", "fake-nitro.js", "spotify-crack.js"}
BLOCKED_ASTRAL = {"fake-nitro", "youtube-adblock"}
try:
    import tomllib
except ModuleNotFoundError:
    tomllib = None


def manifest_fields(folder):
    path = ROOT / "plugins" / folder / "manifest.toml"
    if not path.exists():
        return None
    text = path.read_text(errors="ignore")
    if tomllib is not None:
        try:
            data = tomllib.loads(text)
        except Exception:
            return None
        return {k: data[k] for k in ("id", "name", "description", "version")
                if isinstance(data.get(k), str)}
    out = {}
    for key in ("id", "name", "description", "version"):
        m = re.search(rf'^{key}\s*=\s*"([^"]*)"', text, re.M)
        if m:
            out[key] = m.group(1)
    return out or None


tier_two_at = data.index("tierTwoMods") if "tierTwoMods" in data else len(data)
full_catalog = {}
for m in re.finditer(
    r'@"id": @"([a-z0-9-]+)", @"status": @"(implemented|partial|coming)", @"name": @"([^"]+)"',
    data,
):
    full_catalog[m.group(1)] = {
        "status": m.group(2),
        "name": m.group(3),
        "tier": 2 if m.start() > tier_two_at else 1,
    }
plugins_dir = ROOT / "plugins"
astral_dirs = set()
if not plugins_dir.is_dir():
    errors.append("plugins/ missing (run scripts/generate-plugins.py)")
else:
    entries = {p.name for p in plugins_dir.iterdir()}
    folders = {p.name for p in plugins_dir.iterdir() if p.is_dir()}
    missing = set(full_catalog) - folders
    if missing:
        errors.append(f"plugins/ missing catalog folders {sorted(missing)}")
    astral_dirs = folders - set(full_catalog)
    for folder in sorted(astral_dirs):
        if manifest_fields(folder) is None:
            errors.append(
                f"plugins/{folder}: astral-source folder needs a "
                "parseable manifest.toml"
            )
    allowed_files = {"README.md", "index.json"} | DENIED_JS
    extra_files = {e for e in entries - folders if e not in allowed_files}
    if extra_files:
        errors.append(f"plugins/: unexpected files {sorted(extra_files)}")
    for mid, info in sorted(full_catalog.items()):
        manifest = read(f"plugins/{mid}/manifest.toml")
        readme = read(f"plugins/{mid}/README.md")
        if not manifest or not readme:
            errors.append(f"plugins/{mid}: missing manifest.toml or README.md")
            continue
        if "Generated by scripts/generate-plugins.py" in manifest:
            for field, want in [
                ("id", mid),
                ("name", info["name"]),
                ("status", info["status"]),
                ("version", version),
            ]:
                if f'{field} = "{want}"' not in manifest:
                    errors.append(f"plugins/{mid}/manifest.toml: {field} != {want}")
            if f"tier = {info['tier']}" not in manifest:
                errors.append(f"plugins/{mid}/manifest.toml: tier != {info['tier']}")
        elif manifest_fields(mid) is None:
            # Astral-source manifest overlaid into a catalog folder:
            # allowed, but it must at least parse.
            errors.append(f"plugins/{mid}/manifest.toml: unparseable")
        if f"# {info['name']}" not in readme:
            errors.append(f"plugins/{mid}/README.md: title != {info['name']}")
    index_text = read("plugins/index.json")
    try:
        import json as _json

        index = _json.loads(index_text)
        indexed = {p["id"]: p for p in index.get("plugins", [])}
        cordz_indexed = {i for i, p in indexed.items() if p.get("source") == "cordz"}
        astral_indexed = {i for i, p in indexed.items() if p.get("source") == "astral"}
        if cordz_indexed != set(full_catalog):
            errors.append("plugins/index.json: cordz ids != catalog")
        if astral_indexed != astral_dirs:
            errors.append(
                "plugins/index.json: astral ids != astral-source folders "
                f"(index {sorted(astral_indexed)}, folders {sorted(astral_dirs)}); "
                "re-run scripts/generate-plugins.py"
            )
        if index.get("count") != len(indexed):
            errors.append("plugins/index.json: count != entries")
        if index.get("built_in_count") != len(full_catalog):
            errors.append("plugins/index.json: built_in_count != catalog")
        if index.get("astral_count") != len(astral_dirs):
            errors.append("plugins/index.json: astral_count != astral-source folders")
        for mid, info in full_catalog.items():
            entry = indexed.get(mid, {})
            if (entry.get("name"), entry.get("tier"), entry.get("status")) != (
                info["name"],
                info["tier"],
                info["status"],
            ):
                errors.append(f"plugins/index.json: {mid} name/tier/status mismatch")
        for folder in sorted(astral_dirs):
            entry = indexed.get(folder, {})
            want_status = "blocked" if folder in BLOCKED_ASTRAL else "importable"
            if entry.get("status") != want_status:
                errors.append(
                    f"plugins/index.json: {folder} status != {want_status}"
                )
    except Exception as exc:  # noqa: BLE001 - report, do not crash checks
        errors.append(f"plugins/index.json: unparseable ({exc})")
    if "astral-compat" not in read("plugins/README.md"):
        errors.append("plugins/README.md does not link docs/astral-compat.md")
    # Emoji/banned scans: Cordz's own catalog packages + index/README.
    # Astral-source folders, astral overlays and denied files exempt.
    scan_paths = [plugins_dir / "README.md", plugins_dir / "index.json"]
    for mid in sorted(full_catalog):
        manifest = read(f"plugins/{mid}/manifest.toml")
        if "Generated by scripts/generate-plugins.py" in manifest:
            scan_paths.append(plugins_dir / mid / "manifest.toml")
        scan_paths.append(plugins_dir / mid / "README.md")
    for path in scan_paths:
        if not path.exists():
            continue
        text = path.read_text(errors="ignore")
        if EMOJI.search(text):
            errors.append(f"{path.relative_to(ROOT)}: emoji found (SF Symbols only)")
        if path.name == "index.json":
            continue  # machine index; astral entries validated structurally above
        for i, line in enumerate(text.splitlines(), 1):
            if BANNED.search(line) and not BANNED_OK.search(line):
                errors.append(
                    f"{path.relative_to(ROOT)}:{i}: banned feature wording: "
                    f"{line.strip()[:80]}"
                )

for script in sorted((ROOT / "scripts").glob("*.sh")):
    text = script.read_text()
    if "tokify" in text.lower():
        errors.append(f"{script.name}: leftover Tokify branding")

if "astral-compat" not in read("README.md"):
    errors.append("README.md does not link docs/astral-compat.md")
if not (ROOT / "docs" / "astral-compat.md").exists():
    errors.append("docs/astral-compat.md missing (run scripts/astral_coverage.py)")

if errors:
    print("\n".join(errors))
    sys.exit(1)
print(
    f"Cordz {version}: checks passed "
    f"({len(catalog)} built-in mods: {len(implemented)} implemented, "
    f"{len(partial)} partial, {len(coming)} coming; "
    f"{len(astral_dirs)} astral-source plugin folder(s))"
)
