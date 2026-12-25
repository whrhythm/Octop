#!/usr/bin/env bash
# Apply custom web branding (logos + mascot family + product name + UI text)
# on top of a clean Octop checkout. Master copy lives OUTSIDE any repo:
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
# Env overrides:
#   BRAND_NAME_ZH  product name for zh contexts (default: 小智)
#   BRAND_NAME_EN  product name for en contexts (default: Xiaozhi)
#   BRAND_NAME     legacy alias, forces both (default unset)
set -euo pipefail

# Windows runners default python file I/O + stdio to legacy code pages
# (cp1252/GBK); the brand name contains CJK. Force UTF-8 mode for every
# python invocation below (PEP 540/541, inherited by `uv run` children).
export PYTHONUTF8=1
export PYTHONIOENCODING=utf-8

KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$KIT/xiaozhi-mark.png"
if [[ -n "${BRAND_NAME:-}" ]]; then
  BRAND_NAME_ZH="${BRAND_NAME_ZH:-$BRAND_NAME}"
  BRAND_NAME_EN="${BRAND_NAME_EN:-$BRAND_NAME}"
else
  BRAND_NAME_ZH="${BRAND_NAME_ZH:-小智}"
  BRAND_NAME_EN="${BRAND_NAME_EN:-Xiaozhi}"
fi
BRAND_NAME="$BRAND_NAME_ZH"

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
    dashboard/src \
    desktop/src 2>/dev/null || true
fi

# 2. Horizontal wordmark slots (login / header / sidebar / brand loading).
cp "$SRC" "$PUB/logo_horizontal_dark.png"
cp "$SRC" "$PUB/logo_horizontal_white.png"

# 2b. Desktop shell splash logo assets — must stay byte-identical with the
# dashboard copies (enforced by desktop base.test.ts "壳启动横版标与仪表盘是同一对图").
DESKTOP_ASSETS="$TARGET/desktop/src/renderer/src/assets"
if [[ -d "$TARGET/desktop" ]]; then
  mkdir -p "$DESKTOP_ASSETS"
  cp "$SRC" "$DESKTOP_ASSETS/logo_horizontal_dark.png"
  cp "$SRC" "$DESKTOP_ASSETS/logo_horizontal_white.png"
fi

# 3. SVG assets from the PNG: sidebar mark + favicon + vertical logos +
# desktop error-page mark.
python3 - "$SRC" "$PUB/logo_mark.svg" "$PUB/favico.svg" \
  "$PUB/logo_vertical_dark.svg" "$PUB/logo_vertical_white.svg" \
  "$TARGET/desktop/src/renderer/src/assets/octop-mark.svg" <<'EOF'
import base64, os, struct, sys

src, mark_path, favico_path, vert_dark, vert_white = sys.argv[1:6]
desktop_mark = sys.argv[6] if len(sys.argv) > 6 else ""
data = open(src, "rb").read()
w, h = struct.unpack(">II", data[16:24])
b64 = base64.b64encode(data).decode()

mark_svg = (
    f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" '
    f'viewBox="0 0 {w} {h}"><image width="{w}" height="{h}" '
    f'href="data:image/png;base64,{b64}"/></svg>'
)
open(mark_path, "w").write(mark_svg)
if desktop_mark and os.path.isdir(os.path.dirname(desktop_mark)):
    open(desktop_mark, "w").write(mark_svg)

def square_svg(size: int, pad_ratio: float) -> str:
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
vert = square_svg(512, 0.10)
open(vert_dark, "w").write(vert)
open(vert_white, "w").write(vert)
EOF

# 4. Raster images via Pillow (PWA tiles + mascot family + desktop app icons).
# NOTE: invoke `python` (not `python3`) — on Windows runners the uv ephemeral
# env only ships python.exe, and a bare python3 would resolve to a system
# interpreter without pillow (ModuleNotFoundError: PIL).
uv run --no-project --with pillow python - "$SRC" \
  "$PUB/pwa-192.png" "$PUB/pwa-512.png" "$PUB/apple-touch-icon.png" \
  "$PUB/octop-mascot-empty.png" "$PUB/octop-mascot-peek.webp" \
  "$PUB/octop-mascot-type.webp" "$PUB/octop-mascot-tasks.png" \
  "$TARGET/desktop/src/resources/icon.png" "$TARGET/desktop/src/resources/icon.ico" <<'EOF'
import os
import sys

from PIL import Image

(src, p192, p512, apple, m_empty, m_peek, m_type, m_tasks,
 icon_png, icon_ico) = sys.argv[1:11]
