#!/usr/bin/env bash
# paxel_upload_all.sh
# Run in Git Bash. Uploads all identified repos to Paxel one by one.
# Paxel discovers Claude Code + Cursor + Codex sessions globally from
# ~/.claude/projects, workspaceStorage, and ~/.codex/sessions --
# running from each repo dir gives it the git context for that project.

set -euo pipefail

UPLOAD_CMD="curl -fsSL https://paxel.ycombinator.com/upload.sh | bash"

# All repos -- Claude Code sessions
CLAUDE_REPOS=(
    "/e/KPMG/files"
    "/e/KPMG/files/owned"
    "/e/KPMG/large_acc"
    "/e/KPMG/AI_demos/AI_Risk"
    "/e/KPMG"
    "/e/KPMG/GTN"
    "/e/KPMG/word_ppt"
    "/e/KPMG/Sythentic_data_generator"
    "/e/pythonProject/agentic/SEC_Compliance"
    "/e/pythonProject/demos/lyzr"
)

# All repos -- Cursor workspaces (agentic)
CURSOR_REPOS=(
    "/e/pythonProject/agentic/AI_ENGINEER_DAY_HACKATHON"
    "/e/pythonProject/agentic/AI_stock_predictor"
    "/e/pythonProject/agentic/alexandria"
    "/e/pythonProject/agentic/company_analyze"
    "/e/pythonProject/agentic/Financia"
    "/e/pythonProject/agentic/hackathon"
    "/e/pythonProject/agentic/MCP/mcp_learn"
    "/e/pythonProject/agentic/SEC_MCP"
    "/e/pythonProject/agentic/SEC_MCP_NEW"
    "/e/pythonProject/Cuadrilla"
    "/e/pythonProject/hackathonxSF"
    "/e/pythonProject/Souptik"
    "/e/pythonProject/SPrih"
    "/e/pythonProject/trading/ohlc"
    "/e/pythonProject/Murthy_nana_website"
    "/c/Users/abhis/chatgpt-clone"
    "/e/web_dev/typescript_learn"
    "/e/KPMG/IP_gov/code_check"
)

run_upload() {
    local repo="$1"
    local label="$2"
    if [ -d "$repo" ]; then
        echo ""
        echo "========================================"
        echo "[$label] $repo"
        echo "========================================"
        (cd "$repo" && eval "$UPLOAD_CMD")
    else
        echo "[SKIP - not found] $repo"
    fi
}

echo "=== Paxel batch upload starting ==="
echo "=== Docker must be running        ==="
echo ""

echo "--- Claude Code repos ---"
for repo in "${CLAUDE_REPOS[@]}"; do
    run_upload "$repo" "claude"
done

echo ""
echo "--- Cursor repos ---"
for repo in "${CURSOR_REPOS[@]}"; do
    run_upload "$repo" "cursor"
done

echo ""
echo "=== All done ==="
echo "Codex sessions are picked up automatically by Paxel from ~/.codex/sessions/"
echo "Run antigravity_stage.sh next to stage Antigravity sessions as Gemini."
