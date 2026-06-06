#!/usr/bin/env bash
# paxel_run_everything.sh
# Run in Git Bash with Docker already running.
#
# How Paxel discovers sessions (no per-repo cd needed):
#   - Claude Code : ~/.claude/projects/          (all sessions, globally)
#   - Codex CLI   : ~/.codex/sessions/           (all sessions, globally)
#   - Cursor      : AppData/Roaming/Cursor/...   (SQLite, globally)
#   - Gemini/AG   : ~/.gemini/tmp/               (what we stage below)
#   Project paths come from session metadata, not from which dir you run from.
#
# So this script does two things:
#   1. Stage Antigravity brain artifacts into ~/.gemini/tmp/ (Python, no installs needed)
#   2. Run upload.sh once from home -- Paxel finds everything from there

set -euo pipefail

bash_major="${BASH_VERSINFO[0]}"
if [ "$bash_major" -lt 4 ]; then
    echo "ERROR: bash 4+ required (have ${BASH_VERSION})"
    exit 1
fi

PYTHON=""
for py in python3 python; do
    command -v "$py" &>/dev/null && { PYTHON="$py"; break; }
done
if [ -z "$PYTHON" ]; then
    echo "ERROR: Python not found. Install from python.org."
    exit 1
fi

echo "Python: $($PYTHON --version 2>&1)"
echo "Docker must be running."
echo ""

# -----------------------------------------------------------------------
# STEP 1: Stage Antigravity sessions into ~/.gemini/tmp/
#         Paxel's Gemini collector picks them up automatically from there.
# -----------------------------------------------------------------------
echo "========================================"
echo "STEP 1: Staging Antigravity sessions"
echo "========================================"

$PYTHON - <<'PYEOF'
import json, os, re, hashlib, pathlib, subprocess, datetime

home       = pathlib.Path.home()
ag_dir     = home / ".gemini" / "antigravity"
conv_dir   = ag_dir / "conversations"
brain_root = ag_dir / "brain"
anno_dir   = ag_dir / "annotations"
know_dir   = ag_dir / "knowledge"
gemini_tmp = home / ".gemini" / "tmp"

if not conv_dir.exists():
    print("No Antigravity conversations found, skipping.")
    raise SystemExit(0)

gemini_tmp.mkdir(parents=True, exist_ok=True)

# Build lookup: conv_id -> posix path, from knowledge metadata file references
conv_to_cwd = {}
if know_dir.exists():
    for meta_json in know_dir.rglob("metadata.json"):
        try:
            data = json.loads(meta_json.read_text(encoding="utf-8"))
        except Exception:
            continue
        refs = data.get("references", [])
        file_ref = next((r["value"] for r in refs if r.get("type") == "file"), None)
        if not file_ref:
            continue
        # Windows path (e:\foo\bar\file.py) -> Git Bash posix (/e/foo/bar)
        p = file_ref.replace("\\", "/")
        p = re.sub(r"^([a-zA-Z]):", lambda m: "/" + m.group(1).lower(), p)
        posix_dir = p.rsplit("/", 1)[0]
        for r in refs:
            if r.get("type") == "conversation_id" and r.get("value"):
                conv_to_cwd[r["value"]] = posix_dir

def parse_ts(anno_path):
    if not anno_path.exists():
        return ""
    m = re.search(r"seconds:(\d+)", anno_path.read_text(encoding="utf-8", errors="ignore"))
    if not m:
        return ""
    return datetime.datetime.utcfromtimestamp(int(m.group(1))).strftime("%Y-%m-%dT%H:%M:%SZ")

def git_remote(cwd):
    try:
        r = subprocess.run(
            ["git", "-C", cwd, "remote", "get-url", "origin"],
            capture_output=True, text=True, timeout=5
        )
        return r.stdout.strip() if r.returncode == 0 else ""
    except Exception:
        return ""

processed = skipped = 0

for conv_pb in sorted(conv_dir.glob("*.pb")):
    conv_id   = conv_pb.stem
    brain_dir = brain_root / conv_id
    artifacts = sorted([
        f for f in (brain_dir.glob("*.md") if brain_dir.exists() else [])
        if ".resolved" not in f.name
    ])
    if not artifacts:
        skipped += 1
        continue

    ts     = parse_ts(anno_dir / f"{conv_id}.pbtxt")
    cwd    = conv_to_cwd.get(conv_id, "")
    remote = git_remote(cwd) if cwd and os.path.isdir(cwd) else ""

    if cwd:
        base = cwd.rstrip("/").rsplit("/", 1)[-1]
        h    = hashlib.md5((remote or cwd).encode()).hexdigest()[:6]
        slug = f"antigravity_{base}_{h}"
    else:
        slug = f"antigravity_{conv_id[:12]}"

    chats_dir = gemini_tmp / slug / "chats"
    chats_dir.mkdir(parents=True, exist_ok=True)
    if cwd:
        (gemini_tmp / slug / ".project_root").write_text(cwd + "\n")

    lines = [json.dumps({
        "sessionId":  conv_id,
        "timestamp":  ts,
        "cwd":        cwd,
        "git_remote": remote,
        "_source":    "antigravity_brain",
        "_note":      "Reconstructed from brain artifacts; raw transcripts are client-side encrypted"
    })]

    for md_file in artifacts:
        meta_path = md_file.parent / (md_file.name + ".metadata.json")
        atype = asummary = ats = ""
        if meta_path.exists():
            try:
                m = json.loads(meta_path.read_text(encoding="utf-8"))
                atype    = m.get("artifactType", "")
                asummary = m.get("summary", "")
                ats      = m.get("updatedAt", "")
            except Exception:
                pass
        lines.append(json.dumps({
            "role":      "model",
            "timestamp": ats or ts,
            "parts":     [{"text": md_file.read_text(encoding="utf-8", errors="replace")}],
            "_antigravity": {"artifact": md_file.stem, "type": atype, "summary": asummary}
        }))

    out = chats_dir / f"session-{conv_id}.jsonl"
    out.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"  [staged] {conv_id[:8]}... -> {slug} ({len(artifacts)} artifacts)")
    processed += 1

print(f"  Done: {processed} staged, {skipped} skipped (no brain artifacts)")
PYEOF

# -----------------------------------------------------------------------
# STEP 2: Single upload.sh run from home
#         Paxel finds ALL sessions automatically from global paths:
#           ~/.claude/projects/    -> all Claude Code sessions
#           ~/.codex/sessions/     -> all Codex sessions
#           Cursor workspaceStorage -> all Cursor sessions (SQLite)
#           ~/.gemini/tmp/         -> Antigravity sessions (staged above)
#         Project paths and git repos come from session metadata, not cwd.
# -----------------------------------------------------------------------
echo ""
echo "========================================"
echo "STEP 2: Upload (Paxel finds everything from home)"
echo "========================================"
(cd ~ && curl -fsSL https://paxel.ycombinator.com/upload.sh | bash)

# -----------------------------------------------------------------------
# Cleanup
# -----------------------------------------------------------------------
echo ""
echo "Cleaning up staged Antigravity files..."
rm -rf "${HOME}/.gemini/tmp"/antigravity_*
echo "All done."
