"""Guard public CI artifacts and build diagnostics. Only print a finding's category."""
from pathlib import Path
from zipfile import ZipFile
import re
import sys

patterns = [
    rb"sk-(?:proj-|svcacct-)?[A-Za-z0-9_-]{25,}",
    rb"gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}",
    rb"AKIA[A-Z0-9]{16}|AIza[A-Za-z0-9_-]{32,}",
    rb"-----BEGIN [A-Z ]*PRIVATE KEY-----",
    rb"eyJ[A-Za-z0-9_-]{20,}\.eyJ[A-Za-z0-9_-]{10,}\.",
    rb"(?i:bearer\s+[a-z0-9._\-]{28,})",
    rb"(?i:https?://[^/\s:]+:[^/\s@]+@)",
    rb"(?i:[A-Za-z0-9._%+-]+@(?:gmail|icloud|hotmail|outlook|yahoo)\.com)"
]

def check(blob):
    if any(re.search(test,blob) for test in patterns):
        raise SystemExit("Potential private data found. Output withheld.")

for item in sys.argv[1:]:
    path = Path(item)
    for entry in path.rglob("*") if path.is_dir() else [path]:
        if not entry.is_file():
            continue
        if entry.suffix.lower() == ".ipa":
            with ZipFile(entry) as archive:
                for filename in archive.namelist():
                    if not filename.startswith("Payload/") or ".." in filename.split("/"):
                        raise SystemExit("Unexpected bundle path")
                    if filename.endswith((".mobileprovision",".p12",".p8",".pem",".key",".env")):
                        raise SystemExit("Signing data found. Output withheld.")
                    check(archive.read(filename))
        else:
            check(entry.read_bytes())
print("Content scan passed")