logo = Image.open(src).convert("RGBA")


def fitted(size_w: int, size_h: int, ratio: float) -> tuple[int, int, int, int]:
    box_w, box_h = int(size_w * ratio), int(size_h * ratio)
    w, h = logo.size
    s = min(box_w / w, box_h / h)
    dw, dh = int(w * s), int(h * s)
    return (size_w - dw) // 2, (size_h - dh) // 2, dw, dh


def tile_canvas(size: int) -> Image.Image:
    canvas = Image.new("RGBA", (size, size), (255, 255, 255, 255))
    x, y, dw, dh = fitted(size, size, 0.80)
    canvas.alpha_composite(logo.resize((dw, dh), Image.LANCZOS), (x, y))
    return canvas


def tile(path: str, size: int) -> None:
    tile_canvas(size).convert("RGB").save(path, "PNG")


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

# Desktop app / tray / installer icon (Windows ico + Linux png): white square
# tile, logo centered. macOS icns and dmg backgrounds are out of scope.
if os.path.isdir(os.path.dirname(icon_png)):
    icon = tile_canvas(512).convert("RGB")
    icon.save(icon_png, "PNG")
    icon.save(icon_ico, "ICO", sizes=[(s, s) for s in (16, 24, 32, 48, 64, 128, 256)])
EOF

# 5. Product name in HTML / offline page / manifest (zh name).
#    Pure python, no `sed -i`: GNU and BSD sed disagree on `-i` and the macOS
#    runners ship BSD sed ("sed: -I or -i may not be used with stdin").
python3 - "$TARGET" "$BRAND_NAME_ZH" <<'EOF'
import json, sys

target, name = sys.argv[1], sys.argv[2]


def sub_file(path: str, pairs: list) -> None:
    with open(path) as f:
        content = f.read()
    for old, new in pairs:
        content = content.replace(old, new)
    with open(path, "w", newline="\n") as f:
        f.write(content)


sub_file(f"{target}/dashboard/index.html", [
    ("<title>Octop</title>", f"<title>{name}</title>"),
    ('name="apple-mobile-web-app-title" content="Octop"',
     f'name="apple-mobile-web-app-title" content="{name}"'),
    ('alt="Octop"', f'alt="{name}"'),
])
sub_file(f"{target}/dashboard/public/offline.html", [
    ("<title>Octop — 离线中</title>", f"<title>{name} — 离线中</title>"),
])

path = f"{target}/dashboard/public/manifest.json"
with open(path) as f:
    d = json.load(f)
d["name"] = name
d["short_name"] = name
with open(path, "w", newline="\n") as f:
    json.dump(d, f, ensure_ascii=False, indent=2)
    f.write("\n")
EOF

# 6. UI text rebrand: locale JSON values + dashboard TS/TSX strings + desktop.
#    Rules: only the standalone word "Octop" (word-boundary regex, so
#    identifiers like modeOctop/octopModels and lowercase octop CLI references
#    are untouched); URLs and "TencentCloud/Octop" repo paths are protected;
#    comments and console output are skipped; CJK-containing lines take the zh
#    name, everything else the en name.
python3 - "$TARGET" "$BRAND_NAME_ZH" "$BRAND_NAME_EN" <<'EOF'
import json, os, re, sys

target, zh, en = sys.argv[1], sys.argv[2], sys.argv[3]
NAME_RE = re.compile(r"(?<![A-Za-z0-9_])Octop(?![A-Za-z0-9_])")
URL_RE = re.compile(r"(?:https?://|github\.com/|TencentCloud/Octop)\S*")
CJK_RE = re.compile(r"[\u4e00-\u9fff]")
CJK_PUNCT = "\u4e00-\u9fff，。、：；！？（）《》【】"
report = []

def pick(line: str) -> str:
    return zh if CJK_RE.search(line) else en

def zh_despace(s: str) -> str:
    # 「如果喜欢 小智，」->「如果喜欢小智，」: drop spaces between CJK
    # (incl. full-width punctuation) and the zh brand name.
    s = re.sub(rf"(?<=[{CJK_PUNCT}]) {re.escape(zh)}", zh, s)
    return re.sub(rf"{re.escape(zh)} (?=[{CJK_PUNCT}])", zh, s)

