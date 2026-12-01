#!/usr/bin/env bash
# Prints a NetSuite OAuth 2.0 M2M access token (valid ~1 hour) for use in Postman. No login, no MFA.
# Uses the same signer as the Mule app (src/main/java/com/coalfire/auth/NetSuiteJwt.java).
#
#   NS_CLIENT_ID=<integration client id> NS_CERT_ID=<certificate id> NS_KEY_FILE=~/creds/ns-m2m.key \
#     ./tools/netsuite-token.sh
#
# Optional: NS_HOST (default sandbox 1094088-sb1.suitetalk.api.netsuite.com), NS_ALG (default PS256),
#           NS_SCOPE (default rest_webservices), NS_DRY_RUN=1 (print the signed JWT, don't call NetSuite).
# The private key is read from NS_KEY_FILE and never written anywhere. Token goes to stdout and the clipboard.
set -euo pipefail
export NS_CLIENT_ID='71870770de49580a3c2780a293c533cabc1a04a1c5b23bb4da0d08d4e1c90004'
export NS_CERT_ID='KiOm_yGyPyygOaGbptTUBxisbjcbWqxtgBdLsio4Ymk'
export NS_KEY_FILE="/Users/pwills/Documents/coalfire/creds/ns-m2m.key"

: "${NS_CLIENT_ID:?set NS_CLIENT_ID}" "${NS_CERT_ID:?set NS_CERT_ID}" "${NS_KEY_FILE:?set NS_KEY_FILE}"
HOST="${NS_HOST:-1094088-sb1.suitetalk.api.netsuite.com}"
ALG="${NS_ALG:-PS256}"
SCOPE="${NS_SCOPE:-rest_webservices}"
TOKEN_URL="https://$HOST/services/rest/auth/oauth2/v1/token"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/Main.java" <<'JAVA'
public class Main {
    public static void main(String[] a) throws Exception {
        System.out.print(com.coalfire.auth.NetSuiteJwt.sign(a[0], a[1], a[2], a[3], a[4], a[5]));
    }
}
JAVA
javac -d "$WORK" "$ROOT/src/main/java/com/coalfire/auth/NetSuiteJwt.java" "$WORK/Main.java"

KEY_B64="$(openssl pkcs8 -topk8 -nocrypt -in "$NS_KEY_FILE" -outform DER | base64 | tr -d '\n')"
JWT="$(java -cp "$WORK" Main "$NS_CLIENT_ID" "$NS_CERT_ID" "$TOKEN_URL" "$SCOPE" "$ALG" "$KEY_B64")"

if [ "${NS_DRY_RUN:-}" = "1" ]; then echo "$JWT"; exit 0; fi

RESP="$(curl -sS -X POST "$TOKEN_URL" \
  --data-urlencode "grant_type=client_credentials" \
  --data-urlencode "client_assertion_type=urn:ietf:params:oauth:client-assertion-type:jwt-bearer" \
  --data-urlencode "client_assertion=$JWT")"
TOKEN="$(printf '%s' "$RESP" | python3 -c 'import sys,json; print(json.load(sys.stdin)["access_token"])' 2>/dev/null)" || {
  echo "Token request failed: $RESP" >&2; exit 1; }
printf '%s' "$TOKEN" | pbcopy 2>/dev/null && echo "Token copied to clipboard (valid ~1 hour)." >&2
printf '%s\n' "$TOKEN"
