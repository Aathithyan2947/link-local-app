"""Builds the icon variants from the app logo (Figma "Frame 46", linklocal_icon.svg).

Usage: python3 make_icon_svgs.py <linklocal_icon.svg> <out dir>   (make_icons.sh runs it)
"""
import pathlib
import re
import sys

src = pathlib.Path(sys.argv[1]).read_text()
out_dir = pathlib.Path(sys.argv[2])
paths = re.findall(r'<path [^>]*/>', src)
bg_path, art = paths[0], paths[1:]  # the rounded-rect gradient, then the pin artwork
ART = '\n'.join(art)


def grad(x1, y1, x2, y2, gid='g'):
    return (f'<linearGradient id="{gid}" x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" gradientUnits="userSpaceOnUse">'
            '<stop stop-color="#2BBA70"/><stop offset="1" stop-color="#157A45"/></linearGradient>')


def svg(size, body, defs='', vb='0 0 2500 2500'):
    return (f'<svg width="{size}" height="{size}" viewBox="{vb}" fill="none" xmlns="http://www.w3.org/2000/svg">'
            f'<defs>{defs}</defs>{body}</svg>')


# Silhouette mask: what's white in the logo stays; the coloured people and sparkle become holes.
mask_art = re.sub(r'fill="#[0-9A-Fa-f]{6}"', 'fill="black"', ART)
MASK = ('<mask id="m" maskUnits="userSpaceOnUse" x="0" y="0" width="2500" height="2500">'
        f'<rect width="2500" height="2500" fill="black"/>{mask_art}</mask>')
SILHOUETTE = '<rect width="2500" height="2500" fill="white" mask="url(#m)"/>'
# The logo's 2500-unit square mapped onto the visible 72dp of the 108dp adaptive canvas.
ADAPTIVE = 'transform="translate(1250 1250) scale(0.6667) translate(-1250 -1250)"'

out = {
    # iOS + Android before 8.0: the gradient fills the square; the OS rounds the corners.
    'icon_full': (1024, svg(1024, f'<rect width="2500" height="2500" fill="url(#g)"/>{ART}', grad(0, 0, 2500, 2500))),
    # Adaptive background: the gradient across the visible part of the canvas.
    'icon_background': (1024, svg(1024, '<rect width="2500" height="2500" fill="url(#g)"/>', grad(417, 417, 2083, 2083))),
    # Adaptive foreground: the artwork at its size in the logo, well inside the safe zone.
    'icon_foreground': (1024, svg(1024, f'<g {ADAPTIVE}>{ART}</g>')),
    # Android 13+ themed icon: one-colour silhouette.
    'icon_monochrome': (1024, svg(1024, f'<g {ADAPTIVE}>{SILHOUETTE}</g>', MASK)),
    # In-app mark: the logo as designed (rounded corners).
    'linklocal_logo': (512, svg(512, f'{bg_path}{ART}', grad(0, 0, 2500, 2500, 'paint0_linear_540_605'))),
}
# Status-bar notification icon: the silhouette framed on the pin (22 of 24dp tall).
for density, px in (('mdpi', 24), ('hdpi', 36), ('xhdpi', 48), ('xxhdpi', 72), ('xxxhdpi', 96)):
    out[f'ic_stat_linklocal-{density}'] = (px, svg(px, SILHOUETTE, MASK, vb='429 386 1642 1642'))

out_dir.mkdir(parents=True, exist_ok=True)
for name, (px, text) in out.items():
    (out_dir / f'{name}.svg').write_text(text)
    print(name, px)
