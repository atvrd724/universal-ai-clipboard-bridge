import os
import re
import time
import shutil
import subprocess
import platform
from pathlib import Path

# === НАСТРОЙКИ / SETTINGS ===
EXTENSIONS = ["*.gd"]  # Например: ["*.gd"], ["*.cs"], ["*.cpp", "*.h"], ["*.py", "*.js"]
IGNORE_DIRS = {".godot", ".git", "Library", "Temp", "Binaries", "Intermediate", "node_modules", "_ai_backup"}
# =============================

SYSTEM = platform.system()

def get_clipboard() -> str:
    try:
        if SYSTEM == "Windows":
            res = subprocess.run(["powershell", "-NoProfile", "-Command", "Get-Clipboard -Raw"], capture_output=True, text=True, encoding="utf-8")
            return res.stdout
        elif SYSTEM == "Darwin":
            res = subprocess.run(["pbpaste"], capture_output=True, text=True, encoding="utf-8")
            return res.stdout
        else:
            for cmd in (["wl-paste"], ["xclip", "-o", "-selection", "clipboard"], ["xsel", "-ob"]):
                try:
                    res = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8")
                    if res.returncode == 0:
                        return res.stdout
                except FileNotFoundError:
                    continue
    except Exception:
        pass
    return ""

def set_clipboard(text: str):
    try:
        if SYSTEM == "Windows":
            subprocess.run(["powershell", "-NoProfile", "-Command", "$input | Set-Clipboard"], input=text, text=True, encoding="utf-8")
        elif SYSTEM == "Darwin":
            subprocess.run(["pbcopy"], input=text, text=True, encoding="utf-8")
        else:
            for cmd in (["wl-copy"], ["xclip", "-i", "-selection", "clipboard"], ["xsel", "-ib"]):
                try:
                    subprocess.run(cmd, input=text, text=True, encoding="utf-8", check=True)
                    break
                except (FileNotFoundError, subprocess.CalledProcessError):
                    continue
    except Exception as e:
        print(f"Clipboard error: {e}")

def beep():
    print("\a", end="", flush=True)

def find_project_files(root: Path):
    found = []
    for ext in EXTENSIONS:
        for p in root.rglob(ext):
            if p.is_file() and not any(part in IGNORE_DIRS for part in p.parts):
                found.append(p)
    return sorted(list(set(found)), key=lambda x: x.name.lower())

def main():
    root = Path(file).resolve().parent
    os.chdir(root)

    files = find_project_files(root)
    script_dir = files[0].parent if files else root

    print(f"Universal AI Bridge READY in: {root} ({SYSTEM})")
    print(f"Watching extensions: {', '.join(EXTENSIONS)}")
    print("Supports: #AI_LIST | #AI_GET: | #AI_PUT:")

    last_clip = ""
    while True:
        time.sleep(0.35)
        clip = get_clipboard()
        if not clip or clip == last_clip:
            continue
        trim = clip.strip()

        if trim.startswith("#AI_LIST"):
            files = find_project_files(root)
            out = f"=== PROJECT FILES ({len(files)}) ===\n" + "\n".join(f.name for f in files)
            last_clip = out
            set_clipboard(out)
            beep()
            print(f"Sent file list ({len(files)} files)")

        elif trim.startswith("#AI_GET:"):
            arg = trim[8:].strip()
            files = find_project_files(root)
            picked = []
            if arg == "ALL":
                picked = files
            else:
                tokens = [t for t in re.split(r"[,;\s]+", arg) if t]
                for f in files:
                    if any(f.name.lower() == t.lower() or t.lower() in f.name.lower() for t in tokens):
                        picked.append(f)

            if picked:
                parts = [f"\n=== {f.name} ===\n{f.read_text(encoding='utf-8')}" for f in picked]
                out = "\n".join(parts)
                last_clip = out
                set_clipboard(out)
                beep()
                print(f"Copied {len(picked)} files to clipboard!")
            else:
                beep()
                print(f"Not found: {arg}")
                last_clip = clip


            elif trim.startswith("#AI_PUT:"):
            last_clip = clip
            parts = re.split(r"\r?\n", trim, maxsplit=1)
            fname = os.path.basename(parts[0][8:].strip())
            code = parts[1] if len(parts) > 1 else ""

            if fname and len(code) > 20:
                existing = next((f for f in find_project_files(root) if f.name.lower() == fname.lower()), None)
                dest = existing if existing else (script_dir / fname)

                if dest.exists():
                    bak_dir = root / "_ai_backup"
                    if not bak_dir.exists():
                        bak_dir.mkdir(parents=True, exist_ok=True)
                        (bak_dir / ".gdignore").write_text("", encoding="utf-8")
                    shutil.copy2(dest, bak_dir / f"{fname}.bak")

                dest.write_text(code, encoding="utf-8")
                beep()
                print(f"SAVED TO PROJECT: {dest}")
            else:
                beep()
                print(f"Bad #AI_PUT payload for: {fname}")
        else:
            last_clip = clip

if name == "main":
    main()
