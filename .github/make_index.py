import re
import subprocess
import textwrap
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import quote
from xml.sax.saxutils import quoteattr

USER, REPO, AUTHOR = "sivabenepoivediamo", "reaper-scripts", "sivabenepoivediamo"
INDEX_NAME = "sivabenepoivediamo-scripts"
CATEGORIES = {"rhythmlab.lua": "MIDI", "contrapunctum.lua": "MIDI"}
DEFAULT_CATEGORY = "Scripts"


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def header(text):
    block = re.match(r"\s*--\[\[(.*?)--\]\]", text, re.S)
    h = block.group(1) if block else ""
    desc = re.search(r"^@description\s+(.+)$", h, re.M)
    ver = re.search(r"^@version\s+(\d+)\.(\d+)", h, re.M)
    about = re.search(r"^@about\s*\n(.*)", h, re.S | re.M)
    return (
        h,
        desc.group(1).strip() if desc else None,
        f"{ver.group(1)}.{ver.group(2)}" if ver else "1.0",
        textwrap.dedent(about.group(1)).strip() if about else "",
    )


def rtf(text):
    out = []
    for ch in text:
        if ch in "\\{}":
            out.append("\\" + ch)
        elif ch == "\n":
            out.append("\\par\n")
        elif ord(ch) > 127:
            n = ord(ch)
            out.append(f"\\u{n if n < 32768 else n - 65536}?")
        else:
            out.append(ch)
    return "{\\rtf1\\ansi\\deff0 " + "".join(out) + "}"


packages = {}
for path in sorted(Path(".").glob("*.lua")):
    name = path.name
    h, desc, base, about = header(path.read_text(encoding="utf-8", errors="ignore"))
    if "@noindex" in h:
        continue
    count = git("rev-list", "--count", "HEAD", "--", name)
    sha, date, subject = git("log", "-1", "--format=%H%n%cI%n%s", "--", name).split("\n", 2)
    time = datetime.fromisoformat(date).astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    url = f"https://raw.githubusercontent.com/{USER}/{REPO}/{sha}/{quote(name)}"
    changelog = subject.replace("]]>", "]]]]><![CDATA[>")
    meta = ""
    if about:
        body = rtf(about).replace("]]>", "]]]]><![CDATA[>")
        meta = f"      <metadata><description><![CDATA[{body}]]></description></metadata>\n"
    packages.setdefault(CATEGORIES.get(name, DEFAULT_CATEGORY), []).append(
        f'    <reapack name={quoteattr(name)} type="script" desc={quoteattr(desc or path.stem)}>\n'
        f'{meta}'
        f'      <version name="{base}.{count}" author={quoteattr(AUTHOR)} time="{time}">\n'
        f'        <changelog><![CDATA[{changelog}]]></changelog>\n'
        f'        <source main="main">{url}</source>\n'
        f'      </version>\n'
        f'    </reapack>\n'
    )

out = ['<?xml version="1.0" encoding="utf-8"?>\n', f'<index version="1" name={quoteattr(INDEX_NAME)}>\n']
for category, items in packages.items():
    out.append(f'  <category name={quoteattr(category)}>\n')
    out.extend(items)
    out.append('  </category>\n')
out.append(f'''  <metadata>
    <description><![CDATA[{{\\rtf1\\ansi
ReaScripts for REAPER: small tools that edit MIDI items, envelopes and automation.\\par
}}]]></description>
    <link rel="website" href="https://{USER}.github.io/{REPO}/">Website</link>
    <link rel="website" href="https://github.com/{USER}/{REPO}">GitHub</link>
  </metadata>
</index>
''')
Path("index.xml").write_text("".join(out), encoding="utf-8")
