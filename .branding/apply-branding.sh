#!/usr/bin/env bash
# Apply custom web branding (logos + mascot family + product name) on top of a
# clean Octop checkout. Master copy lives OUTSIDE any repo:
#   ~/Documents/octop-branding-kit/{apply-branding.sh, xiaozhi-mark.png}
# Assets are read from the script's own directory, so the kit survives git
# operations. The repo-local .branding/ copy (brand/xiaozhi branch, for CI)
# behaves identically.
#
# Idempotent: safe to re-run after every upstream sync / `git pull`.
#
# Usage: apply-branding.sh [--no-build] [--dir DIR] [--repo REPO]
#   --no-build  replace assets but skip `make build-frontend`
#   --dir DIR   apply to DIR (e.g. a `git archive` staging tree); skips the
#               git restore step and the build
#   --repo REPO apply to that repo working copy (default: git toplevel of CWD)
# Env: BRAND_NAME  product name for tab title / PWA (default: 小智)
set -euo pipefail

KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$KIT/xiaozhi-mark.png"
BRAND_NAME="${BRAND_NAME:-小智}"

DO_BUILD=1
TARGET=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-build) DO_BUILD=0 ;;
    --dir) TARGET="$2"; shift ;;
    --repo) TARGET="$2"; shift ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
  shift
done

if [[ -z "$TARGET" ]]; then
  TARGET="$(git rev-parse --show-toplevel 2>/dev/null || true)"
fi
if [[ -z "$TARGET" || ! -d "$TARGET" ]]; then
  echo "error: no target repo (run inside a checkout or pass --dir/--repo)" >&2
  exit 1
fi
if [[ ! -f "$SRC" ]]; then
  echo "error: missing source asset $SRC" >&2
  exit 1
fi

PUB="$TARGET/dashboard/public"
LOCALES="$TARGET/dashboard/src/locales"

# 1. Restore tracked originals so `git pull` never conflicts (working copies only).
if git -C "$TARGET" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  git -C "$TARGET" checkout -- \
    dashboard/public/logo_horizontal_dark.png \
    dashboard/public/logo_horizontal_white.png \
    dashboard/public/logo_mark.svg \
    dashboard/public/logo_vertical_dark.svg \
    dashboard/public/logo_vertical_white.svg \
    dashboard/public/favico.svg \
    dashboard/public/offline.html \
    dashboard/public/manifest.json \
    dashboard/public/pwa-192.png \
    dashboard/public/pwa-512.png \
    dashboard/public/apple-touch-icon.png \
    dashboard/public/octop-mascot-empty.png \
    dashboard/public/octop-mascot-peek.webp \
    dashboard/public/octop-mascot-type.webp \
    dashboard/public/octop-mascot-tasks.png \
    dashboard/index.html \
    dashboard/src/locales/en.json \
    dashboard/src/locales/zh.json 2>/dev/null || true
fi

# 2. Horizontal wordmark slots (login / header / sidebar / brand loading).
cp "$SRC" "$PUB/logo_horizontal_dark.png"
cp "$SRC" "$PUB/logo_horizontal_white.png"

# 3. SVG assets from the PNG: sidebar mark + favicon + vertical logos.
python3 - "$SRC" "$PUB/logo_mark.svg" "$PUB/favico.svg" \
  "$PUB/logo_vertical_dark.svg" "$PUB/logo_vertical_white.svg" <<'EOF'
import base64, struct, sys

src, mark_path, favico_path, vert_dark, vert_white = sys.argv[1:6]
data = open(src, "rb").read()
w, h = struct.unpack(">II", data[16:24])
b64 = base64.b64encode(data).decode()

open(mark_path, "w").write(
    f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" '
    f'viewBox="0 0 {w} {h}"><image width="{w}" height="{h}" '
    f'href="data:image/png;base64,{b64}"/></svg>'
)

def square_svg(size: int, pad_ratio: float) -> str:
    """Square SVG with the logo meet-fit centered."""
    box = int(size * (1 - 2 * pad_ratio))
    dw, dh = box, int(box * h / w)
    if dh > box:
        dh, dw = box, int(box * w / h)
    x, y = (size - dw) // 2, (size - dh) // 2
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" '
        f'viewBox="0 0 {size} {size}"><image x="{x}" y="{y}" width="{dw}" height="{dh}" '
        f'href="data:image/png;base64,{b64}"/></svg>'
    )

