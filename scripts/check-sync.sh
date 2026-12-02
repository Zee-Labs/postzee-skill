#!/bin/bash
# =============================================================
# Postzee Skill — distribution sync check (read-only)
# =============================================================
# A skill release must land in every distribution point at the same version.
# This script compares them and exits non-zero on any drift:
#
#   1. canonical skills/postzee/SKILL.md (frontmatter + inline version markers)
#   2. postzee-claude-plugin: bundled copy byte-identical to the canonical skill,
#      plugin.json version == marketplace.json version
#   3. postzee-openclaw-plugin: bundled skill version, package.json ==
#      openclaw.plugin.json == PLUGIN_VERSION in src/index.ts
#   4. dashboard: POSTZEE_SKILL_VERSION (apps/backend/src/mcp/main.mcp.ts)
#      and HARDCODED_FALLBACK.version (apps/backend/src/api/services/skill.service.ts)
#
# Not checkable from here (manual): the ClawHub upload and the skill uploaded
# in claude.ai settings.
#
# Usage:
#   scripts/check-sync.sh [--dashboard PATH] [--plugin PATH] [--openclaw PATH]
# Defaults are the sibling checkouts next to this repo
# (../dashboard, ../postzee-claude-plugin, ../postzee-openclaw-plugin).
# =============================================================

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PARENT="$(dirname "$REPO_ROOT")"
DASHBOARD="$PARENT/dashboard"
PLUGIN="$PARENT/postzee-claude-plugin"
OPENCLAW="$PARENT/postzee-openclaw-plugin"

while [ $# -gt 0 ]; do
  case "$1" in
    --dashboard) DASHBOARD="${2:?--dashboard needs a path}"; shift 2 ;;
    --plugin)    PLUGIN="${2:?--plugin needs a path}"; shift 2 ;;
    --openclaw)  OPENCLAW="${2:?--openclaw needs a path}"; shift 2 ;;
    -h|--help)   sed -n '2,24p' "$0"; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
done

FAIL=0
pass() { printf '  OK    %s\n' "$*"; }
fail() { printf '  DRIFT %s\n' "$*"; FAIL=1; }
check() { # check <label> <actual> <expected>
  if [ "$2" = "$3" ]; then pass "$1: $2"; else fail "$1: '${2:-<missing>}' (expected '$3')"; fi
}
frontmatter_version() { grep -m1 -E '^version:[[:space:]]*' "$1" 2>/dev/null | sed -E 's/^version:[[:space:]]*//'; }
json_version() { grep -m1 -E '"version"[[:space:]]*:' "$1" 2>/dev/null | sed -E 's/.*"version"[[:space:]]*:[[:space:]]*"([^"]*)".*/\1/'; }

SKILL="$REPO_ROOT/skills/postzee/SKILL.md"
V="$(frontmatter_version "$SKILL")"
if [ -z "$V" ]; then echo "Cannot read version from $SKILL" >&2; exit 2; fi
echo "Canonical skill version: $V"

echo ""
echo "1. Canonical skill ($REPO_ROOT)"
check "prose pin"      "$(grep -oE '\(`[0-9]+\.[0-9]+\.[0-9]+` in this file\)' "$SKILL" | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+')" "$V"
check "installed hint" "$(grep -oE 'installed version \(`[0-9]+\.[0-9]+\.[0-9]+`\)' "$SKILL" | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+')" "$V"
check "JSON sample"    "$(grep -oE '"currentVersion": "[0-9]+\.[0-9]+\.[0-9]+"' "$SKILL" | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+')" "$V"
check "README"         "$(grep -m1 -oE '\*\*Current version:\*\* `[0-9]+\.[0-9]+\.[0-9]+`' "$REPO_ROOT/README.md" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+')" "$V"

echo ""
echo "2. Claude plugin ($PLUGIN)"
BUNDLED="$PLUGIN/plugins/postzee/skills/postzee"
if [ -d "$BUNDLED" ]; then
  if diff -rq "$REPO_ROOT/skills/postzee" "$BUNDLED" >/dev/null; then
    pass "bundled skill byte-identical to canonical"
  else
    fail "bundled skill differs from canonical:"
    diff -rq "$REPO_ROOT/skills/postzee" "$BUNDLED" | sed 's/^/          /'
  fi
  check "plugin.json == marketplace.json" \
    "$(json_version "$PLUGIN/plugins/postzee/.claude-plugin/plugin.json")" \
    "$(grep -A12 '"name": "postzee"' "$PLUGIN/.claude-plugin/marketplace.json" | json_version /dev/stdin)"
else
  fail "not found: $BUNDLED"
fi

echo ""
echo "3. OpenClaw plugin ($OPENCLAW)"
if [ -f "$OPENCLAW/package.json" ]; then
  check "bundled skill version" "$(frontmatter_version "$OPENCLAW/skills/postzee/SKILL.md")" "$V"
  PKG="$(json_version "$OPENCLAW/package.json")"
  echo "  plugin version: $PKG"
  check "openclaw.plugin.json == package.json" "$(json_version "$OPENCLAW/openclaw.plugin.json")" "$PKG"
  check "PLUGIN_VERSION == package.json" \
    "$(grep -m1 -E 'const PLUGIN_VERSION = "' "$OPENCLAW/src/index.ts" | sed -E 's/.*"([^"]*)".*/\1/')" "$PKG"
else
  fail "not found: $OPENCLAW/package.json"
fi

echo ""
echo "4. Dashboard ($DASHBOARD)"
MCP="$DASHBOARD/apps/backend/src/mcp/main.mcp.ts"
SVC="$DASHBOARD/apps/backend/src/api/services/skill.service.ts"
check "main.mcp.ts POSTZEE_SKILL_VERSION" \
  "$(grep -m1 -E "const POSTZEE_SKILL_VERSION = '" "$MCP" 2>/dev/null | sed -E "s/.*'([^']*)'.*/\1/")" "$V"
check "skill.service.ts HARDCODED_FALLBACK.version" \
  "$(grep -A2 'const HARDCODED_FALLBACK' "$SVC" 2>/dev/null | grep -m1 -E "version:" | sed -E "s/.*'([^']*)'.*/\1/")" "$V"

echo ""
echo "Manual (not checkable here): ClawHub upload, claude.ai uploaded skill ZIP."
if [ "$FAIL" -ne 0 ]; then
  echo "RESULT: drift found"
  exit 1
fi
echo "RESULT: all distribution points at $V"
