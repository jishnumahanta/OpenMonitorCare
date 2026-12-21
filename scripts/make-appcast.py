#!/usr/bin/env python3
"""Writes build/appcast.xml, the feed the app's updater reads, and build/release-notes.md for the GitHub release.

    scripts/make-appcast.py --version 0.3.0 --build 300 --signature <EdDSA signature> --length <bytes>

The release notes come from that version's section of CHANGELOG.md, turned into simple HTML for the update prompt.
The feed lists only the newest release: the updater needs nothing else, and the app's feed URL
(releases/latest/download/appcast.xml) always serves the newest one.
"""
import argparse
import datetime
import html
import pathlib
import re
import sys
from email.utils import format_datetime

REPO = "jishnumahanta/OpenMonitorCare"
MIN_MACOS = "13.0"


def changelog_section(version: str) -> str:
    text = pathlib.Path("CHANGELOG.md").read_text(encoding="utf-8")
    match = re.search(rf"^## \[?{re.escape(version)}\]?[^\n]*\n(.*?)(?=^## |\Z)", text, re.S | re.M)
    if not match:
        sys.exit(f"CHANGELOG.md has no section for {version}")
    return match.group(1).strip()


def inline(text: str) -> str:
    text = html.escape(text, quote=False)
    text = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", text)
    text = re.sub(r"`(.+?)`", r"<code>\1</code>", text)
    return re.sub(r"\[(.+?)\]\((https?://[^)\s]+)\)", r'<a href="\2">\1</a>', text)


def markdown_to_html(markdown: str) -> str:
    """Headings (###), bullet lists (- ), paragraphs, bold, code and links: all CHANGELOG.md uses."""
    out, in_list = [], False
    for line in markdown.splitlines():
        stripped = line.strip()
        if stripped.startswith("- "):
            if not in_list:
                out.append("<ul>")
                in_list = True
            out.append(f"<li>{inline(stripped[2:])}</li>")
            continue
        if line.startswith("  ") and in_list and stripped and out[-1].endswith("</li>"):
            out[-1] = out[-1][: -len("</li>")] + " " + inline(stripped) + "</li>"   # wrapped bullet text
            continue
        if in_list:
            out.append("</ul>")
            in_list = False
        if stripped.startswith("### "):
            out.append(f"<h3>{inline(stripped[4:])}</h3>")
        elif stripped:
            out.append(f"<p>{inline(stripped)}</p>")
    if in_list:
        out.append("</ul>")
    return "\n".join(out)


def unwrap(markdown: str) -> str:
    """Joins hard-wrapped lines: GitHub release bodies show every newline as a line break."""
    out, fenced = [], False
    for line in markdown.splitlines():
        if line.startswith("```"):
            fenced = not fenced
            out.append(line)
            continue
        joinable = out and out[-1].strip() and not out[-1].startswith(("#", "```")) and not fenced
        if joinable and line.strip() and not line.lstrip().startswith(("- ", "#", "```")):
            out[-1] = out[-1].rstrip() + " " + line.strip()
        else:
            out.append(line)
    return "\n".join(out) + "\n"


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--signature", required=True)
    parser.add_argument("--length", required=True, type=int)
    parser.add_argument("--output", default="build/appcast.xml")
    parser.add_argument("--notes-output", default="build/release-notes.md")
    args = parser.parse_args()

    section = changelog_section(args.version)
    notes = markdown_to_html(section)
    url = f"https://github.com/{REPO}/releases/download/v{args.version}/OpenMonitorCare.zip"
    date = format_datetime(datetime.datetime.now(datetime.timezone.utc))
    feed = f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>OpenMonitorCare</title>
    <link>https://github.com/{REPO}</link>
    <description>Updates for OpenMonitorCare</description>
    <language>en</language>
    <item>
      <title>Version {args.version}</title>
      <pubDate>{date}</pubDate>
      <sparkle:version>{args.build}</sparkle:version>
      <sparkle:shortVersionString>{args.version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{MIN_MACOS}</sparkle:minimumSystemVersion>
      <sparkle:fullReleaseNotesLink>https://github.com/{REPO}/releases/tag/v{args.version}</sparkle:fullReleaseNotesLink>
      <description><![CDATA[
{notes}
      ]]></description>
      <enclosure url="{url}" length="{args.length}" type="application/octet-stream"
                 sparkle:edSignature="{args.signature}"/>
    </item>
  </channel>
</rss>
"""
    pathlib.Path(args.output).write_text(feed, encoding="utf-8")
    print(f"Wrote {args.output}")

    download = f"https://github.com/{REPO}/releases/download/v{args.version}/OpenMonitorCare.dmg"
    release_notes = f"""{section}

### Install

**[Download OpenMonitorCare.dmg]({download})**, open it and drag OpenMonitorCare onto Applications. Needs a Mac with
Apple silicon and macOS {MIN_MACOS.split('.')[0]} or later.

The app isn't signed with a paid Apple Developer ID, so the first launch needs one approval: on macOS 15 and later,
open System Settings › Privacy & Security and click **Open Anyway**; on macOS 13 and 14, Control-click the app and
choose **Open**. Or install from Terminal, with no approval step:

```bash
curl -fsSL https://raw.githubusercontent.com/{REPO}/main/scripts/install.sh | bash
```

Already installed? OpenMonitorCare offers this update by itself; or choose ⋯ › Check for Updates….
`SHA256SUMS.txt` has the checksums of the DMG and the update zip. `OpenMonitorCare.zip` and `appcast.xml` are for the
in-app updater.
"""
    pathlib.Path(args.notes_output).write_text(unwrap(release_notes), encoding="utf-8")
    print(f"Wrote {args.notes_output}")


if __name__ == "__main__":
    main()