open(favico_path, "w").write(square_svg(512, 0.12))
# Vertical logos are only referenced by the SW precache list, but replace them
# too so no Octop-branded asset survives anywhere.
vert = square_svg(512, 0.10)
open(vert_dark, "w").write(vert)
open(vert_white, "w").write(vert)
EOF

# 4. Raster images via Pillow:
#    - PWA icons: white square tiles (192 / 512 / apple-touch 180)
#    - mascot-empty: 512x512 TRANSPARENT square, logo ~88%
#    - mascot-peek/type: same-size TRANSPARENT canvases as the originals
#      (352x320 / 856x812), logo meet-fit ~88% -> layout geometry preserved
#    - mascot-tasks: 600x600 TRANSPARENT square
uv run --with pillow python3 - "$SRC" \
  "$PUB/pwa-192.png" "$PUB/pwa-512.png" "$PUB/apple-touch-icon.png" \
  "$PUB/octop-mascot-empty.png" "$PUB/octop-mascot-peek.webp" \
  "$PUB/octop-mascot-type.webp" "$PUB/octop-mascot-tasks.png" <<'EOF'
import sys

from PIL import Image

src, p192, p512, apple, m_empty, m_peek, m_type, m_tasks = sys.argv[1:9]
logo = Image.open(src).convert("RGBA")


def fitted(size_w: int, size_h: int, ratio: float) -> tuple[int, int, int, int]:
    box_w, box_h = int(size_w * ratio), int(size_h * ratio)
    w, h = logo.size
    s = min(box_w / w, box_h / h)
    dw, dh = int(w * s), int(h * s)
    return (size_w - dw) // 2, (size_h - dh) // 2, dw, dh


def tile(path: str, size: int) -> None:
    canvas = Image.new("RGBA", (size, size), (255, 255, 255, 255))
    x, y, dw, dh = fitted(size, size, 0.80)
    canvas.alpha_composite(logo.resize((dw, dh), Image.LANCZOS), (x, y))
    canvas.convert("RGB").save(path, "PNG")


def transparent(path: str, size_w: int, size_h: int, ratio: float = 0.88, webp: bool = False) -> None:
    canvas = Image.new("RGBA", (size_w, size_h), (0, 0, 0, 0))
    x, y, dw, dh = fitted(size_w, size_h, ratio)
    canvas.alpha_composite(logo.resize((dw, dh), Image.LANCZOS), (x, y))
    if webp:
        canvas.save(path, "WEBP", lossless=True, quality=100, method=6)
    else:
        canvas.save(path, "PNG")


tile(p192, 192)
tile(p512, 512)
tile(apple, 180)
transparent(m_empty, 512, 512)
transparent(m_peek, 352, 320, webp=True)
transparent(m_type, 856, 812, webp=True)
transparent(m_tasks, 600, 600)
EOF

# 5. Product name in HTML / locales / offline page / manifest.
IDX="$TARGET/dashboard/index.html"
sed -i "s|<title>Octop</title>|<title>${BRAND_NAME}</title>|" "$IDX"
sed -i "s|name=\"apple-mobile-web-app-title\" content=\"Octop\"|name=\"apple-mobile-web-app-title\" content=\"${BRAND_NAME}\"|" "$IDX"
sed -i "s|alt=\"Octop\"|alt=\"${BRAND_NAME}\"|g" "$IDX"
sed -i "s|\"pageTitle\": \"Octop\"|\"pageTitle\": \"${BRAND_NAME}\"|" \
  "$LOCALES/en.json" "$LOCALES/zh.json"
sed -i "s|<title>Octop — 离线中</title>|<title>${BRAND_NAME} — 离线中</title>|" \
  "$PUB/offline.html"
python3 - "$PUB/manifest.json" "$BRAND_NAME" <<'EOF'
import json, sys

path, name = sys.argv[1], sys.argv[2]
with open(path) as f:
    d = json.load(f)
d["name"] = name
d["short_name"] = name
with open(path, "w") as f:
    json.dump(d, f, ensure_ascii=False, indent=2)
    f.write("\n")
EOF

echo "[branding] ${BRAND_NAME}: logos + favico + vertical svgs + PWA icons + mascot family (empty/peek/type/tasks) + titles/manifest -> $TARGET"

if [[ "$DO_BUILD" == 1 && -e "$TARGET/.git" ]]; then
  make -C "$TARGET" build-frontend
fi

echo "[branding] done."