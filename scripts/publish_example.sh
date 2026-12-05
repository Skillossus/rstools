#!/usr/bin/env bash
# Publish your Inventory Setups export as the viewer's default example (example/setups.json).
#
#   SETUPS_JSON=/path/to/inventory_setups.json scripts/publish_example.sh [--dry-run] [--no-notes]
#
# Needs python3, git and the GitHub CLI (gh), logged in with write access to the repo: gh auth login.
# The file is validated, minified and committed through the GitHub API, so no local clone is needed.
# Running it again with an unchanged file does nothing. --no-notes removes your setup notes first,
# because everything in the published file is public.
set -euo pipefail

# ---- configure here, or override from the environment ----------------------------------------
SETUPS_JSON="${SETUPS_JSON:-$HOME/inventory_setups.json}"
REPO="${REPO:-Skillossus/rstools}"
BRANCH="${BRANCH:-main}"
DEST="${DEST:-docs/example/setups.json}"
# -----------------------------------------------------------------------------------------------

dry_run=0
strip_notes=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=1 ;;
    --no-notes) strip_notes=1 ;;
    -h|--help) sed -n '2,8p' "$0"; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

need() { command -v "$1" >/dev/null 2>&1 || { echo "$1 is required" >&2; exit 1; }; }
need python3
[ -f "$SETUPS_JSON" ] || { echo "Not found: $SETUPS_JSON (set SETUPS_JSON)" >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mini="$work/setups.json"

STRIP_NOTES=$strip_notes python3 - "$SETUPS_JSON" "$mini" <<'PY'
import json, os, sys
src, dst = sys.argv[1:3]
raw = open(src, "rb").read()
try:
    data = json.loads(raw)
except ValueError as e:
    sys.exit(f"Not valid JSON: {e}")
if isinstance(data, dict):
    data = [data]
if not isinstance(data, list) or not data or not all(isinstance(e, dict) and isinstance(e.get("setup"), dict) for e in data):
    sys.exit("This does not look like an Inventory Setups export (expected a list of {setup, layout} objects).")
with_notes = sum(1 for e in data if e["setup"].get("notes"))
if os.environ.get("STRIP_NOTES") == "1":
    for e in data:
        e["setup"].pop("notes", None)
    with_notes = 0
out = json.dumps(data, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
open(dst, "wb").write(out)
print(f"{len(data)} setups: {len(raw):,} -> {len(out):,} bytes", file=sys.stderr)
if with_notes:
    print(f"Note: {with_notes} setup(s) have notes, which will be public. Use --no-notes to leave them out.", file=sys.stderr)
PY

if [ "$dry_run" = 1 ]; then echo "Dry run: nothing uploaded."; exit 0; fi

need git
need gh
gh auth status >/dev/null 2>&1 || { echo "gh is not logged in. Run: gh auth login" >&2; exit 1; }

local_sha=$(git hash-object "$mini")
remote_sha=$(gh api "repos/$REPO/contents/$DEST?ref=$BRANCH" --jq .sha 2>/dev/null || true)
if [ "$remote_sha" = "$local_sha" ]; then
  echo "$DEST is already up to date."
  exit 0
fi

# The request body goes in a file: the base64 content is bigger than one command-line argument can be.
REMOTE_SHA=$remote_sha BRANCH=$BRANCH python3 - "$mini" "$work/body.json" <<'PY'
import base64, json, os, sys
src, dst = sys.argv[1:3]
body = {
    "message": "Update example setups",
    "branch": os.environ["BRANCH"],
    "content": base64.b64encode(open(src, "rb").read()).decode(),
}
if os.environ.get("REMOTE_SHA"):
    body["sha"] = os.environ["REMOTE_SHA"]
json.dump(body, open(dst, "w"))
PY

commit=$(gh api -X PUT "repos/$REPO/contents/$DEST" --input "$work/body.json" --jq .commit.html_url)
owner=$(printf '%s' "${REPO%%/*}" | tr '[:upper:]' '[:lower:]')
echo "Published: $commit"
echo "Live on Pages in a minute or so: https://$owner.github.io/${REPO##*/}/$DEST"
echo "Also available at: https://raw.githubusercontent.com/$REPO/$BRANCH/$DEST"