# --- 6a. locale JSON values (dashboard + backend i18n) ---
def rebrand_json(path: str) -> int:
    with open(path) as f:
        raw = f.read()
    data = json.loads(raw)
    indent = 2
    for ln in raw.splitlines()[1:]:
        if ln.strip():
            indent = len(ln) - len(ln.lstrip(" "))
            break
    count = 0
    samples = []
    # per-file locale name: derived from filename (en.json -> en name, zh -> zh)
    base = os.path.basename(path)
    fname = en if base.startswith("en") else zh

    def walk2(o, key_path):
        nonlocal count
        if isinstance(o, dict):
            return {k: walk2(v, key_path + "." + k) for k, v in o.items()}
        if isinstance(o, list):
            return [walk2(v, key_path + f"[{i}]") for i, v in enumerate(o)]
        if isinstance(o, str) and "Octop" in o:
            # English article fix: "an Octop" -> "a Xiaozhi" (Xiaozhi starts
            # with a consonant sound). Do it before the generic substitution.
            base = o
            if fname is en:
                base = re.sub(r"\bAn Octop\b", f"A {en}", base)
                base = re.sub(r"\ban Octop\b", f"a {en}", base)
            protected = [m.span() for m in URL_RE.finditer(base)]
            out = []
            last = 0
            for m in NAME_RE.finditer(base):
                s, e = m.span()
                if any(ps <= s < pe for ps, pe in protected):
                    continue
                out.append(base[last:s]); out.append(fname); last = e
            out.append(base[last:])
            new = "".join(out)
            if fname is zh:
                new = zh_despace(new)
            if new != o:
                count += 1
                if len(samples) < 5:
                    samples.append((key_path, o[:70], new[:70]))
                return new
        return o

    data = walk2(data, "")
    if count:
        with open(path, "w", newline="\n") as f:
            json.dump(data, f, ensure_ascii=False, indent=indent)
            f.write("\n")
        report.append((path.replace(target + "/", ""), count, samples))
    return count

for loc in ("en", "zh"):
    for p in (f"{target}/dashboard/src/locales/{loc}.json",
              f"{target}/src/octop/i18n/{loc}.json"):
        if os.path.exists(p):
            rebrand_json(p)

# --- 6b. dashboard TS/TSX user-visible strings ---
tsx_count = 0
tsx_samples = []
src_root = f"{target}/dashboard/src"
for root, dirs, files in os.walk(src_root):
    dirs[:] = [d for d in dirs if d not in ("node_modules", "dist")]
    for fn in files:
        if not fn.endswith((".ts", ".tsx")) or ".test." in fn:
            continue
        p = os.path.join(root, fn)
        with open(p) as f:
            lines = f.readlines()
        changed = False
        for i, line in enumerate(lines):
            stripped = line.lstrip()
            if stripped.startswith(("//", "*", "/*")):
                continue
            if "console." in line:
                continue
            if "Octop" not in line or not NAME_RE.search(line):
                continue
            name = pick(line)
            protected = [m.span() for m in URL_RE.finditer(line)]
            out = []
            last = 0
            hits = 0
            for m in NAME_RE.finditer(line):
                s, e = m.span()
                if any(ps <= s < pe for ps, pe in protected):
                    continue
                if line[max(0, s - 3):s] == "cd ":
                    continue
                out.append(line[last:s]); out.append(name); last = e
                hits += 1
            out.append(line[last:])
            new = "".join(out)
            if name == zh:
                new = zh_despace(new)
            if new != line and hits:
                lines[i] = new
                changed = True
                tsx_count += hits
                if len(tsx_samples) < 8:
                    tsx_samples.append((p.replace(target + "/", "") + ":" + str(i + 1),
                                        line.strip()[:80], new.strip()[:80]))
        if changed:
            with open(p, "w", newline="\n") as f:
                f.writelines(lines)

