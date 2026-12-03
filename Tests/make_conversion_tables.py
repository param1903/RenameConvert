#!/usr/bin/env python3
"""Splice the measured conversion tables into docs/CONVERSIONS.md.

The tables in docs/CONVERSIONS.md claim that a tick means "this converts".  A tick
that was typed by hand is a promise; a tick that came out of the matrix is a
measurement.  This script takes the matrix's own results file and rewrites the
tables from it, so the document cannot claim more than was measured.

    ./Tests/matrix_test.sh "$TMPDIR/rc_fixtures"     # writes results.tsv
    ./Tests/make_conversion_tables.py <work>/results.tsv [docs/CONVERSIONS.md]

It rewrites two things:

  * every "| from \\ to | ..." table — each row is rebuilt from the matrix result
    for that (source, target) pair.  ✓ = converted, · = a same-format rename
    (the file already was that format), — = refused.
  * the Totals table — the pairs, converted and refused counts per family.

Any pair the matrix did not measure is left as it was in the file (the script
says how many it left alone), so a missing measurement can never be turned into
a silent tick.
"""

import os
import re
import sys
from collections import Counter

# The 43 measured sources, split into four families that partition them exactly
# (11 + 14 + 10 + 8 = 43), so the Totals table adds up to the real pair count.
PICTURES = ["jpg", "png", "webp", "heic", "tiff", "gif", "bmp", "avif", "ico", "svg", "psd"]
DOCUMENTS = ["md", "markdown", "txt", "docx", "odt", "rtf", "html", "epub",
             "rst", "org", "ipynb", "tex", "pdf", "doc"]
VIDEO = ["mp4", "mov", "m4v", "mkv", "webm", "avi", "wmv", "flv", "ts", "m2ts"]
AUDIO = ["mp3", "m4a", "aac", "wav", "flac", "ogg", "opus", "aiff"]

FAMILIES = [
    ("picture", "pictures (jpg, png, webp, heic, tiff, gif, bmp, avif, ico, svg, psd)", PICTURES),
    ("document", "documents and text (md, markdown, txt, docx, odt, rtf, html, epub, rst, org, "
                 "ipynb, tex, pdf, doc)", DOCUMENTS),
    ("video", "video (mp4, mov, m4v, mkv, webm, avi, wmv, flv, ts, m2ts)", VIDEO),
    ("audio", "audio (mp3, m4a, aac, wav, flac, ogg, opus, aiff)", AUDIO),
]

# extension -> family
FAMILY_OF = {}
for _key, _label, _extensions in FAMILIES:
    for _extension in _extensions:
        FAMILY_OF[_extension] = _key


def read_results(path):
    """(source, target) -> 'success' | 'refused'"""
    results = {}
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            parts = line.rstrip("\n").split("\t")
            if len(parts) < 4:
                continue
            _, source, target, verdict = parts[0], parts[1], parts[2], parts[3]
            if not source.startswith("src."):
                continue
            results[(source[4:].lower(), target.lower())] = verdict
    return results


def split_row(line):
    """The cells of a markdown table row."""
    return [cell.strip() for cell in line.strip().strip("|").split("|")]


def rewrite_grid_tables(text, results):
    """Rebuild every '| from \\ to | ...' table from the measured results."""
    unchanged = 0
    rewritten = 0
    out = []
    lines = text.split("\n")
    index = 0
    while index < len(lines):
        line = lines[index]
        if line.startswith("| from") and line.rstrip().endswith("|"):
            header = split_row(line)
            targets = [cell.lower() for cell in header[1:]]
            block = [line]
            index += 1
            block.append(lines[index])       # the separator row
            index += 1
            rows = []
            while index < len(lines) and lines[index].startswith("|"):
                rows.append(lines[index])
                index += 1
            # the source column is as wide as the longest source name in the table
            width = max([len(split_row(row)[0]) for row in rows] + [len(header[0])])
            new_rows = []
            for row in rows:
                cells = split_row(row)
                source = cells[0].lower()
                marks = []
                for target, old in zip(targets, cells[1:]):
                    verdict = results.get((source, target))
                    if verdict is None:
                        # not measured — keep what the file said, and say so
                        marks.append(old)
                        unchanged += 1
                        continue
                    if verdict != "success":
                        marks.append("—")
                    elif source == target:
                        marks.append("·")
                    else:
                        marks.append("✓")
                new_rows.append("| %s | %s |" % (source.ljust(width), " | ".join(marks)))
                rewritten += 1
            out.extend(block + new_rows)
            continue
        out.append(line)
        index += 1
    return "\n".join(out), rewritten, unchanged


