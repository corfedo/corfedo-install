#!/bin/bash
# Starts the chart's Keycloak the way the install bundle starts its own. Keycloak and the realm import take their secrets
# from environment variables, so each one is read here from its mounted file, without trailing line breaks, and none is
# part of the pod's definition.
set -eu
secret() { # NAME
    value=$(cat "$CORFEDO_KEYCLOAK_SECRETS/$1")
    [ -n "$value" ] || { printf 'The secret file %s is empty.\n' "$CORFEDO_KEYCLOAK_SECRETS/$1" >&2; exit 1; }
    printf '%s' "$value"
}
KC_DB_PASSWORD=$(secret database-password)
# The temporary administrator of the master realm, which Keycloak creates when it creates that realm, at its first start.
KC_BOOTSTRAP_ADMIN_USERNAME=$CORFEDO_KEYCLOAK_BOOTSTRAP_ADMIN
KC_BOOTSTRAP_ADMIN_PASSWORD=$(secret bootstrap-password)
# The realm import's placeholders for the secret of the client Corfedo signs in with and for the first account's temporary
# password.
CORFEDO_KEYCLOAK_CLIENT_SECRET=$(secret client-secret)
CORFEDO_FIRST_USER_PASSWORD=$(secret first-user-password)
export KC_DB_PASSWORD KC_BOOTSTRAP_ADMIN_USERNAME KC_BOOTSTRAP_ADMIN_PASSWORD CORFEDO_KEYCLOAK_CLIENT_SECRET CORFEDO_FIRST_USER_PASSWORD
# The image is built for PostgreSQL, so the server starts without a build step.
exec /opt/keycloak/bin/kc.sh start --optimized --import-realm
