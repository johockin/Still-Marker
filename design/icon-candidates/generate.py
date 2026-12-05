#!/usr/bin/env python3
"""
Deadpan (1047) App Icon Candidate Generator
Produces exact SVG masters (1024, 32-small, 16-small), renders every macOS AppIcon
PNG size via rsvg-convert, verifies sRGB RGBA dimensions & 16px/32px pixel grids,
and assembles contact-sheet-light.png (#ECECEC) and contact-sheet-dark.png (#2A2A2A).
"""

import io
import json
import math
import os
import shutil
import subprocess
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont, ImageCms

REPO_ROOT = Path(__file__).resolve().parents[2]
OUT_ROOT = REPO_ROOT / "design" / "icon-candidates"
CONTENTS_SRC = REPO_ROOT / "Still Marker" / "Assets.xcassets" / "AppIcon.appiconset" / "Contents.json"
RSVG_CONVERT = "/opt/homebrew/bin/rsvg-convert"

# Palette (exact spec)
PAPER_TOP = "#FFFBF5"
PAPER_BOT = "#F7EFE2"
PAPER_FLAT = "#FBF5EB"   # exact midpoint of paper gradient for small sizes (no gradients)
TILE_STROKE = "#E6DFD2"
CHARCOAL = "#282B2E"
GLASS_TL = "#CCCBC9"
GLASS_BR = "#8E9092"
GLASS_FLAT = "#B9B9B8"
GOLD = "#D1B35C"

# Geometry constants (1024 master)
CANVAS = 1024
T = 824.0
TILE_X = 100.0
TILE_Y = 100.0
TILE_R = 185.0
CORNER_SMOOTHING = 0.60


def apple_squircle_path(x: float, y: float, size: float, radius: float, smoothing: float = 0.60) -> str:
    """
    Constructs Apple's continuous-corner rounded square (CALayerCornerCurve.continuous /
    Figma cornerSmoothing=0.60) with exact G2 curvature continuity between the straight
    edges, cubic Bezier transitions, and circular corner arcs of radius `radius`.
    """
    half = size / 2.0
    r = min(radius, half)
    s = max(0.0, min(1.0, smoothing))
    p = min((1.0 + s) * r, half)

    # Effective smoothing if p was clamped to half
    eff_s = (p / r) - 1.0 if r > 0 else 0.0
    theta = math.radians(45.0 * eff_s)  # angle from edge normal to arc start

    # Arc start relative to corner (0,0), moving from top edge into top-left corner:
    # Center of corner arc is (r, r). Top-edge tangent is (r, 0).
    # Arc spans from angle theta (from -y) to (90 - theta) (from -y).
    x3 = r - r * math.sin(theta)
    y3 = r - r * math.cos(theta)

    # Distance along tangent from (x3, y3) back to y=0:
    # Tangent unit vector is (-cos(theta), sin(theta)); hits y=0 at x_int = x3 + y3/tan(theta)
    if theta > 1e-6:
        t_len = r * math.tan(theta / 2.0)
        x_int = x3 + t_len * math.cos(theta)
        # G2 curvature continuity at (x3, y3): kappa(1) = 1/r
        # b_len = (3/2) * r * tan^2(theta/2) / sin(theta)
        b_len = 1.5 * r * (math.tan(theta / 2.0) ** 2) / math.sin(theta)
        x_c1 = min(p, x_int + b_len)
    else:
        x_int = r
        x_c1 = r

    # Coordinates in local [0..size] space for the 4 corners, traversing clockwise:
    # Top edge: (p, 0) -> (size - p, 0)
    # Top-right corner:
    #   Cubic: (size - p, 0) -> C(size - x_c1, 0), (size - x_int, 0), (size - x3, y3)
    #   Arc:   A r r 0 0 1 (size - y3, x3)
    #   Cubic: C(size, x_int), (size, x_c1), (size, p)
    # Right edge: -> L(size, size - p)
    # Bottom-right corner:
    #   Cubic: C(size, size - x_c1), (size, size - x_int), (size - y3, size - x3)
    #   Arc:   A r r 0 0 1 (size - x3, size - y3)
    #   Cubic: C(size - x_int, size), (size - x_c1, size), (size - p, size)
    # Bottom edge: -> L(p, size)
    # Bottom-left corner:
    #   Cubic: C(x_c1, size), (x_int, size), (x3, size - y3)
    #   Arc:   A r r 0 0 1 (y3, size - x3)
    #   Cubic: C(0, size - x_int), (0, size - x_c1), (0, size - p)
    # Left edge: -> L(0, p)
    # Top-left corner:
    #   Cubic: C(0, x_c1), (0, x_int), (y3, x3)
    #   Arc:   A r r 0 0 1 (x3, y3)
    #   Cubic: C(x_int, 0), (x_c1, 0), (p, 0)

    def pt(lx: float, ly: float) -> str:
        return f"{x + lx:.3f} {y + ly:.3f}"

    S = size
    cmds = [
        f"M {pt(p, 0)}",
        f"L {pt(S - p, 0)}",
        # Top-right
        f"C {pt(S - x_c1, 0)} {pt(S - x_int, 0)} {pt(S - x3, y3)}",
        f"A {r:.3f} {r:.3f} 0 0 1 {pt(S - y3, x3)}",
        f"C {pt(S, x_int)} {pt(S, x_c1)} {pt(S, p)}",
        # Right edge
        f"L {pt(S, S - p)}",
        # Bottom-right
        f"C {pt(S, S - x_c1)} {pt(S, S - x_int)} {pt(S - y3, S - x3)}",
        f"A {r:.3f} {r:.3f} 0 0 1 {pt(S - x3, S - y3)}",
        f"C {pt(S - x_int, S)} {pt(S - x_c1, S)} {pt(S - p, S)}",
        # Bottom edge
        f"L {pt(p, S)}",
        # Bottom-left
        f"C {pt(x_c1, S)} {pt(x_int, S)} {pt(x3, S - y3)}",
        f"A {r:.3f} {r:.3f} 0 0 1 {pt(y3, S - x3)}",
        f"C {pt(0, S - x_int)} {pt(0, S - x_c1)} {pt(0, S - p)}",
        # Left edge
        f"L {pt(0, p)}",
        # Top-left
        f"C {pt(0, x_c1)} {pt(0, x_int)} {pt(y3, x3)}",
        f"A {r:.3f} {r:.3f} 0 0 1 {pt(x3, y3)}",
        f"C {pt(x_int, 0)} {pt(x_c1, 0)} {pt(p, 0)}",
        "Z",
    ]
    return " ".join(cmds)