# --- 6c. desktop exact-literal table (source + tests + workflow) ---
# Protected by absence: "Octop-portable-" zip names, "TencentCloud/Octop"
# GitHub API path, internal cache dirs, and lowercase octop CLI references.
DESKTOP_REPL = [
    ('"关于 Octop"', f'"关于{zh}"'),
    ('"About Octop"', f'"About {en}"'),
    ('message: "Octop"', f'message: "{en}"'),
    ('setToolTip("Octop")', f'setToolTip("{en}")'),
    ('startComputerUseOverlay(octopHome, "Octop")', f'startComputerUseOverlay(octopHome, "{en}")'),
    ('title: "Octop"', f'title: "{en}"'),
    ('alt="Octop"', f'alt="{en}"'),
    ('"Octop 无法启动"', f'"{zh}无法启动"'),
    ('Octop Desktop v', f'{en} Desktop v'),
    ('Octop 桌面端 v', f'{zh}桌面端 v'),
    ('请重新打开 Octop。', f'请重新打开{zh}。'),
    ('<title>Octop Theme Error</title>', f'<title>{en} Theme Error</title>'),
    ('const productName = "Octop"', f'const productName = "{en}"'),
    ('maintainer: "Octop"', f'maintainer: "{en}"'),
    ('Octop-desktop-', f'{en}-desktop-'),
]
desktop_count = 0
desktop_files = []
for base_dir in (f"{target}/desktop/src",):
    for root, dirs, files in os.walk(base_dir):
        dirs[:] = [d for d in dirs if d not in ("node_modules", "dist", "release")]
        for fn in files:
            if not fn.endswith((".ts", ".tsx", ".mjs")):
                continue
            p = os.path.join(root, fn)
            with open(p) as f:
                content = f.read()
            orig = content
            for old, new in DESKTOP_REPL:
                content = content.replace(old, new)
            if content != orig:
                with open(p, "w", newline="\n") as f:
                    f.write(content)
                desktop_count += 1
                desktop_files.append(p.replace(target + "/", ""))
# workflow artifact paths (brand branch only; no-op elsewhere)
wf = f"{target}/.github/workflows/octop-desktop.yml"
if os.path.exists(wf):
    with open(wf) as f:
        content = f.read()
    orig = content
    content = content.replace("Octop-desktop-", "Xiaozhi-desktop-")
    if content != orig:
        with open(wf, "w", newline="\n") as f:
            f.write(content)
        desktop_count += 1
        desktop_files.append(".github/workflows/octop-desktop.yml")

# --- 6d. built-in browser default start URL -> self-hosted airouter ---
# Exact quoted-literal match: only the bare homepage constants (DEFAULT_START_URL
# / DEFAULT_URL) are replaced; functional links such as
# "https://cloud.tencent.com/document/..." keep their paths untouched.
HOME_URL_OLD = '"https://cloud.tencent.com"'
HOME_URL_NEW = '"https://airouter.cognitoaigo.com"'
url_count = 0
url_files = []
for root, dirs, files in os.walk(src_root):
    dirs[:] = [d for d in dirs if d not in ("node_modules", "dist")]
    for fn in files:
        if not fn.endswith((".ts", ".tsx")):
            continue
        p = os.path.join(root, fn)
        with open(p) as f:
            content = f.read()
        if HOME_URL_OLD in content:
            content = content.replace(HOME_URL_OLD, HOME_URL_NEW)
            with open(p, "w", newline="\n") as f:
                f.write(content)
            url_count += 1
            url_files.append(p.replace(target + "/", ""))

# --- report ---
print("[branding-text] locale JSON 值替换:")
for path, count, samples in report:
    print(f"  {path}: {count} 处")
    for kp, old, new in samples:
        print(f"    e.g. {kp}: {old!r} -> {new!r}")
print(f"[branding-text] dashboard TS/TSX: {tsx_count} 处")
for loc, old, new in tsx_samples:
    print(f"    {loc}: {old} => {new}")
print(f"[branding-text] desktop/workflow 文件: {desktop_count} 个")
for df in desktop_files[:10]:
    print(f"    {df}")
print(f"[branding-text] 浏览器默认首页 URL: {url_count} 个文件")
for uf in url_files:
    print(f"    {uf}")

# --- residual warning (informational) ---
residual = 0
for root, dirs, files in os.walk(src_root):
    dirs[:] = [d for d in dirs if d not in ("node_modules", "dist")]
    for fn in files:
        if not fn.endswith((".ts", ".tsx")) or ".test." in fn:
            continue
        p = os.path.join(root, fn)
        with open(p) as f:
            for i, line in enumerate(f):
                s = line.lstrip()
                if s.startswith(("//", "*", "/*")) or "console." in line:
                    continue
                for m in NAME_RE.finditer(line):
                    if URL_RE.search(line[max(0, m.start() - 25):m.end() + 10]):
                        continue
                    if line[max(0, m.start() - 3):m.start()] == "cd ":
                        continue
                    residual += 1
if residual:
    print(f"[branding-text] 警告: 仍有 {residual} 处未保护的 Octop(人工复核)")
else:
    print("[branding-text] 残留检查: 干净")
EOF

echo "[branding] ${BRAND_NAME_ZH}/${BRAND_NAME_EN}: logos + favico + vertical svgs + PWA icons + mascot family + titles/manifest + UI text -> $TARGET"

if [[ "$DO_BUILD" == 1 && -e "$TARGET/.git" ]]; then
  make -C "$TARGET" build-frontend
fi

echo "[branding] done."