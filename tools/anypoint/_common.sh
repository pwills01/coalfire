# Shared by dev.sh / uat.sh / prod.sh. Source those, never run them: `source tools/anypoint/dev.sh`
# Sets the Anypoint CLI v4 environment variables for ONE Coalfire environment and wipes anything left over
# from another client (EverDriven etc.) in the same shell. Env vars override the CLI's saved config.json.
# No secret is stored in these files: the client secret is read from the macOS Keychain.
#
# One-time, per environment (prompts for the secret, so it never lands in shell history):
#   security add-generic-password -s coalfire-anypoint-<env> -a client_secret -w
# The credential is a Connected App (client credentials) created in Coalfire's Access Management,
# with only the scopes that environment needs.

coalfire_anypoint_use() {
  local env="$1" org_id="$2" env_name="$3" client_id="$4"

  if [[ "$org_id" == TODO* || "$env_name" == TODO* || "$client_id" == TODO* ]]; then
    echo "Fill the TODO values in tools/anypoint/${env}.sh first (org id, environment name, connected app client id)." >&2
    return 1
  fi

  unset ANYPOINT_USERNAME ANYPOINT_PASSWORD ANYPOINT_CLIENT_ID ANYPOINT_CLIENT_SECRET \
        ANYPOINT_ORG ANYPOINT_ENV ANYPOINT_HOST ANYPOINT_BG

  local secret
  secret="$(security find-generic-password -s "coalfire-anypoint-${env}" -a client_secret -w 2>/dev/null)" || {
    echo "No Keychain item coalfire-anypoint-${env}. Create it with:" >&2
    echo "  security add-generic-password -s coalfire-anypoint-${env} -a client_secret -w" >&2
    return 1
  }

  export COALFIRE_ENV="$env"
  export ANYPOINT_HOST="${COALFIRE_ANYPOINT_HOST:-anypoint.mulesoft.com}"   # US control plane; EU is eu1.anypoint.mulesoft.com
  export ANYPOINT_ORG="$org_id"
  export ANYPOINT_ENV="$env_name"
  export ANYPOINT_CLIENT_ID="$client_id"
  export ANYPOINT_CLIENT_SECRET="$secret"

  # Non-secret values used by the app and by mvn deploy
  export MULE_ENV="$env"

  # Optional: the env's secure.key (encrypts the config secrets) for `mvn deploy -Puat-deploy`. One-time:
  #   security add-generic-password -s coalfire-securekey-<env> -a secure.key -w
  unset COALFIRE_SECURE_KEY
  COALFIRE_SECURE_KEY="$(security find-generic-password -s "coalfire-securekey-${env}" -a secure.key -w 2>/dev/null)" \
    && export COALFIRE_SECURE_KEY || unset COALFIRE_SECURE_KEY
  echo "Anypoint CLI -> Coalfire ${env}: org=${ANYPOINT_ORG} env=${ANYPOINT_ENV} host=${ANYPOINT_HOST} client_id=${ANYPOINT_CLIENT_ID:0:6}... (secret from Keychain, not shown)"
}

coalfire_anypoint_clear() {
  unset ANYPOINT_USERNAME ANYPOINT_PASSWORD ANYPOINT_CLIENT_ID ANYPOINT_CLIENT_SECRET \
        ANYPOINT_ORG ANYPOINT_ENV ANYPOINT_HOST ANYPOINT_BG COALFIRE_ENV MULE_ENV
  echo "Anypoint variables cleared."
}
