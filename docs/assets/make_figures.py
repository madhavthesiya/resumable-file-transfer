#!/usr/bin/env python3
"""Generate the README's branded SVGs, light and dark.

Three figures, each emitted twice:

    logo-{light,dark}.svg          wordmark for the README header
    stats-{light,dark}.svg         the four numbers worth knowing
    architecture-{light,dark}.svg  the request path, server to client

Everything is drawn from primitives here rather than exported from a design
tool, so the figures are diffable, regenerate deterministically, and carry no
binary assets in the repository. Colours follow GitHub's own light and dark
palettes so a figure sits on the page instead of floating in a bright box.

    python3 docs/assets/make_figures.py
"""

from __future__ import annotations

import os

HERE = os.path.dirname(os.path.abspath(__file__))

FONT = ("-apple-system, BlinkMacSystemFont, 'Segoe UI', Helvetica, "
        "'DejaVu Sans', Arial, sans-serif")
MONO = "'SFMono-Regular', Consolas, 'Liberation Mono', 'DejaVu Sans Mono', monospace"

THEMES = {
    "light": {
        "fg": "#1f2328", "muted": "#59636e", "faint": "#818b98",
        "accent": "#0969da", "accent2": "#bc4c00", "good": "#1a7f37",
        "border": "#d1d9e0", "surface": "#f6f8fa", "surface2": "#ffffff",
    },
    "dark": {
        "fg": "#e6edf3", "muted": "#9198a1", "faint": "#6e7681",
        "accent": "#58a6ff", "accent2": "#f0883e", "good": "#3fb950",
        "border": "#3d444d", "surface": "#161b22", "surface2": "#0d1117",
    },
}


def esc(s: str) -> str:
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def svg(width: int, height: int, body: str, title: str) -> str:
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" '
        'viewBox="0 0 %d %d" font-family="%s" role="img" aria-label="%s">\n'
        '%s\n</svg>\n' % (width, height, width, height, FONT, esc(title), body)
    )


def text(x, y, s, size=13, fill="#000", weight=400, anchor="start",
         family=None, opacity=None, spacing=None):
    extra = ""
    if family:
        extra += ' font-family="%s"' % family
    if opacity is not None:
        extra += ' opacity="%s"' % opacity
    if spacing is not None:
        extra += ' letter-spacing="%s"' % spacing
    return ('<text x="%.1f" y="%.1f" font-size="%.1f" font-weight="%d" '
            'fill="%s" text-anchor="%s"%s>%s</text>'
            % (x, y, size, weight, fill, anchor, extra, esc(s)))


def rect(x, y, w, h, fill="none", stroke=None, rx=6, sw=1, dash=None, opacity=None):
    extra = ""
    if stroke:
        extra += ' stroke="%s" stroke-width="%.1f"' % (stroke, sw)
    if dash:
        extra += ' stroke-dasharray="%s"' % dash
    if opacity is not None:
        extra += ' opacity="%s"' % opacity
    return ('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" rx="%.1f" '
            'fill="%s"%s/>' % (x, y, w, h, rx, fill, extra))


def line(x1, y1, x2, y2, stroke, sw=1.2, dash=None, cap="round"):
    extra = ' stroke-dasharray="%s"' % dash if dash else ""
    return ('<line x1="%.1f" y1="%.1f" x2="%.1f" y2="%.1f" stroke="%s" '
            'stroke-width="%.1f" stroke-linecap="%s"%s/>'
            % (x1, y1, x2, y2, stroke, sw, cap, extra))


def arrow_defs(color, name):
    return ('<marker id="%s" viewBox="0 0 10 10" refX="9" refY="5" '
            'markerWidth="6" markerHeight="6" orient="auto-start-reverse">'
            '<path d="M 0 0 L 10 5 L 0 10 z" fill="%s"/></marker>' % (name, color))


# --------------------------------------------------------------------- logo