def master_svg_shell(inner_defs: str, inner_body: str, title: str) -> str:
    tile_d = apple_squircle_path(TILE_X, TILE_Y, T, TILE_R, CORNER_SMOOTHING)
    # 2px inner stroke: inset by 1px and stroke with width 2px for razor-sharp edge
    stroke_d = apple_squircle_path(TILE_X + 1.0, TILE_Y + 1.0, T - 2.0, TILE_R - 1.0, CORNER_SMOOTHING)

    return f'''<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
  <title>{title}</title>
  <defs>
    <!-- Apple template drop shadow: black 30%, y +10 px, blur 10 px -->
    <filter id="tile-shadow" filterUnits="userSpaceOnUse" x="0" y="0" width="1024" height="1024">
      <feGaussianBlur in="SourceAlpha" stdDeviation="10"/>
      <feOffset dx="0" dy="10"/>
      <feComponentTransfer>
        <feFuncA type="linear" slope="0.30"/>
      </feComponentTransfer>
      <feMerge>
        <feMergeNode/>
        <feMergeNode in="SourceGraphic"/>
      </feMerge>
    </filter>
    <!-- Paper vertical gradient #FFFBF5 -> #F7EFE2 -->
    <linearGradient id="paper-grad" gradientUnits="userSpaceOnUse" x1="512" y1="100" x2="512" y2="924">
      <stop offset="0%" stop-color="{PAPER_TOP}"/>
      <stop offset="100%" stop-color="{PAPER_BOT}"/>
    </linearGradient>
    <!-- Glass 135-deg gradient #CCCBC9 top-left to #8E9092 bottom-right -->
    <linearGradient id="glass-grad" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="{GLASS_TL}"/>
      <stop offset="100%" stop-color="{GLASS_BR}"/>
    </linearGradient>
{inner_defs}
  </defs>

  <!-- Squircle tile with Apple drop shadow -->
  <path d="{tile_d}" fill="url(#paper-grad)" filter="url(#tile-shadow)"/>
  <!-- 2 px inner stroke #E6DFD2 -->
  <path d="{stroke_d}" fill="none" stroke="{TILE_STROKE}" stroke-width="2"/>

{inner_body}
</svg>
'''


def build_half_lid_master_svg(name: str, lid_y: float, catch_cx: float, catch_cy: float) -> str:
    """Builds 1024x1024 master.svg for Candidates A, B, C."""
    cx, cy = 512.0, 512.0
    r_lens = 226.5      # diameter 453 px (0.55T = 453.2)
    bezel = 37.0        # 0.045T = 37.08
    r_glass = r_lens - bezel  # 189.5 px
    r_pupil = 82.0      # 0.10T = 82.4
    shadow_h = 21.0
    # Catchlight: outer diameter 62 px (r_outer = 31), stroke 13 px -> center r = 24.5
    catch_r = 24.5
    catch_stroke = 13.0

    # Clip lid inside r = 200 (between r_glass 189.5 and r_lens 226.5) so lid merges
    # seamlessly into the #282B2E bezel with zero double-AA on the outer silhouette.
    inner_defs = f'''    <clipPath id="glass-clip">
      <circle cx="{cx:.1f}" cy="{cy:.1f}" r="{r_glass:.1f}"/>
    </clipPath>
    <clipPath id="lid-merge-clip">
      <circle cx="{cx:.1f}" cy="{cy:.1f}" r="200.0"/>
    </clipPath>
    <linearGradient id="lid-shadow-grad" gradientUnits="userSpaceOnUse" x1="512" y1="{lid_y:.1f}" x2="512" y2="{lid_y + shadow_h:.1f}">
      <stop offset="0%" stop-color="{CHARCOAL}" stop-opacity="0.30"/>
      <stop offset="100%" stop-color="{CHARCOAL}" stop-opacity="0"/>
    </linearGradient>'''

    lid_top = 280.0
    lid_h = lid_y - lid_top

    inner_body = f'''  <!-- Lens bezel (outer diameter 453 px, 37 px ring) -->
  <circle cx="{cx:.1f}" cy="{cy:.1f}" r="{r_lens:.1f}" fill="{CHARCOAL}"/>
  <!-- Glass interior (radius 189.5 px) -->
  <circle cx="{cx:.1f}" cy="{cy:.1f}" r="{r_glass:.1f}" fill="url(#glass-grad)"/>
  <!-- Lid shadow: 21 px band under lid line, #282B2E 30% -> 0% -->
  <rect x="280" y="{lid_y:.1f}" width="464" height="{shadow_h:.1f}" fill="url(#lid-shadow-grad)" clip-path="url(#glass-clip)"/>
  <!-- Lid: dead-level horizontal edge at y = {lid_y:.0f}, silhouette follows lens -->
  <rect x="280" y="{lid_top:.1f}" width="464" height="{lid_h:.1f}" fill="{CHARCOAL}" clip-path="url(#lid-merge-clip)"/>
  <!-- Pupil: radius 82 px, stays whole -->
  <circle cx="{cx:.1f}" cy="{cy:.1f}" r="{r_pupil:.1f}" fill="{CHARCOAL}"/>
  <!-- Gold catchlight ring: outer diameter 62 px, stroke 13 px -->
  <circle cx="{catch_cx:.1f}" cy="{catch_cy:.1f}" r="{catch_r:.1f}" fill="none" stroke="{GOLD}" stroke-width="{catch_stroke:.1f}"/>'''

    return master_svg_shell(inner_defs, inner_body, f"Deadpan — {name}")