def rewrite_totals(text, results):
    """Rebuild the Totals table and the sentence under it."""
    converted = Counter()
    refused = Counter()
    unknown = []
    for (source, _target), verdict in results.items():
        family = FAMILY_OF.get(source)
        if family is None:
            unknown.append(source)
            continue
        if verdict == "success":
            converted[family] += 1
        else:
            refused[family] += 1
    if unknown:
        print("!! sources in no family (not counted): %s" % ", ".join(sorted(set(unknown))))

    rows = []
    total_pairs = total_ok = total_refused = 0
    for key, label, _extensions in FAMILIES:
        pairs = converted[key] + refused[key]
        ok = converted[key]
        no = refused[key]
        total_pairs += pairs
        total_ok += ok
        total_refused += no
        rows.append("| %s | %d | %d | %d |" % (label, pairs, ok, no))
    rows.append("| **total** | **%s** | **%d** | **%d** |"
                % (f"{total_pairs:,}", total_ok, total_refused))

    same = sum(1 for (source, target), verdict in results.items()
               if verdict == "success" and source == target)

    table = "\n".join(rows)

    # Replace only the rows of the existing Totals table, keeping its header.
    pattern = re.compile(
        r"(\| source \| pairs \| converted \| refused in plain language \|\n"
        r"\|[-|]+\|\n)(?:\|.*\n)+")
    text, count = pattern.subn(lambda m: m.group(1) + table + "\n", text)
    if count != 1:
        print("!! the Totals table was not found (%d matches) — not rewritten" % count)
        return text, total_ok, total_refused, same

    sentence = re.compile(
        r"\d+ of the [\d,]+ \"converted\" results are a same-format rename — the file already was "
        r"that format, so\nthe app only renames it\. The other [\d,]+ are real conversions\.")
    replacement = ("%d of the %s \"converted\" results are a same-format rename — the file already "
                   "was that format, so\nthe app only renames it. The other %s are real "
                   "conversions." % (same, f"{total_ok:,}", f"{total_ok - same:,}"))
    text, count = sentence.subn(replacement, text)
    if count != 1:
        print("!! the totals sentence was not found (%d matches) — not rewritten" % count)
    return text, total_ok, total_refused, same


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    results_path = sys.argv[1]
    doc_path = sys.argv[2] if len(sys.argv) > 2 else os.path.join(
        os.path.dirname(os.path.abspath(__file__)), "..", "docs", "CONVERSIONS.md")
    doc_path = os.path.abspath(doc_path)

    if not os.path.exists(results_path):
        print("✗ No results file at %s" % results_path)
        return 2
    if not os.path.exists(doc_path):
        print("✗ No document at %s" % doc_path)
        return 2

    results = read_results(results_path)
    if not results:
        print("✗ %s holds no results" % results_path)
        return 2

    with open(doc_path, encoding="utf-8") as handle:
        text = handle.read()

    text, rewritten, unchanged = rewrite_grid_tables(text, results)
    text, ok, refused, same = rewrite_totals(text, results)

    with open(doc_path, "w", encoding="utf-8") as handle:
        handle.write(text)

    print("✓ %s" % doc_path)
    print("   rows rebuilt: %d   cells left alone (not measured): %d" % (rewritten, unchanged))
    print("   converted: %d   refused: %d   same-format renames: %d" % (ok, refused, same))
    return 0


if __name__ == "__main__":
    sys.exit(main())
