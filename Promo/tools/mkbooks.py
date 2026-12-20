import subprocess, zipfile, os, sys, html
out = sys.argv[1]
F = "/System/Library/Fonts/NewYork.ttf"; FI = "/System/Library/Fonts/NewYorkItalic.ttf"
books = [
 ("Moby-Dick", "Herman Melville", "#0f3b57", "#e8d9b5", "Call me Ishmael. Some years ago—never mind how long precisely—having little or no money in my purse, and nothing particular to interest me on shore, I thought I would sail about a little and see the watery part of the world."),
 ("Anna Karenina", "Leo Tolstoy", "#6b1d2a", "#f1d6a0", "Happy families are all alike; every unhappy family is unhappy in its own way."),
 ("Frankenstein", "Mary Shelley", "#1d2b24", "#b9d3a8", "You will rejoice to hear that no disaster has accompanied the commencement of an enterprise which you have regarded with such evil forebodings."),
 ("Alice in Wonderland", "Lewis Carroll", "#f2c14e", "#3a2d5c", "Alice was beginning to get very tired of sitting by her sister on the bank, and of having nothing to do."),
 ("Dracula", "Bram Stoker", "#140d12", "#c8102e", "Left Munich at 8:35 P.M., on 1st May, arriving at Vienna early next morning."),
 ("The Odyssey", "Homer", "#c86b3c", "#fbeedd", "Tell me, O muse, of that ingenious hero who travelled far and wide after he had sacked the famous town of Troy."),
 ("Jane Eyre", "Charlotte Brontë", "#4a5d7e", "#f4efe6", "There was no possibility of taking a walk that day."),
 ("The Time Machine", "H. G. Wells", "#2a2a2a", "#58c4c6", "The Time Traveller (for so it will be convenient to speak of him) was expounding a recondite matter to us."),
 ("Crime and Punishment", "Fyodor Dostoevsky", "#a33b20", "#1b1b1b", "On an exceptionally hot evening early in July a young man came out of the garret in which he lodged."),
 ("Sherlock Holmes", "Arthur Conan Doyle", "#2f4a3a", "#e6c87a", "To Sherlock Holmes she is always the woman."),
 ("Little Women", "Louisa May Alcott", "#e7b7b0", "#4b2c3a", "“Christmas won't be Christmas without any presents,” grumbled Jo, lying on the rug."),
]
def cover(path, title, author, bg, fg):
    words = title.split(); lines = []
    cur = ""
    for w in words:
        if len(cur + " " + w) > 11 and cur: lines.append(cur); cur = w
        else: cur = (cur + " " + w).strip()
    lines.append(cur)
    t = "\n".join(lines)
    subprocess.run(["magick", "-size", "600x900", f"xc:{bg}",
        "-fill", "none", "-stroke", fg, "-strokewidth", "3", "-draw", "rectangle 36,36 564,864",
        "-strokewidth", "1", "-draw", "rectangle 48,48 552,852",
        "-stroke", "none", "-fill", fg, "-font", F, "-pointsize", "70", "-interline-spacing", "-8",
        "-gravity", "center", "-annotate", "+0-90", t,
        "-draw", "rectangle 260,560 340,563",
        "-font", FI, "-pointsize", "34", "-annotate", "+0+190", author,
        "-quality", "90", path], check=True)
for title, author, bg, fg, text in books:
    slug = title.lower().replace(" ", "-")
    img = f"{out}/{slug}.jpg"; cover(img, title, author, bg, fg)
    paras = "".join(f"<p>{html.escape(text)}</p>" for _ in range(1))
    z = zipfile.ZipFile(f"{out}/{slug}.epub", "w")
    z.writestr(zipfile.ZipInfo("mimetype"), "application/epub+zip")
    z.writestr("META-INF/container.xml", '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>', zipfile.ZIP_DEFLATED)
    z.writestr("OEBPS/content.opf", f'''<?xml version="1.0" encoding="utf-8"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">demo-{slug}</dc:identifier><dc:title>{html.escape(title)}</dc:title><dc:creator>{html.escape(author)}</dc:creator><dc:language>en</dc:language><meta name="cover" content="cover"/><meta property="dcterms:modified">2026-01-01T00:00:00Z</meta></metadata><manifest><item id="cover" href="cover.jpg" media-type="image/jpeg" properties="cover-image"/><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/><item id="c1" href="c1.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="c1"/></spine></package>''', zipfile.ZIP_DEFLATED)
    z.writestr("OEBPS/nav.xhtml", '<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><body><nav epub:type="toc"><ol><li><a href="c1.xhtml">Chapter 1</a></li></ol></nav></body></html>', zipfile.ZIP_DEFLATED)
    z.writestr("OEBPS/c1.xhtml", f'<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>{html.escape(title)}</title></head><body><h1>Chapter 1</h1>{paras}</body></html>', zipfile.ZIP_DEFLATED)
    z.write(img, "OEBPS/cover.jpg"); z.close(); os.remove(img)
print("ok")
