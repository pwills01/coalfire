# source tools/anypoint/uat.sh      (do not execute; sourcing sets variables in your shell)
# Values below are identifiers, not secrets. Get them from Coalfire's Access Management; do not guess.
_dir="$(cd "$(dirname "${BASH_SOURCE[0]:-${(%):-%x}}")" && pwd)"
source "$_dir/_common.sh"
coalfire_anypoint_use uat \
  "7440b457-5b69-4049-a3b9-f660d8f57744" \
  "UAT" \
  "088a58c5bc114f7d9792e242ff7bf837"
unset _dir