def logo(t: dict) -> str:
    """A wordmark: a transfer bar that breaks and resumes, then the name."""
    w, h = 430, 64
    b = []
    cx, cy = 14, 32

    # Mark: three stacked tracks. The middle one is interrupted and picks up
    # again - the whole project in one glyph.
    track_x, track_w = cx, 36
    for i, y in enumerate((cy - 11, cy, cy + 11)):
        if i == 1:
            # broken track: filled, gap, then resumed
            b.append(rect(track_x, y - 2.5, 15, 5, fill=t["accent"], rx=2.5))
            b.append(rect(track_x + 19, y - 2.5, 17, 5, fill=t["accent"], rx=2.5,
                          opacity="0.45"))
            b.append(line(track_x + 15.5, y, track_x + 18.5, y, t["accent2"],
                          sw=1.6, dash="1.5 2"))
        else:
            b.append(rect(track_x, y - 2.5, track_w, 5, fill=t["muted"], rx=2.5,
                          opacity="0.35"))

    tx = cx + track_w + 16
    b.append(text(tx, cy + 1, "resumable", size=21, fill=t["fg"], weight=600))
    b.append(text(tx + 103, cy + 1, "file-transfer", size=21, fill=t["muted"],
                  weight=400))
    b.append(text(tx + 1, cy + 19, "fault-tolerant TCP distribution in C11",
                  size=11, fill=t["faint"], weight=400, spacing="0.2"))
    return svg(w, h, "\n".join(b), "resumable-file-transfer")


# -------------------------------------------------------------------- stats

STATS = [
    ("20×", "less traffic under faults", "498 MiB → 24 MiB received", "accent"),
    ("0", "CRC mismatches", "across 2,935,076 files received", "good"),
    ("5.33×", "from 1 to 8 connections", "over Wi-Fi, vs its own K = 1", "accent"),
    ("392", "benchmark runs", "340 loopback, 52 over Wi-Fi", "muted"),
]


def stats(t: dict) -> str:
    w, h = 940, 128
    pad, gap = 0, 14
    cols = len(STATS)
    cw = (w - pad * 2 - gap * (cols - 1)) / cols
    b = []
    for i, (big, label, sub, tone) in enumerate(STATS):
        x = pad + i * (cw + gap)
        b.append(rect(x, 0, cw, h, fill=t["surface"], stroke=t["border"], rx=8))
        b.append(line(x + 18, 26, x + 18 + 28, 26, t[tone], sw=3))
        b.append(text(x + 18, 72, big, size=38, fill=t["fg"], weight=700))
        b.append(text(x + 18, 95, label, size=13.5, fill=t["fg"], weight=600))
        b.append(text(x + 18, 113, sub, size=11.5, fill=t["muted"]))
    alt = ("20x less traffic under faults, 498 MiB to 24 MiB received. "
           "Zero CRC mismatches across 2,935,076 files received. "
           "5.33x throughput from 1 to 8 connections over Wi-Fi. "
           "392 benchmark runs, 340 on loopback and 52 over Wi-Fi.")
    return svg(w, h, "\n".join(b), alt)


# ------------------------------------------------------------- architecture

