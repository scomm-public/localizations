#!/usr/bin/env bash
# Merge public-repo translation sources into a single ARB directory for pack builds.
#
# Usage:
#   ./tools/prepare_arb_catalog.sh app/lib/core/localizations/l10n dist/arb_catalog
#
# Merges key by key, not file by file. For each locale the app's bundled
# (bootstrap) ARB is the base, then catalog/, full/ and bootstrap/ from this repo
# are overlaid in that order. A key's value comes from:
#   1. the last overlay that has it human-locked (x-scomm-locked: true);
#   2. otherwise the app's bundled ARB, when its value is a real translation
#      (differs from English), because those strings ship in the binary and
#      are newer than the catalog;
#   3. otherwise the last overlay that has it;
#   4. otherwise the app's value (an English placeholder).
# Keys that English no longer has are dropped. English is copied from the app.
set -euo pipefail

APP_L10N="${1:?app l10n directory}"
OUT="${2:?output arb directory}"

mkdir -p "$OUT"

python3 - "$APP_L10N" "$OUT" catalog full bootstrap <<'PY'
import json
import sys
from pathlib import Path

app_dir = Path(sys.argv[1])
out_dir = Path(sys.argv[2])
overlay_dirs = [Path(d) for d in sys.argv[3:]]

LOCKED = "x-scomm-locked"


def load(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def messages(arb: dict) -> list[str]:
    return [k for k in arb if not k.startswith("@")]


def locked(arb: dict, key: str) -> bool:
    meta = arb.get(f"@{key}")
    return isinstance(meta, dict) and meta.get(LOCKED) is True


english_path = app_dir / "app_en.arb"
english = load(english_path)
english_keys = messages(english)
(out_dir / "app_en.arb").write_text(
    english_path.read_text(encoding="utf-8"), encoding="utf-8"
)

locales: set[str] = set()
for d in [app_dir, *overlay_dirs]:
    if d.is_dir():
        for p in d.glob("app_*.arb"):
            locales.add(p.stem.removeprefix("app_"))
locales.discard("en")

for locale in sorted(locales):
    name = f"app_{locale}.arb"
    app_path = app_dir / name
    base = load(app_path) if app_path.is_file() else {}
    overlays = [load(d / name) for d in overlay_dirs if (d / name).is_file()]

    merged: dict = {"@@locale": locale}
    stats = {"app": 0, "overlay": 0, "locked": 0, "placeholder": 0}
    for key in english_keys:
        source = None
        for arb in reversed(overlays):
            if key in arb and locked(arb, key):
                source, kind = arb, "locked"
                break
        if source is None and key in base and base[key] != english[key]:
            source, kind = base, "app"
        if source is None:
            for arb in reversed(overlays):
                if key in arb:
                    source, kind = arb, "overlay"
                    break
        if source is None and key in base:
            source, kind = base, "placeholder"
        if source is None:
            continue
        merged[key] = source[key]
        meta = source.get(f"@{key}")
        if isinstance(meta, dict):
            merged[f"@{key}"] = meta
        stats[kind] += 1

    (out_dir / name).write_text(
        json.dumps(merged, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    total = sum(stats.values())
    print(
        f"{locale}: {total}/{len(english_keys)} keys "
        f"(app {stats['app']}, overlay {stats['overlay']}, "
        f"locked {stats['locked']}, english placeholder {stats['placeholder']})"
    )

print(f"Prepared {len(locales) + 1} ARB file(s) in {out_dir}")
PY
