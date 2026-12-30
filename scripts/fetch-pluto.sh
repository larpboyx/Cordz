#!/usr/bin/env bash
# Fetches the pinned Pluto source Cordz compiles for astral plugin support.
#
# Pluto (https://github.com/PlutoLang/Pluto) is MIT-licensed; astral plugins
# are Pluto files (a Lua 5.5 superset: fn, !=, string interpolation), so
# plain Lua cannot parse them. The tarball is pinned by version AND sha256,
# verified before anything is extracted, and lands in tweak/vendor/pluto
# (gitignored) so megabytes of interpreter source never enter this repo.
set -euo pipefail

PLUTO_VERSION="0.14.0"
PLUTO_SHA256="228d0f7bd520c859db2d700212d2ba344cf849277efefb0c086195127775c0e0"
PLUTO_URL="https://github.com/PlutoLang/Pluto/archive/refs/tags/${PLUTO_VERSION}.tar.gz"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="$ROOT/tweak/vendor/pluto"
MARKER="$DEST/.cordz-pluto-version"

# iOS 15 deployment target vs the iOS 27.3 SDK's libc++: the out-of-line
# std::operator<<(ostream, string) symbol ([abi:nqe220106]) only exists in
# newer libc++, so any kept Soup source streaming a std::string fails to
# link at min-target 15.0 even with -lc++. Rewrite those stream insertions
# to ostream::write (ancient symbol, same output) in the fetched copy.
# Idempotent; fails loud if upstream text changes under the pin.
patch_ostream_string() {
  python3 - "$DEST" <<'PYEOF'
import pathlib, sys
dest = pathlib.Path(sys.argv[1])
edits = [
    ("src/vendor/Soup/soup/Oid.cpp",
     "\t\treturn os << v.toString();",
     "\t\tconst std::string s = v.toString();\n"
     "\t\tos.write(s.data(), (std::streamsize)s.size());\n"
     "\t\treturn os;"),
    ("src/vendor/Soup/soup/Mixed.cpp",
     "\t\tos << v.toString();",
     "\t\tconst std::string s = v.toString();\n"
     "\t\tos.write(s.data(), (std::streamsize)s.size());"),
    ("src/vendor/Soup/soup/stringifyable.hpp",
     "return os << v.toString(); \\",
     "const ::std::string s = v.toString(); \\\n"
     "os.write(s.data(), (::std::streamsize)s.size()); \\\n"
     "return os; \\"),
    ("src/vendor/Soup/soup/ObfusString.hpp",
     "\t\t\tos << str.str();",
     "\t\t\tconst std::string s = str.str();\n"
     "\t\t\tos.write(s.data(), (std::streamsize)s.size());"),
    ("src/vendor/Soup/soup/log.cpp",
     "\t\tstd::cout << msg;",
     "\t\tstd::cout.write(msg.data(), (std::streamsize)msg.size());"),
    ("src/vendor/Soup/soup/os.cpp",
     "\t\t\targsof << std::move(flatargs);",
     "\t\t\targsof.write(flatargs.data(), (std::streamsize)flatargs.size());"),
    ("src/vendor/Soup/soup/Regex.cpp",
     "\t\t\tss << std::move(str);",
     "\t\t\tss.write(str.data(), (std::streamsize)str.size());"),
    ("src/vendor/Soup/soup/Regex.cpp",
     "\t\tss << node_to_graphviz_dot_string(node);",
     "\t\t{ const std::string s = node_to_graphviz_dot_string(node);\n"
     "\t\t  ss.write(s.data(), (std::streamsize)s.size()); }"),
    ("src/vendor/Soup/soup/Regex.cpp",
     "\t\t\tss << node_to_graphviz_dot_string(node->getSuccessTransition());",
     "\t\t\t{ const std::string s = node_to_graphviz_dot_string(node->getSuccessTransition());\n"
     "\t\t\t  ss.write(s.data(), (std::streamsize)s.size()); }"),
    ("src/vendor/Soup/soup/Regex.cpp",
     "\t\t\tss << node_to_graphviz_dot_string(node->getRollbackTransition());",
     "\t\t\t{ const std::string s = node_to_graphviz_dot_string(node->getRollbackTransition());\n"
     "\t\t\t  ss.write(s.data(), (std::streamsize)s.size()); }"),
    ("src/vendor/Soup/soup/Regex.cpp",
     "\t\tss << \"label=\" << string::escape(toFullString()) << \";\\n\";",
     "\t\tss << \"label=\";\n"
     "\t\t{ const std::string s = string::escape(toFullString());\n"
     "\t\t  ss.write(s.data(), (std::streamsize)s.size()); }\n"
     "\t\tss << \";\\n\";"),
]
for rel, old, new in edits:
    p = dest / rel
    text = p.read_text()
    if old in text:
        p.write_text(text.replace(old, new))
        print(f"patched {rel}: ostream<<string -> ostream::write")
    elif new in text:
        print(f"already patched {rel}")
    else:
        sys.exit(f"fetch-pluto: expected text not found in {rel}; "
                 "upstream changed, update the ostream patch")

# ostream::write needs basic_ostream defined, not just forward-declared.
# ObfusString.hpp only had <string>/<string_view> (the << overload compiled
# on the forward declaration; .write does not), and Oid.cpp relied on
# <istream> dragging <ostream> in. The other rewritten files already
# include <ostream>/<iostream>/<fstream>/<sstream> directly.
includes = [
    ("src/vendor/Soup/soup/ObfusString.hpp",
     "#include <string>\n",
     "#include <ostream> // basic_ostream for os.write (Cordz patch)\n"
     "#include <string>\n"),
    ("src/vendor/Soup/soup/Oid.cpp",
     "#include <istream>\n",
     "#include <istream>\n"
     "#include <ostream> // basic_ostream for os.write (Cordz patch)\n"),
]
for rel, anchor, new in includes:
    p = dest / rel
    text = p.read_text()
    if "#include <ostream>" in text:
        print(f"already patched {rel}: <ostream> include")
    elif anchor in text:
        p.write_text(text.replace(anchor, new, 1))
        print(f"patched {rel}: added <ostream> include")
    else:
        sys.exit(f"fetch-pluto: include anchor not found in {rel}; "
                 "upstream changed, update the ostream patch")
PYEOF
}