def architecture(t: dict) -> str:
    w, h = 940, 420
    b = [('<defs>%s%s</defs>'
          % (arrow_defs(t["accent"], "ar"), arrow_defs(t["muted"], "am")))]

    panel_w, panel_h = 352, 334
    sx, cx_, py = 16, w - panel_w - 16, 54

    def panel(x, label):
        out = [rect(x, py, panel_w, panel_h, fill=t["surface"],
                    stroke=t["border"], rx=10),
               text(x + 18, py - 14, label, size=12.5, fill=t["faint"],
                    weight=600, spacing="1.4")]
        return out

    def card(x, y, bw, bh, title, lines, accent=None):
        out = [rect(x, y, bw, bh, fill=t["surface2"], stroke=t["border"], rx=7)]
        if accent:
            out.append(rect(x, y, 3, bh, fill=accent, rx=1.5))
        out.append(text(x + 14, y + 20, title, size=12.5, fill=t["fg"], weight=600))
        for i, ln in enumerate(lines):
            out.append(text(x + 14, y + 38 + i * 15, ln, size=11, fill=t["muted"]))
        return out

    # ---- server ---------------------------------------------------------
    b += panel(sx, "SERVER")
    ix, iw = sx + 18, panel_w - 36
    b += card(ix, py + 20, iw, 68, "topic table",
              ["built before listen(), never mutated",
               "scandir + alphasort fixes file order"], t["accent"])
    b += card(ix, py + 104, iw, 52, "accept loop",
              ["thread per client, or serve inline"], t["accent"])
    b += card(ix, py + 172, iw, 68, "session table",
              ["8-byte id, mutex, 60 s idle eviction",
               "tracks sent and acked positions"], t["accent2"])
    b += card(ix, py + 256, iw, 56, "fault injection",
              ["p per 16 KiB chunk, seeded"], t["accent2"])
    b.append(line(ix + iw / 2, py + 88, ix + iw / 2, py + 100, t["muted"], sw=1))
    b.append(line(ix + iw / 2, py + 156, ix + iw / 2, py + 168, t["muted"], sw=1))

    # ---- client ---------------------------------------------------------
    b += panel(cx_, "CLIENT")
    jx, jw = cx_ + 18, panel_w - 36
    b += card(jx, py + 20, jw, 68, "receive and verify",
              ["write to disk, fold into running CRC-32",
               "compare against the announced checksum"], t["good"])
    b += card(jx, py + 104, jw, 68, "checkpoint every 64 KiB",
              ["write .tmp, then rename() - atomic",
               "position is (file_idx, byte_offset)"], t["good"])
    b += card(jx, py + 188, jw, 68, "on a break: resume",
              ["reconnect, claim position, rebuild CRC",
               "server clamps to min(claimed, sent)"], t["accent2"])
    b += card(jx, py + 272, jw, 40, "parallel: K connections, byte ranges",
              [], t["accent"])
    b.append(line(jx + jw / 2, py + 88, jx + jw / 2, py + 100, t["muted"], sw=1))
    b.append(line(jx + jw / 2, py + 172, jx + jw / 2, py + 184, t["muted"], sw=1))

    # ---- wire -----------------------------------------------------------
    mx = (sx + panel_w + cx_) / 2
    b.append(text(mx, py + 92, "TCP", size=12, fill=t["faint"], weight=600,
                  anchor="middle", spacing="1.2"))
    b.append('<line x1="%.1f" y1="%.1f" x2="%.1f" y2="%.1f" stroke="%s" '
             'stroke-width="1.6" marker-end="url(#ar)"/>'
             % (sx + panel_w + 6, py + 112, cx_ - 6, py + 112, t["accent"]))
    b.append(text(mx, py + 130, "16 KiB chunks", size=10.5, fill=t["muted"],
                  anchor="middle"))
    b.append('<line x1="%.1f" y1="%.1f" x2="%.1f" y2="%.1f" stroke="%s" '
             'stroke-width="1.4" marker-end="url(#am)"/>'
             % (cx_ - 6, py + 164, sx + panel_w + 6, py + 164, t["muted"]))
    b.append(text(mx, py + 182, "REQ_ACK", size=10.5, fill=t["muted"],
                  anchor="middle", family=MONO))

    # header strip
    hy = py + 222
    b.append(rect(mx - 68, hy, 136, 34, fill=t["surface2"], stroke=t["border"], rx=6))
    seg = [("type", 28, t["accent"]), ("flg", 26, t["accent2"]), ("length", 74, t["muted"])]
    ox = mx - 68
    for name, sw_, col in seg:
        b.append(line(ox + 2, hy + 13, ox + sw_ - 2, hy + 13, col, sw=2.5))
        b.append(text(ox + sw_ / 2, hy + 28, name, size=8.5, fill=t["muted"],
                      anchor="middle", family=MONO))
        ox += sw_
    b.append(text(mx, hy - 8, "6-byte header, big-endian", size=10.5,
                  fill=t["faint"], anchor="middle"))

    alt = ("Server and client. The server builds an immutable topic table "
           "before listening, accepts with one thread per client, tracks "
           "sessions in a mutex-guarded table and injects faults per 16 KiB "
           "chunk. Data flows over TCP in 16 KiB chunks behind a 6-byte "
           "big-endian header; the client acknowledges with REQ_ACK. The "
           "client writes to disk while folding bytes into a running CRC-32, "
           "checkpoints every 64 KiB with an atomic rename, and on a break "
           "reconnects and claims a position that the server clamps to the "
           "minimum of claimed and actually sent.")
    return svg(w, h, "\n".join(b), alt)


# --------------------------------------------------------------------- main

def main() -> None:
    figures = {"logo": logo, "stats": stats, "architecture": architecture}
    for name, fn in figures.items():
        for theme, t in THEMES.items():
            suffix = "-dark" if theme == "dark" else "-light"
            path = os.path.join(HERE, name + suffix + ".svg")
            with open(path, "w", encoding="utf-8", newline="\n") as fh:
                fh.write(fn(t))
            print("  %s" % os.path.basename(path))


if __name__ == "__main__":
    print("writing branded figures:")
    main()
