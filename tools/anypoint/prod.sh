# source tools/anypoint/prod.sh      (do not execute; sourcing sets variables in your shell)
# Values below are identifiers, not secrets. Get them from Coalfire's Access Management; do not guess.
_dir="$(cd "$(dirname "${BASH_SOURCE[0]:-${(%):-%x}}")" && pwd)"
source "$_dir/_common.sh"
coalfire_anypoint_use prod \
  "7440b457-5b69-4049-a3b9-f660d8f57744" \
  "PROD" \
  "33af9c63f8c24111b11b2e9f5aa96682"
unset _dir