if [ -f "$MARKER" ] && [ "$(cat "$MARKER")" = "$PLUTO_VERSION" ] && [ -f "$DEST/src/lua.h" ]; then
  patch_ostream_string
  echo "Pluto $PLUTO_VERSION already fetched"
  exit 0
fi

mkdir -p "$ROOT/tweak/vendor"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "==> fetching Pluto $PLUTO_VERSION"
curl -fsSL --retry 3 -o "$TMP/pluto.tar.gz" "$PLUTO_URL"

if command -v sha256sum >/dev/null 2>&1; then
  ACTUAL="$(sha256sum "$TMP/pluto.tar.gz" | awk '{print $1}')"
else
  ACTUAL="$(shasum -a 256 "$TMP/pluto.tar.gz" | awk '{print $1}')"
fi
if [ "$ACTUAL" != "$PLUTO_SHA256" ]; then
  echo "Pluto checksum mismatch: got $ACTUAL, expected $PLUTO_SHA256" >&2
  echo "Refusing to build against unverified source." >&2
  exit 1
fi

rm -rf "$DEST"
mkdir -p "$DEST"
tar -xzf "$TMP/pluto.tar.gz" -C "$TMP"
cp -R "$TMP/Pluto-${PLUTO_VERSION}/." "$DEST/"
patch_ostream_string
printf '%s' "$PLUTO_VERSION" > "$MARKER"
echo "==> Pluto $PLUTO_VERSION ready in tweak/vendor/pluto (MIT, see its LICENSE)"