def build_stone_face_master_svg() -> str:
    """Builds 1024x1024 master.svg for Candidate D (Stone Face)."""
    r_outer = (0.24 * T) / 2.0            # 98.88 px (diameter 197.76)
    bezel_ratio = 0.045 / 0.55            # exact bezel-to-lens ratio from A
    bezel_w = (0.24 * T) * bezel_ratio    # 16.18 px
    r_glass = r_outer - bezel_w           # 82.70 px
    r_pupil = 0.044 * T                   # 36.256 px

    cx1, cy1 = 384.0, 540.0
    cx2, cy2 = 640.0, 540.0

    # Brow bar: 0.62T x 0.05T, square ends, centred, bottom edge 0.03T above lens tops
    bar_w = 0.62 * T                      # 510.88 px
    bar_h = 0.05 * T                      # 41.20 px
    bar_x = 512.0 - bar_w / 2.0           # 256.56 px
    lens_top = cy1 - r_outer              # 441.12 px
    bar_bot = lens_top - (0.03 * T)       # 416.40 px
    bar_y = bar_bot - bar_h               # 375.20 px

    inner_defs = ""
    inner_body = f'''  <!-- Left lens (diameter 0.24T = 197.76 px) -->
  <circle cx="{cx1:.2f}" cy="{cy1:.2f}" r="{r_outer:.2f}" fill="{CHARCOAL}"/>
  <circle cx="{cx1:.2f}" cy="{cy1:.2f}" r="{r_glass:.2f}" fill="url(#glass-grad)"/>
  <circle cx="{cx1:.2f}" cy="{cy1:.2f}" r="{r_pupil:.2f}" fill="{CHARCOAL}"/>

  <!-- Right lens (diameter 0.24T = 197.76 px) -->
  <circle cx="{cx2:.2f}" cy="{cy2:.2f}" r="{r_outer:.2f}" fill="{CHARCOAL}"/>
  <circle cx="{cx2:.2f}" cy="{cy2:.2f}" r="{r_glass:.2f}" fill="url(#glass-grad)"/>
  <circle cx="{cx2:.2f}" cy="{cy2:.2f}" r="{r_pupil:.2f}" fill="{CHARCOAL}"/>

  <!-- Brow bar: 0.62T x 0.05T, square ends, 0.03T above lens tops -->
  <rect x="{bar_x:.2f}" y="{bar_y:.2f}" width="{bar_w:.2f}" height="{bar_h:.2f}" fill="{CHARCOAL}"/>'''

    return master_svg_shell(inner_defs, inner_body, "Deadpan — D Stone Face")


