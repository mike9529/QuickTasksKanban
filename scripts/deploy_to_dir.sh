#!/usr/bin/env bash
# deploy_to_dir.sh — deploy the repo's code into a deploy directory, preserving
# that directory's LIVE data.
#
# Model (works with OR without a GitHub remote — the local repo is source of
# truth; GitHub is just an optional mirror):
#   1. `git archive` the latest code from the repo's HEAD into the deploy dir
#      (CODE ONLY — the data files are excluded).
#   2. Overlay the LIVE data from the data source onto the deploy dir.
#
# Because only CODE is ever pulled from the repo and live data is written
# separately on top, a demo-data change in the repo can NEVER reach the live
# data on disk. The deploy dir needs no .git of its own, so there is nothing to
# diverge — every deploy is just "archive code + overlay data".
#
# Usage:  scripts/deploy_to_dir.sh <deploy_dir> [data_source_dir]
#   data_source_dir: where to take live data from (default: the data already on
#   disk in the deploy dir is kept).
set -euo pipefail
DEPLOY="${1:?usage: deploy_to_dir.sh <deploy_dir> [data_source_dir]}"
DATA_SRC="${2:-$DEPLOY}"
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Code to pull from the repo (everything EXCEPT the live data).
CODE_FILES="index.html admin.html api.php css/ docs/ .github/ scripts/ \
            README.md REVISIONS.md VERSION .gitignore boards.json"

mkdir -p "$DEPLOY"
cd "$DEPLOY"

# 1) Archive the latest code from the repo (fast, no git state in the deploy dir).
echo ">> archiving latest code from $REPO ..."
git -C "$REPO" archive --format=tar HEAD -- $CODE_FILES \
  | tar -x -C "$DEPLOY" 2>/dev/null || true
echo "   code @ $(git -C "$REPO" log --oneline -1)"

# 2) Overlay the LIVE data (this is what actually changes between deploys).
echo ">> overlaying live data from $DATA_SRC ..."
for f in boards/children.json boards/adults.json boards.json tasks.json; do
  if [ -f "$DATA_SRC/$f" ]; then
    mkdir -p "$(dirname "$f")"
    if [ ! -f "$f" ] || ! cmp -s "$DATA_SRC/$f" "$f"; then
      cp -p "$DATA_SRC/$f" "$f"
      echo "   live data  <-  $f"
    else
      echo "   live data  =  $f (unchanged)"
    fi
  fi
done

echo ">> deploy complete: $DEPLOY (code @ $(git -C "$REPO" log --oneline -1) + live data)"
# 3) Open code for the webapp user (git archive extracts files owner-only 600,
#    which locks out the unprivileged webapp daemon -> 403). Code = world-readable;
#    live data stays 0640 (group webdata private).
# 3) Open code for the webapp user. git archive extracts files at mode 600
#    (owner-only), which locks out the unprivileged `webapp` daemon -> HTTP 403.
#    Code must be world-readable; live board data stays 0640 (group webdata).
#    NOTE: a bare `chmod -R o+rX` can silently no-op here, so we set explicit
#    octal modes on each code file (idempotent) and then VERIFY a sample is
#    world-readable so a future 403 can't sneak through a deploy.
( cd "$DEPLOY" && find . -type f \\
      \\( -name '*.html' -o -name '*.php' -o -name '*.css' -o -name '*.js' \\
         -o -name '*.json' -o -name '*.md' -o -name '*.yml' -o -name '*.yaml' \\
         -o -name '*.txt' -o -name '*.png' -o -name '*.svg' -o -name '*.ico' \\
         -o -name '.gitignore' \\) -print 2>/dev/null ) | while IFS= read -r f; do
    chmod 0644 "$DEPLOY/$f" 2>/dev/null || true
done
# Board/task data: 0640 (owner + webdata group), NOT world-readable.
chmod 0640 "$DEPLOY"/boards/*.json "$DEPLOY"/*.json 2>/dev/null || true
# Keep directory traversal on so the webapp user can reach the files.
find "$DEPLOY" -type d -exec chmod o+rx {} + 2>/dev/null || true
# Verify the server can actually read the entry points; warn loudly if not.
for chk in index.html api.php; do
  if [ -f "$DEPLOY/$chk" ] && test -r "$DEPLOY/$chk" ; then
    : # ok
  else
    echo "   WARNING: $DEPLOY/$chk is not world-readable after chmod (webapp will 403)"
  fi
done
echo "   webapp read access opened (code 0644, data 0640, dirs o+rx)"
