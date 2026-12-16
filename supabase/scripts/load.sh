#!/usr/bin/env bash
# Loads every library file, then every plan file, in that order. Safe to rerun:
# each file changes only what differs. Stops at the first file that fails, so a
# plan never runs against a library that did not load.
#
#   supabase/scripts/load.sh             # local database
#   supabase/scripts/load.sh --remote    # hosted project: asks once for all files
set -euo pipefail
cd "$(dirname "$0")/../.."

files=(supabase/scripts/library/*.sql supabase/scripts/plans/*.sql)
args=("$@")

# The CLI asks before every change to the hosted project. Ask once here instead,
# then answer yes for each file.
if [[ " $* " == *" --remote"* ]]; then
    read -r -p "Load ${#files[@]} files into the hosted project? [y/N] " answer
    [[ "$answer" == [yY] ]] || { echo "Nothing loaded."; exit 1; }
    args+=(--yes)
fi

for f in "${files[@]}"; do
    printf '%-55s ' "$f"
    if ! out=$(npx supabase db query ${args[@]+"${args[@]}"} -f "$f" 2>&1); then
        echo "FAILED"
        echo "$out" | grep -v '^Target:' >&2
        exit 1
    fi
    echo "$out" | tail -n 1
done
