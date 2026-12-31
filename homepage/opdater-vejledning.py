"""Puts the user guide (Assets/README.md) into the homepage, as the section "Vejledning" in index.html,
and copies its pictures to homepage/images.

Run it from the project folder whenever the guide changes:  python3 -I homepage/opdater-vejledning.py
Headings are moved one level down (# -> h2), so the guide fits as a section in the page.
Anchors are made the way GitHub makes them, so the guide's table of contents keeps working.
"""
import html
import re
import sys

import os
import shutil

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
src_path = os.path.join(root, "Assets", "README.md")
page_path = os.path.join(root, "homepage", "index.html")
lines = open(src_path, encoding="utf-8").read().split("\n")


def slug(text):
    text = re.sub(r"[`*_~=\[\]()]", "", text)  # formatting characters
    text = text.lower()
    text = re.sub(r"[^\w\- ]", "", text)        # punctuation, keeping letters like æøå
    return text.replace(" ", "-")


used_slugs = {}


def unique_slug(text):
    s = slug(text)
    n = used_slugs.get(s, 0)
    used_slugs[s] = n + 1
    return s if n == 0 else f"{s}-{n}"


def inline(text):
    # Code spans first, so nothing inside them is formatted.
    codes = []

    def keep_code(m):
        code = m.group(2)
        # As in CommonMark: one space on each side is padding (it lets a span start or end with a backtick).
        if len(code) > 2 and code.startswith(" ") and code.endswith(" "):
            code = code[1:-1]
        codes.append(f"<code>{html.escape(code, quote=False)}</code>")
        return f"\x00{len(codes) - 1}\x00"

    # A run of backticks opens a code span that the same number of backticks closes.
    text = re.sub(r"(?<!`)(`+)(?!`)(.+?)(?<!`)\1(?!`)", keep_code, text)
    text = html.escape(text, quote=False)
    # The few HTML tags the guide uses as Markdown.
    text = re.sub(r"&lt;(/?u|br)&gt;", r"<\1>", text)
    text = re.sub(r"!\[([^\]]*)\]\(([^)]+)\)",
                  lambda m: f'<img src="{m.group(2)}" alt="{m.group(1)}" loading="lazy">', text)
    text = re.sub(r"\[([^\]]+)\]\(([^)]+)\)", r'<a href="\2">\1</a>', text)
    text = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", text)
    text = re.sub(r"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])", r"<em>\1</em>", text)
    text = re.sub(r"(?<![\w])_(?!\s)(.+?)(?<!\s)_(?![\w])", r"<em>\1</em>", text)
    text = re.sub(r"~~(.+?)~~", r"<del>\1</del>", text)
    text = re.sub(r"==(.+?)==", r"<mark>\1</mark>", text)
    return re.sub(r"\x00(\d+)\x00", lambda m: codes[int(m.group(1))], text)


def split_row(row):
    """The cells of a table row, ignoring | inside code spans and escaped \\|."""
    row = row.strip()
    if row.startswith("|"):
        row = row[1:]
    if row.endswith("|") and not row.endswith("\\|"):
        row = row[:-1]
    cells, cell, in_code, i = [], "", False, 0
    while i < len(row):
        c = row[i]
        if c == "\\" and i + 1 < len(row) and row[i + 1] == "|":
            cell += "|"
            i += 2
            continue
        if c == "`":
            in_code = not in_code
        if c == "|" and not in_code:
            cells.append(cell.strip())
            cell = ""
        else:
            cell += c
        i += 1
    cells.append(cell.strip())
    return cells


TASK = re.compile(r"^\[([ xX/\-])\]\s+(.*)$")
TASK_BOX = {" ": "☐", "x": "☑", "X": "☑", "/": "◐", "-": "☒"}


def list_item(content):
    task = TASK.match(content)
    if task:
        mark = task.group(1)
        cls = {"x": "done", "X": "done", "/": "in-progress", "-": "cancelled"}.get(mark, "open")
        return f'<li class="task {cls}"><span class="checkbox" aria-hidden="true">{TASK_BOX[mark]}</span> {inline(task.group(2))}'
    return f"<li>{inline(content)}"


out = []
i = 0
open_lists = []  # (tag, indent)


def close_lists(indent=-1):
    while open_lists and open_lists[-1][1] > indent:
        out.append(f"</li></{open_lists.pop()[0]}>")


