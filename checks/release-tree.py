#!/usr/bin/env python3
"""Reject non-portable or private files before assembling the public release."""
from pathlib import Path
import re
import sys

r = Path(sys.argv[1] if len(sys.argv)>1 else ".").resolve()
p = r/"payload"
for required in ("LICENSE","LICENSES/BSD-3-Clause-Hyprland.txt","THIRD_PARTY_NOTICES.md",
                 "install.sh","docs/install-with-dot.md","payload/config/vesper/hypr/hyprland.lua",
                 "payload/config/quickshell/vesper/shell.qml","payload/bin"):
    if not (r/required).exists():
        raise SystemExit(f"missing release path: {required}")
errors=[]
allowed={".qml",".lua",".js",".py",".sh",".svg",".desktop",".conf",".ini",".md",".txt",".qss",".css",".colors",".json",""}
private={"dock-pins.json","hidden-apps.json","app-folders.json","preferences.conf","displays.tsv",
         "pending.json","wallpaper-path","prism.svg","wallpaper.jpg","frost.jpg","accent-color","accent.lock"}
personal=r"/home/toqvy/|\bRSH-2\.0-5G\b|[A-Za-z]:\\Users\\|BEGIN (?:OPENSSH|RSA|EC) PRIVATE KEY|github_pat_[A-Za-z0-9_]{20,}|gh[pousr]_[A-Za-z0-9]{20,}"
n=0
for f in sorted(p.rglob("*")):
    name=str(f.relative_to(p))
    if f.is_symlink():
        errors.append((name,"symlink"));continue
    if f.is_dir():
        if f.name in {".git",".cache","__pycache__",".codex"}:errors.append((name,"runtime directory"))
        continue
    n+=1
    if not f.is_file() or f.suffix not in allowed or f.name in private or f.name.startswith(".") or ".before" in f.name:
        errors.append((name,"unapproved file type or user-local state"));continue
    raw=f.read_bytes()
    if len(raw)>550_000 or b"\0" in raw or raw[:4]==b"\x7fELF":
        errors.append((name,"binary, oversized or non-text payload"));continue
    try:text=raw.decode("utf-8")
    except UnicodeDecodeError:
        errors.append((name,"not UTF-8"));continue
    if re.search(personal,text):
        errors.append((name,"local identity or credential pattern"))
    if re.search(r'(?:prism\.svg|frost\.jpg|(?:wallpaper|sivro-lock-background)\.jpg|/local/libexec/sivro-screenshot/wl-copy|sivro-hyprglass/[0-9])',text):
        errors.append((name,"reference to excluded resource"))
    if f.suffix==".svg" and f.name not in {"vesper-mark.svg","vesper-mark-dark.svg","application-fallback.svg"}:
        errors.append((name,"SVG not cleared for this release"))
for file,reason in errors: print(f"{file}: {reason}",file=sys.stderr)
if errors: raise SystemExit(1)
print(f"Release audit OK: {n} UTF-8 payload files; no binaries, bundled backgrounds, private profile files or linked resources.")
