import subprocess, sys, os
import os; P = os.environ.get("PROMO_WORK", os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "work"))
R, B = f"{P}/raw", f"{P}/build"
ICON = str(__import__("pathlib").Path(__file__).resolve().parents[2] / "Lukusali/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png")
SERIF, SANS = "/System/Library/Fonts/NewYork.ttf", "/System/Library/Fonts/SFNS.ttf"
FPS, XF = 30, 0.4
def run(cmd): subprocess.run(cmd, check=True)
def magick(*a): run(["magick", *a])

FORMATS = ["EPUB", "PDF", "FB2", "MOBI", "AZW3", "DjVu", "CBZ", "CBR", "CB7", "TXT", "RTF", "DOCX", "HTML"]

def layout(kind):
    if kind == "yt":
        W, H = 1920, 1080
        sw, sh = 432, 940; pad = 14
        bx = W - 170 - (sw + 2 * pad); by = (H - sh - 2 * pad) // 2
    else:
        W, H = 886, 1920
        sw, sh = 690, 1500; pad = 18
        bx = (W - sw - 2 * pad) // 2; by = H - 84 - (sh + 2 * pad)
    return dict(W=W, H=H, sw=sw, sh=sh, pad=pad, bx=bx, by=by, sx=bx + pad, sy=by + pad, r=int(sw * 0.135))

def assets(kind):
    L = layout(kind); d = f"{B}/{kind}"; os.makedirs(d, exist_ok=True)
    W, H = L["W"], L["H"]
    magick("-size", f"{W}x{H}", "xc:", "-sparse-color", "Barycentric", f"0,0 #1d2c5e {W},{H} #2a8c9c 0,{H} #23527a",
           "(", "-size", f"{W}x{H}", "radial-gradient:white-black", "-evaluate", "multiply", "0.18", ")",
           "-compose", "screen", "-composite", f"{d}/bg.png")
    bw, bh, R2 = L["sw"] + 2 * L["pad"], L["sh"] + 2 * L["pad"], L["r"] + L["pad"]
    magick("-size", f"{W}x{H}", "xc:none", "-fill", "#00000088",
           "-draw", f"roundrectangle {L['bx']},{L['by']+24} {L['bx']+bw},{L['by']+bh+24} {R2},{R2}",
           "-blur", "0x28", "-fill", "#0b0c10", "-stroke", "#3a3f4a", "-strokewidth", "2",
           "-draw", f"roundrectangle {L['bx']},{L['by']} {L['bx']+bw},{L['by']+bh} {R2},{R2}", f"{d}/frame.png")
    magick("-size", f"{L['sw']}x{L['sh']}", "xc:black", "-fill", "white",
           "-draw", f"roundrectangle 0,0 {L['sw']-1},{L['sh']-1} {L['r']},{L['r']}", f"{d}/mask.png")
    magick(ICON, "-resize", "300x300", "(", "-size", "300x300", "xc:black", "-fill", "white",
           "-draw", "roundrectangle 0,0 299,299 68,68", ")", "-alpha", "off", "-compose", "copy_opacity",
           "-composite", f"{d}/icon.png")
    return L

def caption(kind, name, head, sub):
    L = layout(kind); W, H = L["W"], L["H"]
    if kind == "yt":
        area = f"{L['bx'] - 170 - 120}x"
        magick("-size", f"{W}x{H}", "xc:none",
               "(", "-background", "none",
               "(", "-fill", "white", "-font", SERIF, "-pointsize", "76", "-size", area, "-interline-spacing", "-6", f"caption:{head}", ")",
               "(", "-size", "10x26", "xc:none", ")",
               "(", "-fill", "#ffffffc0", "-font", SANS, "-pointsize", "36", "-size", area, f"caption:{sub}", ")",
               "-gravity", "west", "-append", ")",
               "-gravity", "west", "-geometry", "+170-20", "-composite", f"{B}/{kind}/{name}.png")
    else:
        magick("-size", f"{W}x{H}", "xc:none",
               "(", "-background", "none",
               "(", "-fill", "white", "-font", SERIF, "-pointsize", "62", "-size", f"{W-110}x", "-gravity", "center",
               "-interline-spacing", "-4", f"caption:{head}", ")",
               "(", "-size", "10x18", "xc:none", ")",
               "(", "-fill", "#ffffffc0", "-font", SANS, "-pointsize", "31", "-size", f"{W-130}x", "-gravity", "center", f"caption:{sub}", ")",
               "-gravity", "center", "-append", ")",
               "-gravity", "north", "-geometry", f"+0+{max(60, (L['by'] - 210) // 2)}", "-composite", f"{B}/{kind}/{name}.png")