while i < len(lines):
    line = lines[i]
    stripped = line.strip()

    # Fenced code block.
    if stripped.startswith("```"):
        close_lists()
        language = stripped[3:].strip()
        code = []
        i += 1
        while i < len(lines) and not lines[i].strip().startswith("```"):
            code.append(lines[i])
            i += 1
        cls = f' class="language-{html.escape(language)}"' if language else ""
        out.append(f"<pre><code{cls}>{html.escape(chr(10).join(code), quote=False)}</code></pre>")
        i += 1
        continue

    # List item (- * + or 1.), nested by indentation.
    m = re.match(r"^(\s*)([-*+]|\d+\.)\s+(.*)$", line)
    if m and not re.fullmatch(r"[-*_]{3,}", stripped):
        indent = len(m.group(1).replace("\t", "    "))
        tag = "ol" if m.group(2)[0].isdigit() else "ul"
        close_lists(indent)
        if open_lists and open_lists[-1][1] == indent and open_lists[-1][0] != tag:
            out.append(f"</li></{open_lists.pop()[0]}>")
        if open_lists and open_lists[-1][1] == indent:
            out.append("</li>" + list_item(m.group(3)))
        else:
            start = ""
            if tag == "ol" and m.group(2) != "1.":
                start = f' start="{m.group(2)[:-1]}"'
            out.append(f"<{tag}{start}>" + list_item(m.group(3)))
            open_lists.append((tag, indent))
        i += 1
        continue

    # A line continuing a list item (indented, not blank).
    if open_lists and stripped and line.startswith(" "):
        out.append("<br>" + inline(stripped))
        i += 1
        continue

    close_lists()

    if not stripped:
        i += 1
        continue

    # Divider.
    if re.fullmatch(r"(-{3,}|\*{3,}|_{3,})", stripped):
        out.append("<hr>")
        i += 1
        continue

    # Heading, one level down.
    h = re.match(r"^(#{1,6})\s+(.*?)\s*#*$", stripped)
    if h:
        level = min(len(h.group(1)) + 1, 6)
        text = h.group(2)
        out.append(f'<h{level} id="{html.escape(unique_slug(text))}">{inline(text)}</h{level}>')
        i += 1
        continue

    # Block quote: consecutive > lines, blank > lines separate paragraphs.
    if stripped.startswith(">"):
        paragraphs, current = [], []
        while i < len(lines) and lines[i].strip().startswith(">"):
            text = lines[i].strip()[1:].strip()
            if text:
                current.append(inline(text))
            elif current:
                paragraphs.append(current)
                current = []
            i += 1
        if current:
            paragraphs.append(current)
        out.append("<blockquote>" + "".join(f"<p>{' '.join(p)}</p>" for p in paragraphs) + "</blockquote>")
        continue

    # Table: a | row followed by a separator row.
    if stripped.startswith("|") and i + 1 < len(lines) and re.fullmatch(r"\|?[\s:|-]+\|?", lines[i + 1].strip()):
        header = split_row(stripped)
        aligns = []
        for cell in split_row(lines[i + 1].strip()):
            cell = cell.strip()
            aligns.append("center" if cell.startswith(":") and cell.endswith(":")
                          else "right" if cell.endswith(":") else "")
        i += 2
        rows = []
        while i < len(lines) and lines[i].strip().startswith("|"):
            rows.append(split_row(lines[i].strip()))
            i += 1

        def cells(row, tag):
            parts = []
            for col, cell in enumerate(row):
                align = aligns[col] if col < len(aligns) else ""
                style = f' style="text-align: {align}"' if align else ""
                parts.append(f"<{tag}{style}>{inline(cell)}</{tag}>")
            return "<tr>" + "".join(parts) + "</tr>"

        body = "\n".join(cells(r, "td") for r in rows)
        out.append(f'<div class="table"><table><thead>{cells(header, "th")}</thead>\n<tbody>\n{body}\n</tbody></table></div>')
        continue

    # A picture on its own line: a figure with the alt text as caption.
    img = re.fullmatch(r"!\[([^\]]*)\]\(([^)]+)\)", stripped)
    if img:
        alt = html.escape(img.group(1))
        out.append(f'<figure><img src="{img.group(2)}" alt="{alt}" loading="lazy"><figcaption>{inline(img.group(1))}</figcaption></figure>')
        i += 1
        continue

    # Paragraph: lines until a blank line or another block.
    para = [stripped]
    i += 1
    while i < len(lines):
        nxt = lines[i].strip()
        if (not nxt or nxt.startswith(("#", ">", "|", "```", "![")) or re.match(r"^([-*+]|\d+\.)\s", nxt)
                or re.fullmatch(r"(-{3,}|\*{3,}|_{3,})", nxt)):
            break
        para.append(nxt)
        i += 1
    out.append("<p>" + "<br>".join(inline(p) for p in para) + "</p>" if any(p.endswith("  ") for p in para)
               else "<p>" + " ".join(inline(p) for p in para) + "</p>")

close_lists()
guide = "\n".join(out)

# Replace what's between the markers in index.html.
page = open(page_path, encoding="utf-8").read()
start = page.index("<!-- VEJLEDNING START")
start = page.index("-->", start) + 3
end = page.index("<!-- VEJLEDNING SLUT -->")
page = page[:start] + "\n" + guide + "\n            " + page[end:]
open(page_path, "w", encoding="utf-8").write(page)

# Copy the pictures the guide shows.
images = sorted(set(re.findall(r'src="(images/[^"]+)"', guide)))
os.makedirs(os.path.join(root, "homepage", "images"), exist_ok=True)
for image in images:
    shutil.copyfile(os.path.join(root, "Assets", image), os.path.join(root, "homepage", image))
print(f"{len(images)} images copied, guide inserted in homepage/index.html")

# Report links to anchors that don't exist, so broken table-of-contents entries show up.
ids = set(re.findall(r' id="([^"]+)"', "\n".join(out)))
for target in sorted(set(re.findall(r'href="#([^"]+)"', "\n".join(out)))):
    if target not in ids:
        print("missing anchor:", target)