def build_half_lid_small32_svg(name: str, lid_y_32: int, dot_x: int, dot_y: int) -> str:
    """
    32x32 small master (master-small.svg) for A, B, C.
    - Tile: 26x26 at (3, 3)..(29, 29), exact 0.25px match to 824/1024*32 = 25.75
    - 1 px inner edge #E6DFD2; 1 px subtle shadow (black 28%, y +1 px)
    - Flat paper #FBF5EB, flat glass #B9B9B8, no gradients, no lid shadow
    - Integer-tangent circles centered at (16, 16):
      r_lens=9.0 (18 px, y=7..25), r_glass=7.0 (2 px bezel, y=9..23), r_pupil=3.0 (6 px, y=13..19)
      Every cardinal tangent lands on an exact integer pixel boundary -> zero half-pixel softness,
      and A (y=11), B (y=10), C (y=12) differentiate cleanly by 1 full pixel row while keeping
      a crisp glass gap above the pupil at every lid height!
    - Lid line snapped to exact integer pixel row (shape-rendering="crispEdges")
    - Solid 2x2 px gold dot snapped to integer pixels
    """
    tile_d = apple_squircle_path(3.0, 3.0, 26.0, 26.0 * (TILE_R / T), CORNER_SMOOTHING)
    stroke_d = apple_squircle_path(3.5, 3.5, 25.0, 25.0 * (TILE_R / T), CORNER_SMOOTHING)
    shadow_d = apple_squircle_path(3.0, 4.0, 26.0, 26.0 * (TILE_R / T), CORNER_SMOOTHING)

    cx, cy = 16.0, 16.0
    r_lens = 9.0      # 18 px diameter (integer bounds 7..25, crisp bezel)
    r_glass = 7.0     # 2.0 px bezel (integer bounds 9..23, 0.077T ~ 0.08T)
    r_pupil = 3.0     # 6 px diameter (integer bounds 13..19, 0.115T ~ 0.13T)

    return f'''<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32">
  <title>Deadpan — {name} (32px small master)</title>
  <defs>
    <clipPath id="lid-clip-32">
      <circle cx="{cx:.1f}" cy="{cy:.1f}" r="8.0"/>
    </clipPath>
  </defs>

  <!-- 1 px shadow at 32 px -->
  <path d="{shadow_d}" fill="#000000" fill-opacity="0.28"/>
  <!-- Flat paper tile + 1 px inner edge -->
  <path d="{tile_d}" fill="{PAPER_FLAT}"/>
  <path d="{stroke_d}" fill="none" stroke="{TILE_STROKE}" stroke-width="1"/>

  <!-- Lens bezel + flat glass #B9B9B8 -->
  <circle cx="{cx:.1f}" cy="{cy:.1f}" r="{r_lens:.1f}" fill="{CHARCOAL}"/>
  <circle cx="{cx:.1f}" cy="{cy:.1f}" r="{r_glass:.1f}" fill="{GLASS_FLAT}"/>

  <!-- Snapped dead-level lid at integer y = {lid_y_32} -->
  <rect x="7" y="7" width="18" height="{lid_y_32 - 7}" fill="{CHARCOAL}" clip-path="url(#lid-clip-32)" shape-rendering="crispEdges"/>

  <!-- Pupil -->
  <circle cx="{cx:.1f}" cy="{cy:.1f}" r="{r_pupil:.1f}" fill="{CHARCOAL}"/>

  <!-- Solid 2 px gold dot -->
  <rect x="{dot_x}" y="{dot_y}" width="2" height="2" fill="{GOLD}" shape-rendering="crispEdges"/>
</svg>
'''


def build_stone_face_small32_svg() -> str:
    """
    32x32 small master (master-small.svg) for Candidate D (Stone Face).
    - Two lenses with flat #B9B9B8 glass clearly lighter than bezel, crisp 2px level brow bar
      overhanging both lenses (matching master geometry), no gold.
    """
    tile_d = apple_squircle_path(3.0, 3.0, 26.0, 26.0 * (TILE_R / T), CORNER_SMOOTHING)
    stroke_d = apple_squircle_path(3.5, 3.5, 25.0, 25.0 * (TILE_R / T), CORNER_SMOOTHING)
    shadow_d = apple_squircle_path(3.0, 4.0, 26.0, 26.0 * (TILE_R / T), CORNER_SMOOTHING)

    # Lenses: cx=11.5 & 20.5, cy=18.0, r=3.8 (outer span 7.7..24.3, crisp 1.4px gap between lenses)
    # Brow bar: 18 px wide (x=7..25, cleanly overhanging lenses just like master), 2 px tall (y=11..13)
    return f'''<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32">
  <title>Deadpan — D Stone Face (32px small master)</title>

  <!-- 1 px shadow at 32 px -->
  <path d="{shadow_d}" fill="#000000" fill-opacity="0.28"/>
  <!-- Flat paper tile + 1 px inner edge -->
  <path d="{tile_d}" fill="{PAPER_FLAT}"/>
  <path d="{stroke_d}" fill="none" stroke="{TILE_STROKE}" stroke-width="1"/>

  <!-- Left lens -->
  <circle cx="11.5" cy="18.0" r="3.8" fill="{CHARCOAL}"/>
  <circle cx="11.5" cy="18.0" r="2.7" fill="{GLASS_FLAT}"/>
  <circle cx="11.5" cy="18.0" r="1.25" fill="{CHARCOAL}"/>

  <!-- Right lens -->
  <circle cx="20.5" cy="18.0" r="3.8" fill="{CHARCOAL}"/>
  <circle cx="20.5" cy="18.0" r="2.7" fill="{GLASS_FLAT}"/>
  <circle cx="20.5" cy="18.0" r="1.25" fill="{CHARCOAL}"/>

  <!-- Brow bar: dead-level 2 px bar snapped to integer pixel rows y=11..13, overhanging both lenses -->
  <rect x="7" y="11" width="18" height="2" fill="{CHARCOAL}" shape-rendering="crispEdges"/>
</svg>
'''