def card(kind, name, title, lines, chips=None, icon=True):
    L = layout(kind); W, H = L["W"], L["H"]; d = f"{B}/{kind}"
    big = 150 if kind == "yt" else 120
    args = ["-size", f"{W}x{H}", "xc:none", "-gravity", "center"]
    y = -170 if kind == "yt" else -260
    if icon:
        args += [f"{d}/icon.png", "-geometry", f"+0{y:+d}", "-composite"]; y += 250
    else:
        y = -200 if kind == "yt" else -330
    args += ["-fill", "white", "-font", SERIF, "-pointsize", str(big), "-annotate", f"+0{y:+d}", title]
    y += 120 if kind == "yt" else 110
    for ln, size, col in lines:
        args += ["-fill", col, "-font", SANS, "-pointsize", str(size), "-annotate", f"+0{y:+d}", ln]; y += int(size * 1.6)
    if chips:
        per = 7 if kind == "yt" else 3
        cw, ch, gap = (190, 76, 22) if kind == "yt" else (210, 84, 24)
        rows = [chips[i:i + per] for i in range(0, len(chips), per)]
        cy = H // 2 + y + 20
        draw = []
        for row in rows:
            tw = len(row) * cw + (len(row) - 1) * gap; x0 = (W - tw) // 2
            for i, c in enumerate(row):
                x = x0 + i * (cw + gap)
                draw += ["-fill", "#ffffff22", "-stroke", "#ffffff66", "-strokewidth", "2",
                         "-draw", f"roundrectangle {x},{cy} {x+cw},{cy+ch} {ch//2},{ch//2}",
                         "-stroke", "none", "-fill", "white", "-font", SANS, "-pointsize", "34" if kind == "yt" else "36",
                         "-gravity", "northwest", "-annotate", f"+{x + cw//2 - len(c)*10}+{cy + ch//2 - 22}", c, "-gravity", "center"]
            cy += ch + gap
        args += draw
    magick(*args, f"{d}/{name}.png")

def segment(kind, name, dur, pieces=None, cap=None, overlay=None):
    L = layout(kind); d = f"{B}/{kind}"; out = f"{d}/seg-{name}.mp4"
    inp = ["-loop", "1", "-t", str(dur), "-i", f"{d}/bg.png"]
    fc = []
    if pieces:
        inp += ["-loop", "1", "-t", str(dur), "-i", f"{d}/frame.png", "-loop", "1", "-t", str(dur), "-i", f"{d}/mask.png"]
        idx = 3; labels = []
        for k, (f, a, b) in enumerate(pieces):
            inp += ["-i", f"{R}/{f}.mp4"]
            fc.append(f"[{idx}:v]trim={a}:{b},setpts=PTS-STARTPTS,fps={FPS},scale={L['sw']}:{L['sh']}:flags=lanczos,setsar=1[p{k}]")
            labels.append(f"[p{k}]"); idx += 1
        used = sum(b - a for _, a, b in pieces)
        fc.append(f"{''.join(labels)}concat=n={len(labels)}:v=1:a=0,tpad=stop_mode=clone:stop_duration={max(0, dur-used)+0.1:.2f},trim=0:{dur},format=rgba[clip]")
        fc.append("[2:v]format=gray[m];[clip][m]alphamerge[ph]")
        fc.append(f"[0:v][1:v]overlay=0:0[b1];[b1][ph]overlay={L['sx']}:{L['sy']}[v0]")
        last = "v0"
        if cap:
            inp += ["-loop", "1", "-t", str(dur), "-i", cap]
            fc.append(f"[{idx}:v]format=rgba,fade=in:st=0.25:d=0.5:alpha=1[c];[{last}][c]overlay=0:0[v1]"); last = "v1"
    else:
        inp += ["-loop", "1", "-t", str(dur), "-i", overlay]
        fc.append(f"[1:v]format=rgba,fade=in:st=0.15:d=0.6:alpha=1[o];[0:v][o]overlay=0:0[v0]"); last = "v0"
    fc.append(f"[{last}]fps={FPS},format=yuv420p[out]")
    run(["ffmpeg", "-v", "error", "-y", *inp, "-filter_complex", ";".join(fc), "-map", "[out]", "-t", str(dur),
         "-c:v", "libx264", "-preset", "medium", "-crf", "16", "-r", str(FPS), out])
    return out, dur

