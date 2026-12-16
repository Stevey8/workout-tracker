#!/usr/bin/env bash
# Loads every library file, then every plan file, in that order. Safe to rerun:
# each file changes only what differs. Stops at the first file that fails, so a
# plan never runs against a library that did not load.
#
#   supabase/scripts/load.sh             # local database
#   supabase/scripts/load.sh --remote    # hosted project
set -euo pipefail
cd "$(dirname "$0")/../.."

for f in supabase/scripts/library/*.sql supabase/scripts/plans/*.sql; do
    printf '%-55s ' "$f"
    if ! out=$(npx supabase db query "$@" -f "$f" 2>&1); then
        echo "FAILED"
        echo "$out" | grep -v '^Target:' >&2
        exit 1
    fi
    echo "$out" | tail -n 1
done