def build_half_lid_small16_svg(name: str) -> str:
    """
    16x16 small master (master-small-16.svg) for A, B, C.
    Exact pixel-grid engineering:
    - Tile: 13x13 at (1, 1)..(14, 14), exact rounded match to 824/1024*16 = 12.875 px!
      Center of tile = (7.5, 7.5). Zero shadow at 16 px; crisp 1 px #E6DFD2 edge.
    - Lens: 9 px diameter (r=4.5) centered at (7.5, 7.5) -> spans rows 3..11, cols 3..11.
      (0.64 * 14 = 8.96 px -> 9 px; bezel = 1 px; interior glass = 7 px, rows 4..10)
    - Lid: snapped to exact integer row y = 5.0 (rows 3 & 4 = EXACTLY 2 rows of lid!)
    - Glass gap: row 5 (y = 5..6) = EXACTLY 1 clear row of pure #B9B9B8 glass!
    - Pupil: 3x3 rounded disc (rx=0.8) strictly inside [6,9]x[6,9] -> bold solid round 3 px pupil
      (avoids '+' cross look) with ZERO bleed into row 5!
    - Bottom glass: rows 9, 10 (2 rows of clear glass), bottom bezel: row 11 (1 px).
    - NO gold, NO shadow, NO gradients.
    """
    tile_d = apple_squircle_path(1.0, 1.0, 13.0, 13.0 * (TILE_R / T), CORNER_SMOOTHING)
    stroke_d = apple_squircle_path(1.5, 1.5, 12.0, 12.0 * (TILE_R / T), CORNER_SMOOTHING)

    cx, cy = 7.5, 7.5
    r_lens = 4.5   # 9 px diameter (rows 3..11)
    r_glass = 3.5  # 7 px interior glass (rows 4..10), 1 px bezel

    return f'''<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16">
  <title>Deadpan — {name} (16px small master)</title>
  <defs>
    <clipPath id="lid-clip-16">
      <circle cx="{cx:.1f}" cy="{cy:.1f}" r="4.0"/>
    </clipPath>
  </defs>

  <!-- Flat paper tile (13x13, no shadow) + crisp 1 px edge -->
  <path d="{tile_d}" fill="{PAPER_FLAT}"/>
  <path d="{stroke_d}" fill="none" stroke="{TILE_STROKE}" stroke-width="1"/>

  <!-- Lens bezel (9 px) + flat glass (7 px) -->
  <circle cx="{cx:.1f}" cy="{cy:.1f}" r="{r_lens:.1f}" fill="{CHARCOAL}"/>
  <circle cx="{cx:.1f}" cy="{cy:.1f}" r="{r_glass:.1f}" fill="{GLASS_FLAT}"/>

  <!-- Dead-level lid: covers rows 3 and 4, snapped sharply to y = 5.0 (2 rows of lid) -->
  <rect x="3" y="3" width="9" height="2" fill="{CHARCOAL}" clip-path="url(#lid-clip-16)" shape-rendering="crispEdges"/>

  <!-- Solid round 3 px pupil strictly inside [6,9]x[6,9] (zero bleed into glass row 5) -->
  <rect x="6" y="6" width="3" height="3" rx="0.8" fill="{CHARCOAL}"/>
</svg>
'''


def build_stone_face_small16_svg() -> str:
    """
    16x16 small master (master-small-16.svg) for Candidate D (Stone Face).
    Matches the exact same 13x13 tile at (1,1)..(14,14) (center 7.5) as A, B, C:
    - Brow bar: 9x1 px crisp level charcoal bar at x=3..12, y=5..6 (overhanging both eyes by 1 px)
    - Clear 1 px paper gap at row 6
    - Two bold round 3x3 px eye discs at x=4..7 and x=8..11, y=7..10 (1 px crisp gap at col 7)
    """
    tile_d = apple_squircle_path(1.0, 1.0, 13.0, 13.0 * (TILE_R / T), CORNER_SMOOTHING)
    stroke_d = apple_squircle_path(1.5, 1.5, 12.0, 12.0 * (TILE_R / T), CORNER_SMOOTHING)

    return f'''<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16">
  <title>Deadpan — D Stone Face (16px small master)</title>

  <!-- Flat paper tile (13x13, matching A/B/C, no shadow) + crisp 1 px edge -->
  <path d="{tile_d}" fill="{PAPER_FLAT}"/>
  <path d="{stroke_d}" fill="none" stroke="{TILE_STROKE}" stroke-width="1"/>

  <!-- Level brow bar: 9x1 px at row 5 -->
  <rect x="3" y="5" width="9" height="1" fill="{CHARCOAL}" shape-rendering="crispEdges"/>

  <!-- Two bold round 3x3 px eye discs (1 px clear gap below brow, 1 px gap between eyes) -->
  <rect x="4" y="7" width="3" height="3" rx="0.8" fill="{CHARCOAL}"/>
  <rect x="8" y="7" width="3" height="3" rx="0.8" fill="{CHARCOAL}"/>
</svg>
'''


def render_svg_to_png(svg_path: Path, png_path: Path, size: int) -> None:
    """Renders SVG to exact size x size sRGB RGBA PNG via rsvg-convert."""
    png_path.parent.mkdir(parents=True, exist_ok=True)
    cmd = [RSVG_CONVERT, "-w", str(size), "-h", str(size), "-o", str(png_path), str(svg_path)]
    subprocess.run(cmd, check=True)

    # Verify/enforce exact sRGB RGBA with embedded sRGB ICC profile
    srgb_profile = ImageCms.createProfile("sRGB")
    srgb_bytes = ImageCms.ImageCmsProfile(srgb_profile).tobytes()
    with Image.open(png_path) as im:
        assert im.size == (size, size), f"{png_path}: expected {(size, size)}, got {im.size}"
        rgba = im.convert("RGBA")
        rgba.save(png_path, format="PNG", icc_profile=srgb_bytes)


