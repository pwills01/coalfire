#!/usr/bin/env bash
# Read-only sanity check AFTER sourcing an env script. Calls Anypoint (login + list), so run it deliberately.
set -euo pipefail
: "${ANYPOINT_ORG:?source tools/anypoint/<env>.sh first}"
anypoint-cli-v4 account:environment:list
