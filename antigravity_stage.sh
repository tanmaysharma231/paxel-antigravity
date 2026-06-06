#!/usr/bin/env bash
# antigravity_stage.sh
# Stages Antigravity brain artifacts as Gemini-CLI-compatible JSONL sessions
# under ~/.gemini/tmp/ -- exactly where Paxel's Gemini collector already looks.
# After this runs, a single: cd ~ && curl -fsSL https://paxel.ycombinator.com/upload.sh | bash
# will pick them up automatically with no changes to upload.sh.
#
# Run in Git Bash. Requires: bash 4+, jq, find, sed, md5sum.
# Clean up with: rm -rf ~/.gemini/tmp/antigravity_*

set -euo pipefail

AG_DIR="${HOME}/.gemini/antigravity"
CONV_DIR="${AG_DIR}/conversations"
BRAIN_ROOT="${AG_DIR}/brain"
ANNO_DIR="${AG_DIR}/annotations"
KNOWLEDGE_DIR="${AG_DIR}/knowledge"
GEMINI_TMP="${HOME}/.gemini/tmp"

[ -d "$CONV_DIR" ] || { echo "No Antigravity conversations found at $CONV_DIR"; exit 0; }

mkdir -p "$GEMINI_TMP"

# Build lookup: conversation_id -> posix project path
# Source: knowledge/*/metadata.json which links conv IDs to actual file references
declare -A conv_to_cwd
if [ -d "$KNOWLEDGE_DIR" ] && command -v jq &>/dev/null; then
    while IFS= read -r meta_json; do
        local_file_ref=$(jq -r '.references[] | select(.type=="file") | .value' "$meta_json" 2>/dev/null | head -1)
        [ -z "$local_file_ref" ] && continue
        # Convert Windows path (e:\foo\bar\file.py) to Git Bash posix (/e/foo/bar)
        posix_dir=$(echo "$local_file_ref" \
            | sed 's/\\/\//g; s/^\([a-zA-Z]\):/\/\1/' \
            | sed 's/\/[^/]*$//')   # dirname without xargs for portability
        while IFS= read -r conv_id; do
            [ -n "$conv_id" ] && conv_to_cwd["$conv_id"]="$posix_dir"
        done < <(jq -r '.references[] | select(.type=="conversation_id") | .value' "$meta_json" 2>/dev/null)
    done < <(find "$KNOWLEDGE_DIR" -name "metadata.json" 2>/dev/null)
fi

processed=0
skipped=0

for conv_pb in "${CONV_DIR}"/*.pb; do
    [ -f "$conv_pb" ] || continue
    conv_id=$(basename "$conv_pb" .pb)
    brain_dir="${BRAIN_ROOT}/${conv_id}"

    # Skip conversations with no brain artifacts
    artifact_count=$(find "$brain_dir" -maxdepth 1 -name "*.md" ! -name "*.resolved*" 2>/dev/null | wc -l)
    if [ "$artifact_count" -eq 0 ]; then
        skipped=$((skipped + 1))
        continue
    fi

    # Timestamp from annotation pbtxt
    ts="1970-01-01T00:00:00Z"
    anno="${ANNO_DIR}/${conv_id}.pbtxt"
    if [ -f "$anno" ]; then
        secs=$(sed -n 's/.*seconds:\([0-9]*\).*/\1/p' "$anno" | head -1)
        if [ -n "$secs" ]; then
            ts=$(date -u -d "@${secs}" +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null \
                || date -u -r "${secs}" +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null \
                || echo "$ts")
        fi
    fi

    # Project cwd and git remote
    cwd="${conv_to_cwd[$conv_id]:-}"
    git_remote=""
    if [ -n "$cwd" ] && [ -d "$cwd" ]; then
        git_remote=$(git -C "$cwd" remote get-url origin 2>/dev/null || echo "")
    fi

    # Slug and bucket: Paxel expects ~/.gemini/tmp/<slug>/chats/<sessionId>.jsonl
    # and ~/.gemini/tmp/<slug>/.project_root
    if [ -n "$cwd" ]; then
        base=$(basename "$cwd")
        hash=$(printf '%s' "${git_remote:-$cwd}" | md5sum | cut -c1-6)
        slug="antigravity_${base}_${hash}"
    else
        slug="antigravity_${conv_id:0:12}"
    fi

    chats_dir="${GEMINI_TMP}/${slug}/chats"
    mkdir -p "$chats_dir"

    [ -n "$cwd" ] && printf '%s\n' "$cwd" > "${GEMINI_TMP}/${slug}/.project_root"

    out_file="${chats_dir}/${conv_id}.jsonl"

    # Line 1: session metadata with sessionId (required by Paxel's Gemini collector)
    jq -cn \
        --arg sessionId "$conv_id" \
        --arg ts "$ts" \
        --arg cwd "$cwd" \
        --arg git_remote "$git_remote" \
        '{
            sessionId: $sessionId,
            timestamp: $ts,
            cwd: $cwd,
            git_remote: $git_remote,
            _source: "antigravity_brain",
            _note: "Reconstructed from brain artifacts; raw transcripts are client-side encrypted"
        }' > "$out_file"

    # One model turn per brain artifact
    while IFS= read -r md_file; do
        [ -f "$md_file" ] || continue

        artifact_name=$(basename "$md_file" .md)
        artifact_type="ARTIFACT_TYPE_OTHER"
        artifact_summary=""
        artifact_ts="$ts"

        meta_file="${md_file}.metadata.json"
        if [ -f "$meta_file" ] && command -v jq &>/dev/null; then
            artifact_type=$(jq -r '.artifactType // "ARTIFACT_TYPE_OTHER"' "$meta_file" 2>/dev/null)
            artifact_summary=$(jq -r '.summary // ""' "$meta_file" 2>/dev/null)
            raw_ts=$(jq -r '.updatedAt // ""' "$meta_file" 2>/dev/null)
            [ -n "$raw_ts" ] && artifact_ts="$raw_ts"
        fi

        content=$(cat "$md_file")

        jq -cn \
            --arg role "model" \
            --arg ts "$artifact_ts" \
            --arg text "$content" \
            --arg artifact "$artifact_name" \
            --arg type "$artifact_type" \
            --arg summary "$artifact_summary" \
            '{
                role: $role,
                timestamp: $ts,
                parts: [{text: $text}],
                _antigravity: {artifact: $artifact, type: $type, summary: $summary}
            }' >> "$out_file"

    done < <(find "$brain_dir" -maxdepth 1 -name "*.md" ! -name "*.resolved*" 2>/dev/null | sort)

    echo "[staged] ${conv_id:0:8}... -> ${slug} (${artifact_count} artifacts)"
    processed=$((processed + 1))
done

echo ""
echo "Done: ${processed} staged, ${skipped} skipped (no brain artifacts)"
echo ""
echo "Now run:"
echo "  cd ~ && curl -fsSL https://paxel.ycombinator.com/upload.sh | bash"
echo ""
echo "To clean up staged files afterward:"
echo "  rm -rf ~/.gemini/tmp/antigravity_*"
