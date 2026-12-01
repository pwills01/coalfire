# source tools/anypoint/dev.sh      (do not execute; sourcing sets variables in your shell)
# Values below are identifiers, not secrets. Get them from Coalfire's Access Management; do not guess.
_dir="$(cd "$(dirname "${BASH_SOURCE[0]:-${(%):-%x}}")" && pwd)"
source "$_dir/_common.sh"
coalfire_anypoint_use dev \
  "7440b457-5b69-4049-a3b9-f660d8f57744" \
  "DEV" \
  "edc6223457cd46c4aa496d95ecd2840b"
unset _dir
