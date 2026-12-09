#!/bin/bash
# The setup of the chart's Keycloak: what the install bundle's installer does once its Keycloak has started, here in a
# container of Keycloak's pod, through kcadm.sh over the pod's loopback address. It runs at every start of the container
# and every step is repeatable; a step that fails ends the script with an error, and the container starts again.
#
# While the bootstrap administrator can sign in, the script creates the deployment client in the master realm, a service
# account that may view and manage the Corfedo realm and its clients and reads nothing of the master realm, checks that
# client and the imported first account, and removes the administrator. A deployment client that Keycloak's Admin API
# refuses for want of its kc-admin-api client scope has the administrator recreated for the same steps. As the deployment
# client the script then applies the realm migrations that follow the one recorded on the client Corfedo signs in with, in
# the order of the file migrations: each line names a migration and the files merged into the client and into the realm
# (- for none).
#
# When all of that is done the script creates the file CORFEDO_KEYCLOAK_SETUP_COMPLETE, which the container's readiness
# probe looks for, and waits for the pod's end.
set -euo pipefail
# The script is the container's first process, which a signal ends only through a handler.
trap 'exit 0' TERM
die() { printf '%s\n' "$*" >&2; exit 1; }
step() { printf '==> %s\n' "$*"; }
retry() { # ATTEMPTS COMMAND...
    retry_left=$1; shift
    until "$@"; do
        retry_left=$((retry_left - 1))
        [ "$retry_left" -gt 0 ] || return 1
        sleep 3
    done
}
secret() { # NAME
    [ -s "$CORFEDO_KEYCLOAK_SECRETS/$1" ] || die "The secret file $CORFEDO_KEYCLOAK_SECRETS/$1 is empty."
    cat "$CORFEDO_KEYCLOAK_SECRETS/$1"
}
realm=$CORFEDO_KEYCLOAK_REALM
client=$CORFEDO_KEYCLOAK_CLIENT
deployment=$CORFEDO_KEYCLOAK_DEPLOYMENT_CLIENT
port=$CORFEDO_KEYCLOAK_PORT
# kcadm.sh signs in over plain HTTP, which the master realm accepts from the loopback address.
server=http://127.0.0.1:$port
bootstrap_password=$(secret bootstrap-password)
deployment_secret=$(secret deployment-secret)
# No credential is an argument of a process. kcadm.sh reads a user's password from KC_CLI_PASSWORD and a client's secret
# from KC_CLI_CLIENT_SECRET when --password and --secret are absent. A command with --user signs in by itself and keeps
# nothing. A command with --client alone does not sign in, so the deployment client signs in with config credentials,
# which keeps its session, the secret included, in a file only this user reads, on a volume in memory; the client's
# commands name that file, and kcadm.sh signs in again from it when the token has expired.
kcadm() { /opt/keycloak/bin/kcadm.sh "$@"; }
as_bootstrap() {
    KC_CLI_PASSWORD=$bootstrap_password kcadm "$@" --no-config --server "$server" --realm master --user "$CORFEDO_KEYCLOAK_BOOTSTRAP_ADMIN"
}
session=$CORFEDO_KEYCLOAK_SESSION/deployment.config
as_deployment() { kcadm "$@" --config "$session"; }
# The session file lies on a volume of the pod, which a restart of the container keeps, and kcadm.sh rewrites the file in
# place, so a container that ends during a write leaves a file the next sign-in cannot read. The script removes the file
# before the first sign-in and again once the migrations are applied, so it exists only while a setup runs.
rm -f -- "$session"
deployment_signs_in() {
    KC_CLI_CLIENT_SECRET=$deployment_secret kcadm config credentials --config "$session" --server "$server" --realm master \
        --client "$deployment"
}
# Signs in anew, so that the token carries the roles and scopes the client has now, and reads the realm.
deployment_reads_realm() { deployment_signs_in && as_deployment get "realms/$realm" --fields realm >/dev/null; }
# Like deployment_reads_realm, but returns 1 when the client obtains a token that the Admin API answers with 401, which a
# token without the kc-admin-api client scope gets. Any other failure ends the script with kcadm.sh's diagnostics.
deployment_access() {
    local error
    deployment_signs_in || die 'Neither the bootstrap administrator nor the deployment client can sign in to Keycloak.'
    error=$(as_deployment get "realms/$realm" --fields realm 2>&1 >/dev/null) && return 0
    [ "${error##*$'\n'}" != 'HTTP 401 Unauthorized' ] || return 1
    printf '%s\n' "$error" >&2
    die "The deployment client cannot read the realm $realm."
}
# The ID of the one object a query finds, empty when there is none.
id_of() { "$@" --fields id --format csv --noquotes; }
# One request for the realm, which ends after five seconds whether or not Keycloak has answered.
served() {
    timeout 5 bash -c 'exec 3<>"/dev/tcp/127.0.0.1/$1" && printf "GET /realms/%s HTTP/1.0\r\n\r\n" "$2" >&3 \
        && head -n 1 <&3 | grep -q " 200 "' served "$port" "$realm" 2>/dev/null
}
json_string() { # VALUE
    local value=${1//\\/\\\\}
    printf '"%s"' "${value//\"/\\\"}"
}
substitute() { # FILE
    sed -e "s|\${CORFEDO_ORIGIN}|$CORFEDO_ORIGIN|g" -e "s|\${CORFEDO_AUTH_ORIGIN}|$CORFEDO_AUTH_ORIGIN|g" \
        -e "s|\${CORFEDO_HOST}|$CORFEDO_HOST|g" "$1"
}

step 'Waiting for Keycloak'
retry 100 served || die "Keycloak does not serve the realm $realm at $server."

bootstrap_signs_in() { as_bootstrap get realms/master --fields realm >/dev/null 2>&1; }
bootstrap=''
if bootstrap_signs_in; then
    bootstrap=1
elif ! deployment_access; then
    # Keycloak's Admin API accepts only tokens that carry its kc-admin-api client scope, and the deployment client lacks it.
    # The bootstrap administrator, which grants it, is recreated with kc.sh bootstrap-admin while the server is stopped:
    # the keycloak container fails its liveness probe while the file CORFEDO_KEYCLOAK_RECOVERY exists, and its next start
    # removes the file, creates the administrator and starts the server. The administrator signs in with the bootstrap
    # password, which outlives the pod, so a setup that ends before removing it is finished by the next one.
    step 'Restarting Keycloak to recreate the bootstrap administrator: the deployment client has no access to the Admin API'
    : > "$CORFEDO_KEYCLOAK_RECOVERY"
    retry 100 test ! -e "$CORFEDO_KEYCLOAK_RECOVERY" || die 'Keycloak did not restart to recreate the bootstrap administrator.'
    retry 100 served || die "Keycloak does not serve the realm $realm at $server."
    bootstrap_signs_in || die 'The recreated bootstrap administrator cannot sign in to Keycloak.'
    bootstrap=1
fi

if [ -n "$bootstrap" ]; then
    if [ -z "$(id_of as_bootstrap get clients -r master -q "clientId=$deployment")" ]; then
        [ -n "$(id_of as_bootstrap get users -r "$realm" -q exact=true -q "username=$CORFEDO_FIRST_USER_EMAIL")" ] \
            || die 'The first account was not imported.'
        step 'Creating the deployment client'
        # The client's secret is part of the request's body, which kcadm.sh reads from its input.
        printf '{"secret":%s}' "$(json_string "$deployment_secret")" \
            | as_bootstrap create clients -r master -f - -s "clientId=$deployment" -s enabled=true -s publicClient=false \
                -s serviceAccountsEnabled=true -s standardFlowEnabled=false -s directAccessGrantsEnabled=false >/dev/null
    fi
    # Keycloak's Admin API accepts only tokens that carry its kc-admin-api client scope, a default scope of the client.
    deployment_id=$(id_of as_bootstrap get clients -r master -q "clientId=$deployment")
    scope_id=$(as_bootstrap get client-scopes -r master --fields id,name --format csv --noquotes | sed -n 's/,kc-admin-api$//p')
    [ -n "$scope_id" ] || die 'Keycloak has no kc-admin-api client scope.'
    as_bootstrap update "clients/$deployment_id/default-client-scopes/$scope_id" -r master -n
    # A separate step: assignment right after the client's creation can fail once.
    retry 10 as_bootstrap add-roles -r master --uusername "service-account-$deployment" --cclientid "$realm-realm" \
        --rolename view-realm --rolename manage-realm --rolename view-clients --rolename manage-clients \
        || die 'Assigning the deployment client its roles failed.'
    retry 10 deployment_reads_realm || die "The deployment client cannot read the realm $realm."
    ! as_deployment get users -r master --fields id >/dev/null 2>&1 || die 'The deployment client can read master realm users.'
    bootstrap_id=$(id_of as_bootstrap get users -r master -q exact=true -q "username=$CORFEDO_KEYCLOAK_BOOTSTRAP_ADMIN")
    [ -n "$bootstrap_id" ] || die 'The bootstrap administrator was not found.'
    step 'Removing the bootstrap administrator'
    as_bootstrap delete "users/$bootstrap_id" -r master
fi

client_id=$(id_of as_deployment get clients -r "$realm" -q "clientId=$client")
[ -n "$client_id" ] || die "The $client client is missing."
applied=$(as_deployment get "clients/$client_id" -r "$realm" --fields 'attributes(corfedoPackagingMigration)' --format csv --noquotes)
pending=1
if [ -n "$applied" ]; then
    cut -d ' ' -f 1 "$CORFEDO_KEYCLOAK_SETUP/migrations" | grep -qxF "$applied" \
        || die "Keycloak is at migration $applied, which this release does not declare."
    pending=''
fi
while read -r migration client_file realm_file <&3 || [ -n "$migration" ]; do
    if [ -z "$pending" ]; then [ "$migration" != "$applied" ] || pending=1; continue; fi
    step "Applying realm migration $migration"
    if [ "$client_file" != - ]; then
        substitute "$CORFEDO_KEYCLOAK_SETUP/$client_file" | as_deployment update "clients/$client_id" -r "$realm" --merge -f - >/dev/null
    fi
    if [ "$realm_file" != - ]; then
        substitute "$CORFEDO_KEYCLOAK_SETUP/$realm_file" | as_deployment update "realms/$realm" --merge -f - >/dev/null
    fi
    as_deployment update "clients/$client_id" -r "$realm" --merge -s "attributes.corfedoPackagingMigration=$migration" >/dev/null
done 3< "$CORFEDO_KEYCLOAK_SETUP/migrations"
rm -f -- "$session"
step 'Keycloak is set up'
: > "$CORFEDO_KEYCLOAK_SETUP_COMPLETE"
# Waits in the shell, which a signal interrupts at once.
sleep infinity &
wait