def build_dock_neighbour_squircle(fill_hex: str, stroke_hex: str | None, size: int = 128) -> Image.Image:
    """Renders a plain white or plain near-black Apple squircle at 128px with the same Apple shadow."""
    tile_d = apple_squircle_path(TILE_X, TILE_Y, T, TILE_R, CORNER_SMOOTHING)
    stroke_d = apple_squircle_path(TILE_X + 1.0, TILE_Y + 1.0, T - 2.0, TILE_R - 1.0, CORNER_SMOOTHING)
    stroke_el = f'<path d="{stroke_d}" fill="none" stroke="{stroke_hex}" stroke-width="2"/>' if stroke_hex else ""
    svg = f'''<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
  <defs>
    <filter id="tile-shadow" filterUnits="userSpaceOnUse" x="0" y="0" width="1024" height="1024">
      <feGaussianBlur in="SourceAlpha" stdDeviation="10"/>
      <feOffset dx="0" dy="10"/>
      <feComponentTransfer>
        <feFuncA type="linear" slope="0.30"/>
      </feComponentTransfer>
      <feMerge>
        <feMergeNode/>
        <feMergeNode in="SourceGraphic"/>
      </feMerge>
    </filter>
  </defs>
  <path d="{tile_d}" fill="{fill_hex}" filter="url(#tile-shadow)"/>
  {stroke_el}
</svg>'''
    proc = subprocess.run(
        [RSVG_CONVERT, "-w", str(size), "-h", str(size)],
        input=svg.encode("utf-8"),
        stdout=subprocess.PIPE,
        check=True,
    )
    return Image.open(io.BytesIO(proc.stdout)).convert("RGBA")


def load_font(size: int, bold: bool = False) -> ImageFont.FreeTypeFont:
    path = "/System/Library/Fonts/HelveticaNeue.ttc"
    # Index 0 = Regular, Index 1 = Bold in macOS HelveticaNeue.ttc
    idx = 1 if bold else 0
    try:
        return ImageFont.truetype(path, size=size, index=idx)
    except Exception:
        return ImageFont.load_default()