def join(kind, segs, music, final):
    inp = []; fc = []
    for f, _ in segs: inp += ["-i", f]
    prev, off = "0:v", 0.0
    for k in range(1, len(segs)):
        off += segs[k - 1][1] - XF
        lab = f"x{k}"
        fc.append(f"[{prev}][{k}:v]xfade=transition=fade:duration={XF}:offset={off:.3f}[{lab}]"); prev = lab
    total = sum(d for _, d in segs) - XF * (len(segs) - 1)
    inp += ["-i", music]
    run(["ffmpeg", "-v", "error", "-y", *inp, "-filter_complex", ";".join(fc), "-map", f"[{prev}]", "-map", f"{len(segs)}:a",
         "-c:v", "libx264", "-preset", "slow", "-crf", "17", "-profile:v", "high", "-pix_fmt", "yuv420p", "-r", str(FPS),
         "-c:a", "aac", "-b:a", "256k", "-ar", "44100", "-t", f"{total:.3f}", "-movflags", "+faststart", final])
    print(final, total)

CAPS = {
 "library": ("Your library, beautifully arranged.", "EPUB, PDF, comics and more, with real covers."),
 "reading": ("Pages that feel like paper.", "Smooth page turns and fine typography."),
 "themes":  ("Read your way.", "Day, Paper, Sepia, Night. Pick a font and size."),
 "search":  ("Find any word instantly.", "Search the whole book and jump straight to it."),
 "catalogs":("Thousands of free classics.", "Browse Project Gutenberg and other OPDS catalogs."),
}
kind = sys.argv[1]
L = assets(kind)
for k, (h, s) in CAPS.items(): caption(kind, k, h, s)
if kind == "yt":
    card(kind, "intro", "Lukusali", [("A beautiful reader for every book.", 44, "#ffffffd0")])
    card(kind, "formats", "Opens every book you own", [], chips=FORMATS, icon=False)
    card(kind, "end", "Lukusali", [("For iPhone, iPad and Mac", 44, "#ffffffd0")])
    segs = [segment(kind, "intro", 4.1, overlay=f"{B}/yt/intro.png"),
            segment(kind, "library", 6.0, [("a-library", 2.5, 6.0), ("a-library", 10.9, 11.75), ("a-library", 12.75, 14.4)], f"{B}/yt/library.png"),
            segment(kind, "reading", 5.0, [("b-read", 0.6, 5.6)], f"{B}/yt/reading.png"),
            segment(kind, "themes", 5.0, [("b-read", 6.4, 11.4)], f"{B}/yt/themes.png"),
            segment(kind, "search", 5.0, [("d-search", 2.0, 3.2), ("d-search", 11.7, 15.5)], f"{B}/yt/search.png"),
            segment(kind, "catalogs", 5.6, [("e-catalogs", 2.0, 4.0), ("e-catalogs", 7.2, 9.5), ("e-catalogs", 14.7, 15.45)], f"{B}/yt/catalogs.png"),
            segment(kind, "formats", 5.0, overlay=f"{B}/yt/formats.png"),
            segment(kind, "end", 7.1, overlay=f"{B}/yt/end.png")]
    join(kind, segs, f"{B}/music40.wav", f"{P}/Lukusali-promo-YouTube-1080p.mp4")
else:
    card(kind, "end", "Lukusali", [("A beautiful reader", 46, "#ffffffd0"), ("for every book.", 46, "#ffffffd0")])
    segs = [segment(kind, "library", 5.5, [("a-library", 2.5, 6.0), ("a-library", 10.9, 11.75), ("a-library", 12.75, 13.9)], f"{B}/as/library.png"),
            segment(kind, "reading", 5.0, [("b-read", 0.6, 5.6)], f"{B}/as/reading.png"),
            segment(kind, "themes", 5.0, [("b-read", 6.4, 11.4)], f"{B}/as/themes.png"),
            segment(kind, "search", 5.0, [("d-search", 2.0, 3.2), ("d-search", 11.7, 15.5)], f"{B}/as/search.png"),
            segment(kind, "catalogs", 5.6, [("e-catalogs", 2.0, 4.0), ("e-catalogs", 7.2, 9.5), ("e-catalogs", 14.7, 15.45)], f"{B}/as/catalogs.png"),
            segment(kind, "end", 5.4, overlay=f"{B}/as/end.png")]
    join(kind, segs, f"{B}/music30.wav", f"{P}/Lukusali-AppPreview-886x1920.mp4")