def build_contact_sheet(
    candidates: list[dict],
    bg_hex: str,
    fg_hex: str,
    sub_hex: str,
    rule_hex: str,
    out_path: Path,
    theme_label: str,
) -> None:
    """
    Assembles contact sheet strictly to spec:
    - Ground: #ECECEC (light) or #2A2A2A (dark)
    - One row per candidate, labelled with letter and name in the margin
    - Columns: 1024, 128, 64, 32, 16 at true pixel size, then 32 and 16 again at 8x nearest-neighbour
    - Bottom strip: each 128 between a plain white and a plain near-black squircle (Dock neighbours)
    """
    pad_x = 56
    pad_y = 52
    header_h = 84
    label_w = 220

    # Column definitions: (title, width_px, key)
    cols = [
        ("1024 px", 1024, "1024"),
        ("128 px", 128, "128"),
        ("64 px", 64, "64"),
        ("32 px", 32, "32"),
        ("16 px", 16, "16"),
        ("32 px × 8 NN", 256, "32_8x"),
        ("16 px × 8 NN", 128, "16_8x"),
    ]
    col_gaps = [48, 52, 56, 68, 60, 48]  # generous spacing so 32px & 16px headers never crowd

    col_xs = []
    cur_x = pad_x + label_w
    for i, (_, cw, _) in enumerate(cols):
        col_xs.append(cur_x)
        cur_x += cw + (col_gaps[i] if i < len(col_gaps) else 0)
    total_w = cur_x + pad_x

    row_h = 1048
    row_gap = 24
    strip_header_h = 68
    strip_h = 200
    total_h = (
        pad_y
        + header_h
        + len(candidates) * row_h
        + (len(candidates) - 1) * row_gap
        + 48
        + strip_header_h
        + strip_h
        + pad_y
    )

    bg_rgb = tuple(int(bg_hex[i:i+2], 16) for i in (1, 3, 5))
    canvas = Image.new("RGBA", (total_w, total_h), bg_rgb + (255,))
    draw = ImageDraw.Draw(canvas)

    f_title = load_font(26, bold=True)
    f_col = load_font(18, bold=True)
    f_letter = load_font(44, bold=True)
    f_name = load_font(24, bold=False)
    f_meta = load_font(15, bold=False)

    # Top title + column headers
    draw.text((pad_x, pad_y), f"DEADPAN (1047) — ICON CANDIDATES ({theme_label}, {bg_hex})", fill=fg_hex, font=f_title)
    col_hdr_y = pad_y + 46
    for (ctitle, cw, _), cx in zip(cols, col_xs):
        bbox = draw.textbbox((0, 0), ctitle, font=f_col)
        tw = bbox[2] - bbox[0]
        draw.text((cx + (cw - tw) // 2, col_hdr_y), ctitle, fill=sub_hex, font=f_col)

    draw.line([(pad_x, pad_y + header_h - 6), (total_w - pad_x, pad_y + header_h - 6)], fill=rule_hex, width=1)

    # Candidate rows
    y = pad_y + header_h
    for idx, c in enumerate(candidates):
        cdir = OUT_ROOT / c["slug"]
        appicon = cdir / "AppIcon.appiconset"

        im_1024 = Image.open(cdir / "master-1024.png").convert("RGBA")
        im_128 = Image.open(appicon / "icon_128x128.png").convert("RGBA")
        im_64 = Image.open(appicon / "icon_32x32@2x.png").convert("RGBA")
        im_32 = Image.open(appicon / "icon_32x32.png").convert("RGBA")
        im_16 = Image.open(appicon / "icon_16x16.png").convert("RGBA")
        im_32_8x = im_32.resize((256, 256), Image.Resampling.NEAREST)
        im_16_8x = im_16.resize((128, 128), Image.Resampling.NEAREST)

        imgs = {
            "1024": im_1024,
            "128": im_128,
            "64": im_64,
            "32": im_32,
            "16": im_16,
            "32_8x": im_32_8x,
            "16_8x": im_16_8x,
        }

        row_mid_y = y + row_h // 2

        # Margin label
        draw.text((pad_x, row_mid_y - 60), c["letter"], fill=fg_hex, font=f_letter)
        draw.text((pad_x, row_mid_y - 6), c["name"], fill=fg_hex, font=f_name)
        draw.text((pad_x, row_mid_y + 28), c["meta"], fill=sub_hex, font=f_meta)

        # Paste every icon at exact true pixel size, vertically centered
        for (_, cw, key), cx in zip(cols, col_xs):
            im = imgs[key]
            px = cx + (cw - im.width) // 2
            py = row_mid_y - im.height // 2
            canvas.alpha_composite(im, (px, py))

        y += row_h
        if idx < len(candidates) - 1:
            draw.line([(pad_x, y + row_gap // 2), (total_w - pad_x, y + row_gap // 2)], fill=rule_hex, width=1)
            y += row_gap

    # Bottom Dock neighbours strip
    strip_top = y + 36
    draw.line([(pad_x, strip_top), (total_w - pad_x, strip_top)], fill=rule_hex, width=2)
    draw.text(
        (pad_x, strip_top + 20),
        "DOCK NEIGHBOURS — 128 px BETWEEN PLAIN WHITE (#FFFFFF) AND NEAR-BLACK (#1C1C1E) SQUIRCLES",
        fill=fg_hex,
        font=f_col,
    )

    white_sq = build_dock_neighbour_squircle("#FFFFFF", "#E2E2E2", 128)
    black_sq = build_dock_neighbour_squircle("#1C1C1E", "#2C2C2E", 128)

    group_y = strip_top + strip_header_h + 16
    avail_w = total_w - 2 * pad_x
    slot_w = avail_w // len(candidates)
    tile_gap = 6  # realistic macOS Dock spacing (remember each 128px PNG already includes 12.5px margins)

    for i, c in enumerate(candidates):
        appicon = OUT_ROOT / c["slug"] / "AppIcon.appiconset"
        im_128 = Image.open(appicon / "icon_128x128.png").convert("RGBA")
        group_w = 128 * 3 + tile_gap * 2
        gx = pad_x + i * slot_w + (slot_w - group_w) // 2

        canvas.alpha_composite(white_sq, (gx, group_y))
        canvas.alpha_composite(im_128, (gx + 128 + tile_gap, group_y))
        canvas.alpha_composite(black_sq, (gx + (128 + tile_gap) * 2, group_y))

        lbl = f'{c["letter"]}  {c["name"]}'
        bbox = draw.textbbox((0, 0), lbl, font=f_name)
        tw = bbox[2] - bbox[0]
        draw.text((gx + (group_w - tw) // 2, group_y + 136), lbl, fill=sub_hex, font=f_name)

    srgb_profile = ImageCms.createProfile("sRGB")
    srgb_bytes = ImageCms.ImageCmsProfile(srgb_profile).tobytes()
    canvas.save(out_path, format="PNG", icc_profile=srgb_bytes)


def audit_16px(slug: str, path: Path) -> None:
    """Prints an ASCII + RGB row-by-row inspection of the 16x16 PNG."""
    im = Image.open(path).convert("RGBA")
    px = im.load()
    print(f"\n=== 16x16 PIXEL AUDIT: {slug} ===")
    for y in range(16):
        row_chars = []
        for x in range(16):
            r, g, b, a = px[x, y]
            if a < 20:
                ch = "."
            elif (r, g, b) == (40, 43, 46):
                ch = "#"   # exact charcoal #282B2E
            elif r < 90 and g < 90 and b < 90:
                ch = "@"   # dark AA
            elif (r, g, b) == (185, 185, 184):
                ch = "="   # exact flat glass #B9B9B8
            elif abs(r - 185) <= 15 and abs(g - 185) <= 15 and abs(b - 184) <= 15:
                ch = "-"   # glass AA
            elif abs(r - 230) <= 10 and abs(g - 223) <= 10:
                ch = "+"   # tile edge #E6DFD2
            elif r > 235 and g > 230:
                ch = " "   # paper
            else:
                ch = "?"
            row_chars.append(ch)
        # Also report center column (x=7) RGB
        cr, cg, cb, ca = px[7, y]
        print(f"y={y:02d}: {''.join(row_chars)}   center(7,{y:02d})=({cr:3d},{cg:3d},{cb:3d},{ca:3d})")


def audit_32px(slug: str, path: Path) -> None:
    """Checks 32x32 lid crispness, glass brightness vs bezel, and gold dot pixels."""
    im = Image.open(path).convert("RGBA")
    px = im.load()
    gold_px = []
    for y in range(32):
        for x in range(32):
            r, g, b, a = px[x, y]
            if a > 200 and r > 180 and g > 150 and b < 120:
                gold_px.append((x, y, (r, g, b)))
    print(f"--- 32x32 AUDIT ({slug}): gold_pixels={len(gold_px)} coords={[(x,y) for x,y,_ in gold_px]}")
    # Print center column y=7..24
    col_info = []
    for y in range(7, 25):
        r, g, b, a = px[16, y]
        tag = "C" if (r < 60) else ("G" if (abs(r - 185) < 15) else ("P" if r > 230 else f"({r})"))
        col_info.append(f"{y}:{tag}")
    print("    col16 y=7..24:", " ".join(col_info))


def main() -> None:
    assert CONTENTS_SRC.exists(), f"Missing Contents.json at {CONTENTS_SRC}"
    contents_data = json.loads(CONTENTS_SRC.read_text(encoding="utf-8"))
    OUT_ROOT.mkdir(parents=True, exist_ok=True)

    candidates = [
        {
            "slug": "A-level",
            "letter": "A",
            "name": "Level",
            "meta": "lid 25% · y=399",
            "master_svg": build_half_lid_master_svg("A Level", lid_y=399.0, catch_cx=454.0, catch_cy=454.0),
            # At 32px: r_lens=9.0 (y=7..25), lid 25% -> 4 px lid (y=11), 2 px pure glass rows 11,12 above pupil (13..19)
            # Gold 2x2 dot at (13, 13): 2 px clear of lid y=11, sits on upper-left pupil edge
            "small32_svg": build_half_lid_small32_svg("A Level", lid_y_32=11, dot_x=13, dot_y=13),
            "small16_svg": build_half_lid_small16_svg("A Level"),
        },
        {
            "slug": "B-wary",
            "letter": "B",
            "name": "Wary",
            "meta": "lid 20% · y=376",
            "master_svg": build_half_lid_master_svg("B Wary", lid_y=376.0, catch_cx=454.0, catch_cy=454.0),
            # At 32px: lid 20% -> 3 px lid (y=10), 3 px pure glass rows 10,11,12 above pupil
            "small32_svg": build_half_lid_small32_svg("B Wary", lid_y_32=10, dot_x=13, dot_y=13),
            "small16_svg": build_half_lid_small16_svg("B Wary"),
        },
        {
            "slug": "C-unimpressed",
            "letter": "C",
            "name": "Unimpressed",
            "meta": "lid 30% · y=421",
            # Catchlight slid along pupil edge (r=82) toward 9 o'clock: (438, 477), top=446, 25px clear of lid 421
            "master_svg": build_half_lid_master_svg("C Unimpressed", lid_y=421.0, catch_cx=438.0, catch_cy=477.0),
            # At 32px: lid 30% -> 5 px lid (y=12), STILL 1 full pure glass row (row 12) clear of pupil (13..19)!
            # Gold 2x2 dot slid toward 9 o'clock at (12, 14): 2 px clear of lid y=12!
            "small32_svg": build_half_lid_small32_svg("C Unimpressed", lid_y_32=12, dot_x=12, dot_y=14),
            "small16_svg": build_half_lid_small16_svg("C Unimpressed"),
        },
        {
            "slug": "D-stone-face",
            "letter": "D",
            "name": "Stone Face",
            "meta": "2 lenses · brow bar",
            "master_svg": build_stone_face_master_svg(),
            "small32_svg": build_stone_face_small32_svg(),
            "small16_svg": build_stone_face_small16_svg(),
        },
    ]

    # Map Contents.json entries to exact pixel dimensions and source master
    export_specs = [
        ("icon_16x16.png", 16, "small16"),
        ("icon_16x16@2x.png", 32, "small32"),
        ("icon_32x32.png", 32, "small32"),
        ("icon_32x32@2x.png", 64, "master"),
        ("icon_128x128.png", 128, "master"),
        ("icon_128x128@2x.png", 256, "master"),
        ("icon_256x256.png", 256, "master"),
        ("icon_256x256@2x.png", 512, "master"),
        ("icon_512x512.png", 512, "master"),
        ("icon_512x512@2x.png", 1024, "master"),
    ]

    # Verify our export_specs matches Contents.json verbatim
    contents_filenames = [img["filename"] for img in contents_data["images"]]
    assert contents_filenames == [f for f, _, _ in export_specs], "Mismatch with Contents.json!"

    for c in candidates:
        cdir = OUT_ROOT / c["slug"]
        appicon_dir = cdir / "AppIcon.appiconset"
        appicon_dir.mkdir(parents=True, exist_ok=True)

        master_svg_path = cdir / "master.svg"
        small32_svg_path = cdir / "master-small.svg"
        small16_svg_path = cdir / "master-small-16.svg"

        master_svg_path.write_text(c["master_svg"], encoding="utf-8")
        small32_svg_path.write_text(c["small32_svg"], encoding="utf-8")
        small16_svg_path.write_text(c["small16_svg"], encoding="utf-8")

        # Copy Contents.json byte-for-byte unchanged
        shutil.copyfile(CONTENTS_SRC, appicon_dir / "Contents.json")

        # Render master-1024.png
        render_svg_to_png(master_svg_path, cdir / "master-1024.png", 1024)

        # Render all 10 AppIcon PNGs
        src_map = {
            "master": master_svg_path,
            "small32": small32_svg_path,
            "small16": small16_svg_path,
        }
        for fname, px_size, src_key in export_specs:
            render_svg_to_png(src_map[src_key], appicon_dir / fname, px_size)

        audit_16px(c["slug"], appicon_dir / "icon_16x16.png")
        audit_32px(c["slug"], appicon_dir / "icon_32x32.png")

    # Build both contact sheets
    build_contact_sheet(
        candidates,
        bg_hex="#ECECEC",
        fg_hex="#1D1D1F",
        sub_hex="#555558",
        rule_hex="#D0D0D2",
        out_path=OUT_ROOT / "contact-sheet-light.png",
        theme_label="LIGHT",
    )
    build_contact_sheet(
        candidates,
        bg_hex="#2A2A2A",
        fg_hex="#F2F2F4",
        sub_hex="#A8A8AE",
        rule_hex="#404044",
        out_path=OUT_ROOT / "contact-sheet-dark.png",
        theme_label="DARK",
    )

    print("\nAll candidates and both contact sheets rendered successfully.")


if __name__ == "__main__":
    main()
