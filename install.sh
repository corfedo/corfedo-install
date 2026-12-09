#!/bin/sh
# Installs and operates a Corfedo installation with Docker Compose: install (or update an existing installation), update,
# renew-certificates, status, backup, restore, cleanup, recover-sign-in, clear-network-list, uninstall and compose. Each command runs in the installer of the release it
# operates on (see Entry at the end). See docs/operator.md.
set -eu
umask 077

repository=https://github.com/corfedo/corfedo-install
newline='
'
tab=$(printf '\t')

die() { printf 'corfedo: %s\n' "$*" >&2; exit 1; }
say() { printf '%s\n' "$*"; }
step() { printf '==> %s\n' "$*"; }
warn() { printf 'corfedo: warning: %s\n' "$*" >&2; }

usage() {
    cat <<'EOF'
Usage: install.sh [COMMAND] [OPTIONS]

Commands:
  install             Install, or update an existing installation (default)
  update              Update to the latest or the given release
  renew-certificates  Renew the workload certificates and restart the stack
  status              Show the release, services, certificates and storage
  backup              Stop Corfedo, take a recovery set in backups/ and start it again
  restore SET         Restore a recovery set from backups/ into a new data generation
  cleanup             List earlier data generations, directories, releases and recovery sets
  cleanup --remove ITEM
                      Remove one listed item after confirmation
  recover-sign-in     Print a single-use link that repairs sign-in and appoints an administrator
  clear-network-list  Remove the workspace's network list, so it can be used from any network
  uninstall           Remove containers and networks; keeps data, configuration and recovery sets
  compose ARGS...     Run docker compose for the installation

Options (each refused by the commands that do not read it):
  --dir DIR                   Installation directory (default: $HOME/corfedo)
  --version VERSION           install, update: the release (default: latest)
  --bundle PATH               install, update: a release bundle directory or archive instead of a download
  --yes                       install: use the options and defaults without asking; restore, uninstall: do not confirm
  --no-browser                install: do not open the browser

Options of install for a new installation (afterwards .env and generated/tls/ keep these settings):
  --host NAME                 Workspace host name (default: corfedo.localhost)
  --port PORT                 HTTPS port (default: 443)
  --bind ADDRESS              Address to listen on (default: 127.0.0.1 for *.localhost, else 0.0.0.0)
  --tls local|acme|files      Certificates from Caddy's local CA, Let's Encrypt, or files you provide
  --acme-email EMAIL          Contact address for Let's Encrypt
  --certificate FILE --key FILE
                              Certificate chain and key covering the host and auth.{host} (--tls files)
  --ca FILE                   Private CAs Corfedo trusts: the issuer of --certificate, your OIDC provider's
  --identity bundled|own      The bundled account service, or your organization's OIDC provider
  --admin-email EMAIL         First account of the bundled account service
  --admin-name "FIRST LAST"   Its name (default: Corfedo Administrator)
  --storage-gib N             Artifact storage budget in GiB (default: 32)
  --instance NAME             Compose project and volume prefix (default: corfedo)
EOF
}

# --- Arguments ---------------------------------------------------------------------------------------------------------
# An installer runs in one of two roles (see Entry below). The release installer of the release a command operates on reads
# every option; CORFEDO_INSTALLER_RELEASE names that release. Without it, this script is the entry: it reads only the
# installation directory, the release and the bundle, and passes the arguments on unchanged.
release_installer=${CORFEDO_INSTALLER_RELEASE:-}
command=install
case "${1:-}" in
    install|update|renew-certificates|status|backup|restore|cleanup|recover-sign-in|clear-network-list|uninstall|compose|converge)
        command=$1; shift ;;
    help|-h|--help) usage; exit 0 ;;
esac
dir=${CORFEDO_DIR:-"$HOME/corfedo"}
version='' bundle_source='' host='' port='' bind='' tls='' acme_email='' certificate='' key='' ca='' identity=''
admin_email='' admin_name='' storage_gib='' instance='' assume_yes='' no_browser='' restore_set='' remove_item=''
first_install_option='' given_options=''
entry_options() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --dir) dir=${2:?--dir needs a value}; shift ;;
            --version) version=${2:?--version needs a value}; shift ;;
            --bundle) bundle_source=${2:?--bundle needs a value}; shift ;;
            -h|--help) usage; exit 0 ;;
        esac
        shift
    done
}
release_options() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --host|--port|--bind|--tls|--acme-email|--certificate|--key|--ca|--identity|--admin-email|--admin-name|--storage-gib|--instance)
                first_install_option=${first_install_option:-$1} ;;
            --version|--bundle|--remove|--yes|--no-browser) given_options="$given_options $1" ;;
        esac
        case "$1" in
            --dir) dir=${2:?--dir needs a value}; shift ;;
            --version) version=${2:?--version needs a value}; shift ;;
            --bundle) bundle_source=${2:?--bundle needs a value}; shift ;;
            --host) host=${2:?--host needs a value}; shift ;;
            --port) port=${2:?--port needs a value}; shift ;;
            --bind) bind=${2:?--bind needs a value}; shift ;;
            --tls) tls=${2:?--tls needs a value}; shift ;;
            --acme-email) acme_email=${2:?--acme-email needs a value}; shift ;;
            --certificate) certificate=${2:?--certificate needs a value}; shift ;;
            --key) key=${2:?--key needs a value}; shift ;;
            --ca) ca=${2:?--ca needs a value}; shift ;;
            --identity) identity=${2:?--identity needs a value}; shift ;;
            --admin-email) admin_email=${2:?--admin-email needs a value}; shift ;;
            --admin-name) admin_name=${2:?--admin-name needs a value}; shift ;;
            --storage-gib) storage_gib=${2:?--storage-gib needs a value}; shift ;;
            --instance) instance=${2:?--instance needs a value}; shift ;;
            --remove) remove_item=${2:?--remove needs a value}; shift ;;
            --yes) assume_yes=1 ;;
            --no-browser) no_browser=1 ;;
            -h|--help) usage; exit 0 ;;
            -*) die "Unknown option $1; see --help." ;;
            *) [ "$command" = restore ] && [ -z "$restore_set" ] || die "Unexpected argument $1; see --help."
               restore_set=$1 ;;
        esac
        shift
    done
}
if [ "$command" = compose ]; then
    if [ "${1:-}" = --dir ]; then dir=${2:?--dir needs a value}; [ -z "$release_installer" ] || shift 2; fi
elif [ -n "$release_installer" ]; then release_options "$@"
else entry_options "$@"; fi
case "$dir" in /*) ;; *) die 'The installation directory must be an absolute path.' ;; esac
case "$dir" in *"$newline"*|*' '*|*"'"*) die 'The installation directory must not contain spaces, quotes or newlines.' ;; esac
dir=${dir%/}
generated=$dir/generated

# Answers come from the terminal even when the script itself arrives on standard input.
interactive=''
if [ -z "$assume_yes" ] && (: < /dev/tty) 2>/dev/null; then interactive=1; fi
ask() { # VARIABLE QUESTION DEFAULT
    eval "ask_current=\${$1}"
    [ -z "$ask_current" ] || return 0
    ask_answer=$3
    if [ -n "$interactive" ]; then
        printf '%s [%s]: ' "$2" "$3" > /dev/tty
        IFS= read -r ask_answer < /dev/tty || ask_answer=''
        [ -n "$ask_answer" ] || ask_answer=$3
    fi
    eval "$1=\$ask_answer"
}
confirm() { # QUESTION
    [ -n "$interactive" ] || return 1
    printf '%s [y/N]: ' "$1" > /dev/tty
    IFS= read -r confirm_answer < /dev/tty || return 1
    case "$confirm_answer" in y|Y|yes|YES) return 0 ;; *) return 1 ;; esac
}

# --- JSON --------------------------------------------------------------------------------------------------------------
# Prints every scalar of a JSON document as PATH<TAB>VALUE, paths joined with dots and array lengths as PATH.#. It reads
# bundle.json and the JSON output of the platform's and Keycloak's commands; values keep JSON escapes.
json_flat() {
    awk '
    { text = text $0 "\n" }
    END { n = length(text); i = 1; value("") }
    function ws() { while (i <= n && index(" \t\r\n", substr(text, i, 1))) i++ }
    function join(path, key) { return path == "" ? key : path "." key }
    function str(   out, c) {
        i++; out = ""
        while (i <= n) {
            c = substr(text, i, 1)
            if (c == "\"") { i++; return out }
            if (c == "\\") { out = out substr(text, i, 2); i += 2; continue }
            out = out c; i++
        }
        exit 2
    }
    function value(path,   c, key, k, start) {
        ws(); c = substr(text, i, 1)
        if (c == "{") {
            i++; ws()
            if (substr(text, i, 1) == "}") { i++; return }
            while (1) {
                ws(); key = str(); ws(); i++
                value(join(path, key)); ws(); c = substr(text, i, 1); i++
                if (c == "}") return
                if (c != ",") exit 2
            }
        }
        if (c == "[") {
            i++; ws(); k = 0
            if (substr(text, i, 1) == "]") { i++; print join(path, "#") "\t0"; return }
            while (1) {
                value(join(path, k)); k++; ws(); c = substr(text, i, 1); i++
                if (c == "]") { print join(path, "#") "\t" k; return }
                if (c != ",") exit 2
            }
        }
        if (c == "\"") { print path "\t" str(); return }
        start = i
        while (i <= n && !index(",}] \t\r\n", substr(text, i, 1))) i++
        if (i == start) exit 2
        print path "\t" substr(text, start, i - start)
    }'
}
# Prints the value at PATH of flattened JSON on standard input; fails when it is absent.
json_get() { awk -F "$tab" -v path="$1" '$1 == path { print $2; found = 1; exit } END { exit !found }'; }
# Prints the string elements of the array at PATH of flattened JSON on standard input, separated by commas; fails when it is empty.
json_list() {
    awk -F "$tab" -v path="$1" 'index($1, path ".") == 1 && substr($1, length(path) + 2) ~ /^[0-9]+$/ { printf "%s%s", (n++ ? "," : ""), $2 }
        END { exit !n }'
}

# --- Environment file --------------------------------------------------------------------------------------------------
env_get() { # KEY [FILE]
    sed -n "s/^$1=//p" "${2:-$dir/.env}" 2>/dev/null | tail -n 1 | sed "s/^'\(.*\)'\$/\1/"
}
env_has() { grep -q "^$1=" "${2:-$dir/.env}" 2>/dev/null; }
env_set() { # KEY VALUE [FILE]
    env_target=${3:-$dir/.env}
    case "$2" in *"$newline"*|*"'"*) die "Invalid value for $1." ;; esac
    case "$2" in *' '*|*'$'*|*'#'*|*'"'*) env_line="$1='$2'" ;; *) env_line="$1=$2" ;; esac
    { grep -v "^$1=" "$env_target" 2>/dev/null || true; printf '%s\n' "$env_line"; } > "$env_target.next"
    mv "$env_target.next" "$env_target"
}
env_remove() { # KEY
    { grep -v "^$1=" "$dir/.env" || true; } > "$dir/.env.next"
    mv "$dir/.env.next" "$dir/.env"
}

# --- Temporary files and bundles ---------------------------------------------------------------------------------------
temporary=''
remove_temporary() { [ -z "$temporary" ] || rm -rf "$temporary"; }
trap remove_temporary 0
trap 'exit 1' HUP INT TERM
make_temporary() { [ -n "$temporary" ] || temporary=$(mktemp -d "${TMPDIR:-/tmp}/corfedo-install.XXXXXXXX"); }

if command -v sha256sum >/dev/null 2>&1; then digest() { sha256sum "$1" | awk '{print $1}'; }
else digest() { shasum -a 256 "$1" | awk '{print $1}'; }; fi

# Fetches the release bundle into $staged and reads its version.
fetch_bundle() {
    make_temporary
    staged=$temporary/bundle
    if [ -n "$bundle_source" ]; then
        if [ -d "$bundle_source" ]; then cp -R "$bundle_source" "$staged"
        else extract_bundle "$bundle_source"; fi
    else
        if [ -z "$version" ]; then
            resolved=$(curl --connect-timeout 15 --max-time 60 -fsSLI --proto '=https' --proto-redir '=https' -o /dev/null \
                -w '%{url_effective}' "$repository/releases/latest") || die 'No release could be resolved; pass --version.'
            case "$resolved" in "$repository/releases/tag/v"*) version=${resolved#"$repository/releases/tag/v"} ;; *) die 'Could not resolve the latest release.' ;; esac
        fi
        case "$version" in ''|*[!a-zA-Z0-9.-]*) die 'Invalid release version.' ;; esac
        for file in corfedo-bundle.tar.gz corfedo-bundle.tar.gz.sha256; do
            curl --connect-timeout 15 --max-time 300 -fsSL --proto '=https' --proto-redir '=https' \
                "$repository/releases/download/v$version/$file" -o "$temporary/$file" || die "Downloading $file failed."
        done
        read -r expected name < "$temporary/corfedo-bundle.tar.gz.sha256" || die 'Invalid checksum file.'
        [ "$name" = corfedo-bundle.tar.gz ] && [ "${#expected}" -eq 64 ] || die 'Invalid checksum file.'
        [ "$(digest "$temporary/corfedo-bundle.tar.gz")" = "$expected" ] || die 'Bundle checksum mismatch; nothing changed.'
        extract_bundle "$temporary/corfedo-bundle.tar.gz"
    fi
    # The entry reads only the release's installer and version; the release installer checks its own definitions.
    bundle_files='install.sh bundle.json'
    [ -z "$release_installer" ] || bundle_files="$bundle_files compose.yaml Caddyfile release.env keycloak/realm.json identity/bundled.env identity/own.env"
    for file in $bundle_files; do
        [ -f "$staged/$file" ] && [ ! -L "$staged/$file" ] || die "The bundle has no $file."
    done
    bundle_flat=$(json_flat < "$staged/bundle.json") || die 'The bundle has an invalid bundle.json.'
    bundle_version=$(printf '%s\n' "$bundle_flat" | json_get version) || die 'bundle.json has no version.'
    case "$bundle_version" in ''|*[!a-zA-Z0-9.-]*) die 'Invalid bundle version.' ;; esac
    [ -z "$version" ] || [ "$version" = "$bundle_version" ] || die "The bundle is version $bundle_version, not $version."
}
extract_bundle() {
    tar -tzf "$1" > "$temporary/members" || die 'Invalid bundle archive.'
    while IFS= read -r member; do
        case "$member" in /*|..|../*|*/../*|*/..) die 'Unexpected bundle contents.' ;; esac
    done < "$temporary/members"
    tar -tvzf "$1" | awk 'substr($0,1,1) != "-" && substr($0,1,1) != "d" {exit 1}' || die 'Bundle links are not supported.'
    mkdir "$staged"
    tar -xzf "$1" -C "$staged"
}
# Places the staged bundle at releases/<version> without touching other releases.
place_release() {
    mkdir -p "$dir/releases/$bundle_version"
    cp -R "$staged/." "$dir/releases/$bundle_version/"
    # Keycloak and Caddy read the mounted definitions as their own users.
    chmod -R a+rX "$dir/releases/$bundle_version"
}
# Bundle steps as lines: INDEX<TAB>KIND.
bundle_steps() { # FLAT
    printf '%s\n' "$1" | awk -F "$tab" '$1 ~ /^steps\.[0-9]+\.kind$/ { split($1, p, "."); print p[2] "\t" $2 }'
}
step_field() { printf '%s\n' "$1" | json_get "steps.$2.$3"; }

# --- Compose -----------------------------------------------------------------------------------------------------------
active_release=''
compose() { compose_release "$active_release" "$@"; }
compose_release() { # RELEASE ARGS...
    compose_dir=$dir/releases/$1; shift
    [ ! -f "$dir/compose.override.yaml" ] || set -- -f "$dir/compose.override.yaml" "$@"
    trust_digest=''
    [ ! -f "$generated/trust.crt" ] || trust_digest=$(digest "$generated/trust.crt")
    CORFEDO_TRUST_DIGEST=$trust_digest COMPOSE_PROFILES=${compose_profiles:-$(env_get COMPOSE_PROFILES)} docker compose --project-name "corfedo-$(env_get CORFEDO_INSTANCE)" \
        --project-directory "$compose_dir" --env-file "$dir/.env" --env-file "$compose_dir/release.env" -f "$compose_dir/compose.yaml" "$@"
}
# Every profile, for commands on a service of any profile.
compose_all() { (compose_profiles=caddy,keycloak,setup; compose "$@"); }
# Stops (stop) or removes (down) every container of the installation by its Compose project name. It reads no release's
# definitions, so it works for whichever release created the containers and while .env lacks values a release needs.
compose_project() { docker compose --project-name "corfedo-$(env_get CORFEDO_INSTANCE)" "$@"; }
# Runs a command with its diagnostics kept aside; they are printed only when it fails.
quiet() {
    "$@" 2> "$generated/setup/diagnostics.log" && return 0
    quiet_status=$?
    cat "$generated/setup/diagnostics.log" >&2
    return "$quiet_status"
}
psql_run() { compose exec -T postgres psql -U corfedo_migrator -d corfedo -v ON_ERROR_STOP=1 -q "$@"; }
# Runs a platform host command; prints its standard output.
platform_run() { quiet compose run --rm --no-deps -T platform-setup "$@"; }
# Runs a platform host command with a JSON configuration; prints its standard output.
platform_command() { # NAME JSON COMMAND...
    command_file=$1; command_json=$2; shift 2
    printf '%s\n' "$command_json" > "$generated/setup/$command_file.json"
    chmod 644 "$generated/setup/$command_file.json"
    platform_run "$@" --configuration "/setup/$command_file.json"
}
service_health() { # SERVICE
    health_id=$(compose ps -q "$1" 2>/dev/null) || true
    [ -n "$health_id" ] || { printf 'missing'; return; }
    docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$health_id"
}
retry() { # ATTEMPTS COMMAND...
    retry_left=$1; shift
    until "$@"; do
        retry_left=$((retry_left - 1))
        [ "$retry_left" -gt 0 ] || return 1
        sleep 3
    done
}

# --- Prerequisites -----------------------------------------------------------------------------------------------------
# Sets memory to the bytes Docker reports; inside a container (Docker in Docker, LXC) its lower cgroup limit applies.
detect_memory() {
    memory=$(docker info --format '{{.MemTotal}}' 2>/dev/null || printf 0)
    limit=$(cat /sys/fs/cgroup/memory.max 2>/dev/null || true)
    case "$limit" in ''|max|*[!0-9]*) ;; *) [ "$limit" -ge "$memory" ] || memory=$limit ;; esac
}
check_prerequisites() {
    for tool in docker openssl curl tar awk sed grep cut cmp; do command -v "$tool" >/dev/null 2>&1 || die "$tool is required."; done
    case "$(uname -s)" in Linux|Darwin) ;; *) die 'Corfedo installs on Linux, and on macOS for evaluation.' ;; esac
    docker info >/dev/null 2>&1 || die 'Docker is not running or this user cannot use it (add the user to the docker group).'
    docker compose version >/dev/null 2>&1 || die 'Docker Compose v2 (docker compose) is required.'
    detect_memory
    [ "$memory" -ge 7000000000 ] 2>/dev/null \
        || warn "Docker has $((memory / 1048576)) MiB of memory; 8 GiB is recommended (indexing large repositories needs it)."
    cpus=$(docker info --format '{{.NCPU}}' 2>/dev/null || printf 0)
    read -r quota period 2>/dev/null < /sys/fs/cgroup/cpu.max || quota=max
    case "$quota" in max|''|*[!0-9]*) ;; *) quota=$((quota / period)); [ "$quota" -ge "$cpus" ] || cpus=$quota ;; esac
    [ "$cpus" -ge 2 ] 2>/dev/null || warn "Docker has $cpus CPU; 2 or more are recommended."
    mkdir -p "$dir"
    # Images and the databases alone take about 5 GB; a smaller disk fails part way.
    disk=$(df -Pk "$dir" | awk 'NR == 2 { print $4 }')
    [ "$disk" -ge 10485760 ] 2>/dev/null || die "$((disk / 1048576)) GiB are free under $dir; at least 10 GiB are needed, 40 GiB recommended."
    [ "$disk" -ge 41943040 ] || warn "$((disk / 1048576)) GiB are free under $dir; 40 GiB are recommended."
}

# --- Generated material ------------------------------------------------------------------------------------------------
private_key() { openssl ecparam -name prime256v1 -genkey -noout | openssl pkcs8 -topk8 -nocrypt -out "$1"; }
workload_ca() {
    mkdir -p "$generated/workload"; chmod 755 "$generated/workload"
    [ ! -f "$generated/workload/ca.crt" ] || return 0
    make_temporary
    printf '[req]\ndistinguished_name=dn\nprompt=no\n[dn]\nCN=Corfedo workload CA\n[ca]\nbasicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign,cRLSign\nsubjectKeyIdentifier=hash\n' \
        > "$temporary/ca.cnf"
    private_key "$generated/workload/ca.key"
    openssl req -x509 -new -key "$generated/workload/ca.key" -days 3650 -sha256 -config "$temporary/ca.cnf" -extensions ca \
        -out "$generated/workload/ca.crt" 2>/dev/null
    chmod 644 "$generated/workload/ca.crt"
}
# The SPIFFE trust domain of the platform's workload certificate (CORFEDO_Workload__TrustDomain in bundle/compose.yaml).
workload_trust_domain=corfedo.local
# Issues NAME's one-year certificate when it is missing, expires within DAYS days, DAYS is 0, or it lacks the SPIFFE ID URI. A
# certificate with a URI is a workload identity (X.509-SVID) for TLS server and client authentication; without one it serves TLS.
workload_certificate() { # NAME DAYS [URI]
    w=$generated/workload
    if [ -f "$w/$1.crt" ] && [ "$2" -gt 0 ] && openssl x509 -checkend $(($2 * 86400)) -noout -in "$w/$1.crt" >/dev/null \
        && { [ -z "${3:-}" ] || openssl x509 -noout -text -in "$w/$1.crt" | grep -qF "URI:$3"; }; then return 0; fi
    make_temporary
    if [ -n "${3:-}" ]; then usage=serverAuth,clientAuth; names="URI:$3,DNS:$1"; else usage=serverAuth; names="DNS:$1"; fi
    printf 'basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=%s\nsubjectAltName=%s\nsubjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid\n' \
        "$usage" "$names" > "$temporary/$1.ext"
    private_key "$w/$1.key.next"
    openssl req -new -key "$w/$1.key.next" -subj "/CN=$1" 2>/dev/null \
        | openssl x509 -req -CA "$w/ca.crt" -CAkey "$w/ca.key" -set_serial "0x$(openssl rand -hex 16)" -days 365 -sha256 \
            -extfile "$temporary/$1.ext" -out "$w/$1.crt.next" 2>/dev/null
    chmod 644 "$w/$1.key.next" "$w/$1.crt.next"
    mv "$w/$1.key.next" "$w/$1.key"
    mv "$w/$1.crt.next" "$w/$1.crt"
}
certificate_days() { # FILE
    end=$(openssl x509 -enddate -noout -in "$1" | sed 's/^notAfter=//')
    openssl x509 -checkend 0 -noout -in "$1" >/dev/null || { printf 'expired (%s)' "$end"; return; }
    days=0
    while [ "$days" -lt 4000 ] && openssl x509 -checkend $(((days + 30) * 86400)) -noout -in "$1" >/dev/null; do days=$((days + 30)); done
    while openssl x509 -checkend $(((days + 1) * 86400)) -noout -in "$1" >/dev/null; do days=$((days + 1)); done
    printf '%s days (%s)' "$days" "$end"
}
# The files installation-secrets generate writes, in the order the installer adds them: the key before the active-key that
# names it and the key set before its verification set, so that an interrupted run leaves what the next one completes.
installation_secret_files='keys/install-1.key keys/active-key oauth/keys.json oauth/verification.json setup-secret'
# Creates the generated secrets that are missing with the active release's platform image (installation-secrets generate):
# the secret key directory (keys/), the issuer's OAuth key set with its verification set (oauth/) and the setup secret. The
# command keeps what exists, so the existing files go into its container. It creates files that only its own user reads, so
# it writes to a memory-backed directory of the container and the files leave as one archive on standard output; the
# installer adds the ones that are missing, owned by the installing user like everything in generated/ and readable by the
# platform's user, whichever user IDs Docker gives a container, and replaces none. The container has no logging driver, so
# the daemon hands its output to this command only.
installation_secrets() {
    missing=''
    for file in keys/active-key oauth/keys.json oauth/verification.json setup-secret; do [ -f "$generated/$file" ] || missing=1; done
    [ -n "$missing" ] || return 0
    platform_image=$(env_get CORFEDO_PLATFORM_IMAGE "$dir/releases/$active_release/release.env")
    make_temporary
    mkdir -p "$temporary/secrets"
    existing=''; absent=''
    for file in $installation_secret_files; do
        if [ -f "$generated/$file" ]; then existing="$existing $file"; else absent="$absent $file"; fi
    done
    if [ -n "$existing" ]; then tar -C "$generated" -cf "$temporary/existing.tar" $existing; else : > "$temporary/existing.tar"; fi
    docker run --rm -i --network none --log-driver none --tmpfs /secrets --entrypoint sh "$platform_image" -c \
        '{ [ "$1" = none ] || tar -C /secrets -xf -; } &&
         dotnet Corfedo.Host.dll installation-secrets generate --output /secrets >/dev/null && tar -C /secrets -cf - keys oauth setup-secret' \
        sh "${existing:-none}" < "$temporary/existing.tar" > "$temporary/secrets.tar" \
        && tar -C "$temporary/secrets" -xf "$temporary/secrets.tar" \
        || die "Creating the installation secrets with $platform_image failed."
    # The files that were absent are added in their order, each staged under a name of this run and published with a hard
    # link, which fails when the name exists: a file another run added meanwhile is never replaced, and this run stops
    # before it adds a file that belongs with one it did not write.
    for file in $absent; do
        # A kept key directory whose active key is another one has no install-1.key.
        [ -f "$temporary/secrets/$file" ] || continue
        staging="$(dirname "$generated/$file")/.$(basename "$file").$$.next"
        cp "$temporary/secrets/$file" "$staging"
        # The platform reads the mounted files as its own user.
        chmod 644 "$staging"
        if ! ln "$staging" "$generated/$file" 2>/dev/null; then
            rm -f "$staging"
            die "$generated/$file appeared while the installation secrets were created; run the installer again."
        fi
        rm -f "$staging"
    done
}
# Writes what the installer computes for the engine nodes: each node's environment file (generated/engine/<role>.env), which
# Compose adds to the variables bundle/compose.yaml sets, and its configuration directory with its workload certificate, key
# and the workload CA.
engine_configuration() {
    # The search node may hold half of the memory, at least 1 GiB; it places as many artifact bytes as that admits.
    detect_memory
    [ "$memory" -gt 0 ] 2>/dev/null || die 'Docker did not report its memory, so the search node configuration cannot be written.'
    search_memory=$((memory / 2))
    [ "$search_memory" -ge 1073741824 ] 2>/dev/null || search_memory=1073741824
    for role in indexer search; do mkdir -p "$generated/engine/$role"; chmod 755 "$generated/engine/$role"; done
    # The nodes accept the platform IDs of the release's declared Control and Gateway profiles.
    callers_flat=$(quiet compose run --rm --no-deps -T platform-setup describe-engine-callers --trust-domain "$workload_trust_domain" \
        --output /dev/stdout | json_flat)
    control_ids=$(printf '%s\n' "$callers_flat" | json_list control_ids) || die 'The platform image named no Control profiles.'
    gateway_ids=$(printf '%s\n' "$callers_flat" | json_list gateway_ids) || die 'The platform image named no Gateway profiles.'
    printf 'CORFEDO_CONTROL_IDS=%s\n' "$control_ids" > "$generated/engine/indexer.env"
    printf 'CORFEDO_CONTROL_IDS=%s\nCORFEDO_GATEWAY_IDS=%s\nCORFEDO_MAX_MEMORY_BYTES=%s\n' "$control_ids" "$gateway_ids" "$search_memory" \
        > "$generated/engine/search.env"
    for role in indexer search; do
        cp "$generated/workload/ca.crt" "$generated/engine/$role/ca.crt"
        cp "$generated/workload/$role.crt" "$generated/engine/$role/identity.crt"
        cp "$generated/workload/$role.key" "$generated/engine/$role/identity.key"
        chmod 644 "$generated/engine/$role/ca.crt" "$generated/engine/$role/identity.crt" "$generated/engine/$role/identity.key"
    done
}
# Issues the engine nodes' workload certificates, which name each node by its engine ID.
engine_certificates() { # DAYS
    node_prefix=$(env_get CORFEDO_INSTANCE)
    for role in indexer search; do
        workload_certificate "$role" "$1" "spiffe://$workload_trust_domain/engine/$role/$node_prefix-$role"
    done
}
# The platform trusts the workload CA, Caddy's local CA and the private CAs of --ca (generated/tls/ca.crt). Compose
# recreates a running platform when the file's digest changed (compose_release).
trust_file() {
    cat "$generated/workload/ca.crt" > "$generated/trust.crt.next"
    for extra in "$generated/caddy-root.crt" "$generated/tls/ca.crt"; do [ ! -s "$extra" ] || cat "$extra" >> "$generated/trust.crt.next"; done
    chmod 644 "$generated/trust.crt.next"
    mv "$generated/trust.crt.next" "$generated/trust.crt"
}
# Creates missing material and renews workload certificates within 90 days of expiry; repeatable. It needs no release, so
# the answers of a new installation call it before one is placed; converge creates the installation secrets.
generate_material() {
    mkdir -p "$generated" "$generated/keys" "$generated/oauth" "$generated/setup" "$generated/keycloak" "$generated/tls" "$generated/engine"
    chmod 700 "$generated"
    chmod 755 "$generated/keys" "$generated/oauth" "$generated/setup" "$generated/tls"
    workload_ca
    workload_certificate platform 90 "spiffe://$workload_trust_domain/profile/combined"
    engine_certificates 90
    [ -f "$generated/keycloak/client-secret" ] || : > "$generated/keycloak/client-secret"
    [ -f "$generated/keycloak/bootstrap.env" ] || : > "$generated/keycloak/bootstrap.env"
    # Compose reads the engine nodes' environment files with every command; engine_configuration writes their variables.
    for role in indexer search; do [ -f "$generated/engine/$role.env" ] || : > "$generated/engine/$role.env"; done
    chmod 644 "$generated/keycloak/client-secret"
    trust_file
}

# --- Answers -----------------------------------------------------------------------------------------------------------
# The installation's network gets a /24 no other Docker network uses; Caddy has a fixed address in it for the platform's
# trusted proxy.
choose_subnet() {
    ! env_has CORFEDO_SUBNET || return 0
    used=" $(docker network inspect $(docker network ls -q) --format '{{range .IPAM.Config}}{{.Subnet}} {{end}}' 2>/dev/null | tr '\n' ' ') "
    octet=250
    while [ "$octet" -ge 200 ]; do
        case "$used" in *" 172.31.$octet."*) octet=$((octet - 1)) ;; *)
            env_set CORFEDO_SUBNET "172.31.$octet.0/24"
            env_set CORFEDO_PROXY_ADDRESS "172.31.$octet.10"
            return 0 ;;
        esac
    done
    die 'No free network in 172.31.200.0-172.31.250.0 for the installation.'
}
answer_questions() {
    if env_has CORFEDO_HOST; then
        [ -z "$first_install_option" ] || warn "This install continues with the answers in .env; $first_install_option is not applied."
        return 0
    fi
    ask instance 'Installation name' corfedo
    case "$instance" in *[!a-z0-9-]*|-*|'') die 'The installation name uses lowercase letters, digits and hyphens.' ;; esac
    ask host 'Workspace address (host name)' corfedo.localhost
    case "$host" in *[!a-z0-9.-]*|.*|*.|'') die 'Invalid host name.' ;; esac
    case "$host" in localhost|*.localhost) local_host=1 ;; *) local_host='' ;; esac
    if [ -n "$local_host" ]; then tls=${tls:-local}; else ask tls "Certificates: acme (Let's Encrypt) or files" acme; fi
    ask port 'HTTPS port' 443
    case "$port" in *[!0-9]*|'') die 'Invalid port.' ;; esac
    if [ -n "$local_host" ]; then ask bind 'Listen address' 127.0.0.1; else ask bind 'Listen address' 0.0.0.0; fi
    ask identity 'Sign-in: bundled (account service installed with Corfedo) or own (your OIDC provider)' bundled
    case "$identity" in bundled|own) ;; *) die '--identity is bundled or own.' ;; esac
    if [ "$identity" = bundled ]; then
        ask admin_email 'Email of the first account (becomes the Corfedo administrator)' ''
        case "$admin_email" in *@*.*) ;; *) die 'An email address for the first account is required (--admin-email).' ;; esac
        ask admin_name 'Name of the first account' 'Corfedo Administrator'
        case "$admin_email$admin_name" in *'"'*|*'\'*|*"$newline"*) die 'Names and addresses must not contain quotes or backslashes.' ;; esac
    fi
    ask storage_gib 'Artifact storage budget in GiB' 32
    case "$storage_gib" in *[!0-9]*|'') die 'Invalid storage budget.' ;; esac

    mkdir -p "$generated/tls"
    case "$tls" in
        local) caddy_tls=internal ;;
        acme) ask acme_email "Contact email for Let's Encrypt" "$admin_email"
              case "$acme_email" in *@*) caddy_tls=$acme_email ;; *) die "--acme-email is required for Let's Encrypt." ;; esac ;;
        files) [ -f "$certificate" ] && [ -f "$key" ] || die '--tls files needs --certificate and --key.'
               cp "$certificate" "$generated/tls/site.crt"; cp "$key" "$generated/tls/site.key"
               chmod 644 "$generated/tls/site.crt" "$generated/tls/site.key"
               caddy_tls='/certs/site/site.crt /certs/site/site.key' ;;
        *) die '--tls is local, acme or files.' ;;
    esac
    if [ -n "$ca" ]; then
        [ -f "$ca" ] || die "--ca $ca is not a file."
        cp "$ca" "$generated/tls/ca.crt"; chmod 644 "$generated/tls/ca.crt"
    fi
    origin=https://$host auth_origin=https://auth.$host
    [ "$port" = 443 ] || { origin=$origin:$port; auth_origin=$auth_origin:$port; }

    mkdir -p "$dir"; chmod 700 "$dir"
    [ -f "$dir/.env" ] || printf '# Corfedo installation settings; see docs/operator.md.\n' > "$dir/.env"
    env_set CORFEDO_INSTANCE "$instance"
    env_set CORFEDO_HOST "$host"
    env_set CORFEDO_HTTPS_PORT "$port"
    env_set CORFEDO_BIND "$bind"
    env_set CORFEDO_TLS "$caddy_tls"
    env_set CORFEDO_ORIGIN "$origin"
    env_set CORFEDO_AUTH_ORIGIN "$auth_origin"
    env_set CORFEDO_IDENTITY_PROVIDER "$identity"
    env_set CORFEDO_STORAGE_BUDGET_GIB "$storage_gib"
    choose_subnet
    [ "$tls" != acme ] || env_set CORFEDO_HTTP_PUBLISH "$bind:80"
    if [ "$identity" = bundled ]; then
        env_set COMPOSE_PROFILES caddy,keycloak
    else
        env_set COMPOSE_PROFILES caddy
    fi
    generate_material
    if [ "$identity" = bundled ] && [ ! -s "$generated/keycloak/client-secret" ]; then
        openssl rand -hex 32 > "$generated/keycloak/client-secret"
        openssl rand -hex 32 > "$generated/keycloak/deploy-secret"
        admin_first=${admin_name%% *} admin_last=${admin_name#* }
        [ "$admin_last" != "$admin_name" ] || admin_last=''
        # Keycloak's bootstrap administrator and the realm import's first-start values; emptied after verification.
        printf 'KC_BOOTSTRAP_ADMIN_USERNAME=corfedo-bootstrap\nKC_BOOTSTRAP_ADMIN_PASSWORD=%s\nCORFEDO_KEYCLOAK_CLIENT_SECRET=%s\nCORFEDO_FIRST_USER_EMAIL=%s\nCORFEDO_FIRST_USER_FIRST_NAME=%s\nCORFEDO_FIRST_USER_LAST_NAME=%s\nCORFEDO_FIRST_USER_PASSWORD=%s\n' \
            "$(openssl rand -hex 24)" "$(cat "$generated/keycloak/client-secret")" "$admin_email" "$admin_first" "$admin_last" \
            "$(openssl rand -base64 18 | tr -d '/+=')" > "$generated/keycloak/bootstrap.env"
    fi
}

# --- Steps -------------------------------------------------------------------------------------------------------------
database_ready=''
ensure_database() {
    [ -z "$database_ready" ] || return 0
    # A running PostgreSQL whose configuration changed is recreated below; its clients stop first, so that none keeps a
    # closed connection. The start of the stack brings them back.
    database_id=$(compose ps -q postgres 2>/dev/null) || database_id=''
    if [ -n "$database_id" ] && [ "$(docker inspect --format '{{index .Config.Labels "com.docker.compose.config-hash"}}' "$database_id")" \
        != "$(compose config --hash postgres | cut -d ' ' -f 2)" ]; then
        step 'Stopping Corfedo for the new database configuration'
        compose_project stop
    fi
    step 'Starting PostgreSQL'
    compose up -d --wait --wait-timeout 180 postgres
    # psql variables quote values as SQL literals; generated passwords never enter command arguments.
    {
        printf '\\set runtime_password %s\n\\set auth_password %s\n\\set keycloak_password %s\n' "$(env_get POSTGRES_RUNTIME_PASSWORD)" \
            "$(env_get POSTGRES_AUTH_PASSWORD)" "$(env_get KEYCLOAK_DB_PASSWORD)"
        cat <<'SQL'
SELECT format('CREATE ROLE corfedo_runtime LOGIN PASSWORD %L', :'runtime_password')
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'corfedo_runtime')\gexec
SELECT format('CREATE ROLE corfedo_authentication LOGIN PASSWORD %L', :'auth_password')
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'corfedo_authentication')\gexec
REVOKE CREATE ON DATABASE corfedo FROM corfedo_runtime, corfedo_authentication;
SELECT format('CREATE ROLE keycloak LOGIN PASSWORD %L', :'keycloak_password')
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'keycloak')\gexec
SELECT 'CREATE DATABASE keycloak OWNER keycloak'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'keycloak')\gexec
SQL
    } | psql_run >/dev/null
    database_ready=1
}
bundled() { [ "$(env_get CORFEDO_IDENTITY_PROVIDER)" = bundled ]; }

kcadm() { quiet compose exec -T keycloak /opt/keycloak/bin/kcadm.sh "$@" --no-config --server http://localhost:8080 --realm master; }
as_bootstrap() { kcadm "$@" --user corfedo-bootstrap --password "$(env_get KC_BOOTSTRAP_ADMIN_PASSWORD "$generated/keycloak/bootstrap.env")"; }
as_deployment() { kcadm "$@" --client corfedo-deploy --secret "$(cat "$generated/keycloak/deploy-secret")"; }
# The recovery administrator signs in through admin-cli; kcadm.sh reads its password from KC_CLI_PASSWORD.
as_recovery() {
    (
        KC_CLI_PASSWORD=$(cat "$generated/keycloak/recovery-password"); export KC_CLI_PASSWORD
        quiet compose exec -T -e KC_CLI_PASSWORD keycloak /opt/keycloak/bin/kcadm.sh "$@" --no-config --server http://localhost:8080 \
            --realm master --user corfedo-recovery
    )
}
# Keycloak's Admin API accepts only tokens that carry its kc-admin-api client scope; the scope becomes a default scope of
# the deployment client. AS is as_bootstrap or as_recovery.
grant_admin_api_scope() { # AS
    deploy_id=$("$1" get clients -r master -q clientId=corfedo-deploy --fields id | json_flat | json_get 0.id) \
        || die 'The deployment client was not found.'
    scope_id=$("$1" get client-scopes -r master --fields id,name --format csv --noquotes | sed -n 's/,kc-admin-api$//p')
    [ -n "$scope_id" ] || die 'The account service has no kc-admin-api client scope.'
    "$1" update "clients/$deploy_id/default-client-scopes/$scope_id" -r master -n
}
# Returns 0 when the deployment client reads the corfedo realm and 1 when it obtains a token that the Admin API answers
# with 401, which a token without the kc-admin-api scope gets. Any other failure stops with kcadm.sh's diagnostics.
deployment_access() {
    as_deployment get realms/corfedo --fields realm >/dev/null 2>&1 && return 0
    [ "$(tail -n 1 "$generated/setup/diagnostics.log")" != 'HTTP 401 Unauthorized' ] || return 1
    cat "$generated/setup/diagnostics.log" >&2
    die 'The deployment client cannot read the corfedo realm.'
}
# Verifies the deployment client. A client without the kc-admin-api scope gets it through a temporary recovery
# administrator, which kc.sh bootstrap-admin creates while the server is stopped. Its password file
# (generated/keycloak/recovery-password) exists from before its creation until after its removal, so an interrupted run
# is finished by the next one.
ensure_deployment_access() {
    recovery_admin=''
    if [ ! -f "$generated/keycloak/recovery-password" ]; then
        ! deployment_access || return 0
        openssl rand -hex 24 > "$generated/keycloak/recovery-password.next"
        mv "$generated/keycloak/recovery-password.next" "$generated/keycloak/recovery-password"
    elif as_recovery get realms/master --fields realm >/dev/null 2>&1; then
        recovery_admin=1
    elif deployment_access; then
        # An earlier run removed the recovery administrator but stopped before removing its file.
        rm -f "$generated/keycloak/recovery-password"
        return 0
    fi
    step 'Granting the deployment client access to the account service Admin API'
    if [ -z "$recovery_admin" ]; then
        compose stop keycloak
        (
            CORFEDO_RECOVERY_PASSWORD=$(cat "$generated/keycloak/recovery-password"); export CORFEDO_RECOVERY_PASSWORD
            quiet compose run --rm --no-deps -T -e CORFEDO_RECOVERY_PASSWORD keycloak bootstrap-admin user --optimized --no-prompt \
                --username corfedo-recovery --password:env CORFEDO_RECOVERY_PASSWORD >/dev/null
        )
        compose up -d --wait --wait-timeout 300 keycloak
        # bootstrap-admin succeeds without creating a user that exists, so only a sign-in proves the password.
        as_recovery get realms/master --fields realm >/dev/null || die 'The temporary recovery administrator cannot sign in to Keycloak.'
    fi
    grant_admin_api_scope as_recovery
    retry 10 as_deployment get realms/corfedo --fields realm >/dev/null || die 'The deployment client cannot read the corfedo realm.'
    ! as_deployment get users -r master --fields id >/dev/null 2>&1 || die 'The deployment client can read master realm users.'
    recovery_id=$(as_recovery get users -r master -q exact=true -q username=corfedo-recovery --fields id | json_flat | json_get 0.id) \
        || die 'The temporary recovery administrator was not found.'
    step 'Removing the temporary recovery administrator'
    as_recovery delete "users/$recovery_id" -r master
    rm -f "$generated/keycloak/recovery-password"
}
keycloak_ready=''
# Starts Keycloak and verifies the deployment client. On first start it creates the deployment client, checks the imported
# first account, removes the bootstrap administrator and empties the bootstrap file. The first account's temporary password
# moves to generated/keycloak/first-account until a run that completes prints it.
ensure_keycloak() {
    [ -z "$keycloak_ready" ] || return 0
    ensure_database
    step 'Starting the account service'
    compose up -d --wait --wait-timeout 300 keycloak
    if [ -s "$generated/keycloak/bootstrap.env" ] && as_bootstrap get realms/master --fields realm >/dev/null 2>&1; then
        first_email=$(env_get CORFEDO_FIRST_USER_EMAIL "$generated/keycloak/bootstrap.env")
        step 'Creating the deployment client'
        if ! as_bootstrap get clients -r master -q clientId=corfedo-deploy --fields id | grep -q '"id"'; then
            as_bootstrap create clients -r master -s clientId=corfedo-deploy -s enabled=true -s publicClient=false \
                -s serviceAccountsEnabled=true -s standardFlowEnabled=false -s directAccessGrantsEnabled=false \
                -s "secret=$(cat "$generated/keycloak/deploy-secret")" >/dev/null
        fi
        grant_admin_api_scope as_bootstrap
        # A separate step: assignment right after the client's creation can fail once.
        retry 10 as_bootstrap add-roles -r master --uusername service-account-corfedo-deploy --cclientid corfedo-realm \
            --rolename view-realm --rolename manage-realm --rolename view-clients --rolename manage-clients \
            || die 'Assigning the deployment client its roles failed.'
        retry 10 as_deployment get realms/corfedo --fields realm >/dev/null || die 'The deployment client cannot read the corfedo realm.'
        ! as_deployment get users -r master --fields id >/dev/null 2>&1 || die 'The deployment client can read master realm users.'
        as_bootstrap get users -r corfedo -q exact=true -q "username=$first_email" --fields id | grep -q '"id"' \
            || die 'The first account was not imported.'
        bootstrap_id=$(as_bootstrap get users -r master -q exact=true -q username=corfedo-bootstrap --fields id | json_flat | json_get 0.id) \
            || die 'The bootstrap administrator was not found.'
        step 'Removing the bootstrap administrator'
        as_bootstrap delete "users/$bootstrap_id" -r master
    else
        # Keycloak has no bootstrap administrator, or an earlier run removed it but stopped before emptying the file.
        ensure_deployment_access
    fi
    if [ -s "$generated/keycloak/bootstrap.env" ]; then
        printf 'EMAIL=%s\nPASSWORD=%s\n' "$(env_get CORFEDO_FIRST_USER_EMAIL "$generated/keycloak/bootstrap.env")" \
            "$(env_get CORFEDO_FIRST_USER_PASSWORD "$generated/keycloak/bootstrap.env")" > "$generated/keycloak/first-account"
        : > "$generated/keycloak/bootstrap.env"
        compose up -d --wait --wait-timeout 300 --force-recreate keycloak
    fi
    keycloak_ready=1
}
substitute() { # FILE
    sed -e "s|\${CORFEDO_ORIGIN}|$(env_get CORFEDO_ORIGIN)|g" -e "s|\${CORFEDO_AUTH_ORIGIN}|$(env_get CORFEDO_AUTH_ORIGIN)|g" \
        -e "s|\${CORFEDO_HOST}|$(env_get CORFEDO_HOST)|g" "$1"
}
# Applies the release's Keycloak migrations that follow the one recorded on the corfedo-web client.
keycloak_migrations() { # RELEASE FLAT
    migrations=$(bundle_steps "$2" | awk -F "$tab" '$2 == "keycloak.migration" { print $1 }')
    [ -n "$migrations" ] || return 0
    client_flat=$(as_deployment get clients -r corfedo -q clientId=corfedo-web | json_flat)
    client_id=$(printf '%s\n' "$client_flat" | json_get 0.id) || die 'The corfedo-web client is missing.'
    applied=$(printf '%s\n' "$client_flat" | json_get 0.attributes.corfedoPackagingMigration || true)
    pending=1
    if [ -n "$applied" ]; then
        known=''
        for index in $migrations; do [ "$(step_field "$2" "$index" id)" != "$applied" ] || known=1; done
        [ -n "$known" ] || die "The account service is at migration $applied, which this release does not declare."
        pending=''
    fi
    for index in $migrations; do
        migration=$(step_field "$2" "$index" id)
        if [ -z "$pending" ]; then [ "$migration" != "$applied" ] || pending=1; continue; fi
        step "Applying account service migration $migration"
        if migration_file=$(step_field "$2" "$index" client); then
            substitute "$dir/releases/$1/$migration_file" | as_deployment update "clients/$client_id" -r corfedo --merge -f - >/dev/null
        fi
        if migration_file=$(step_field "$2" "$index" realm); then
            substitute "$dir/releases/$1/$migration_file" | as_deployment update realms/corfedo --merge -f - >/dev/null
        fi
        as_deployment update "clients/$client_id" -r corfedo --merge -s "attributes.corfedoPackagingMigration=$migration" >/dev/null
    done
}
# Applies the release's declared steps in order; each is repeatable.
run_steps() { # RELEASE
    steps_flat=$(json_flat < "$dir/releases/$1/bundle.json")
    for index in $(bundle_steps "$steps_flat" | cut -f1); do
        kind=$(step_field "$steps_flat" "$index" kind)
        key_name=$(step_field "$steps_flat" "$index" key || true)
        case "$kind" in
            env.add) env_has "$key_name" || env_set "$key_name" "$(step_field "$steps_flat" "$index" value)" ;;
            env.generate) env_has "$key_name" || env_set "$key_name" "$(openssl rand -hex 24)" ;;
            env.rename)
                from=$(step_field "$steps_flat" "$index" from); to=$(step_field "$steps_flat" "$index" to)
                if env_has "$from"; then env_has "$to" || env_set "$to" "$(env_get "$from")"; env_remove "$from"; fi ;;
            env.remove) ! env_has "$key_name" || env_remove "$key_name" ;;
            platform.migrate)
                ensure_database
                step 'Migrating the database'
                quiet compose run --rm --no-deps -T platform-setup migrate >/dev/null ;;
            keycloak.migration) ;;
            *) die "Unknown step kind $kind in bundle.json." ;;
        esac
    done
    if bundled; then ensure_keycloak; keycloak_migrations "$1" "$steps_flat"; fi
}

# --- Platform configuration --------------------------------------------------------------------------------------------
configure_platform() {
    ensure_database
    step 'Configuring artifact storage and engine nodes'
    # The first configuration generates the storage identity and writes the volume's marker as the platform's user.
    compose run --rm --no-deps -T --user 0 --entrypoint chmod platform-setup 0777 /storage
    gib=1073741824
    platform_command storage "{\"Storage\":{\"Driver\":\"Disk\",\"Disk\":{\"Root\":\"/storage\"}},\"Artifacts\":{\"MaximumBuildBytes\":$(env_get CORFEDO_MAXIMUM_BUILD_BYTES)},\"Volume\":\"Shared\",\"BudgetBytes\":$(($(env_get CORFEDO_STORAGE_BUDGET_GIB) * gib)),\"HeadroomBytes\":$(($(env_get CORFEDO_STORAGE_HEADROOM_GIB) * gib))}" \
        artifact-storage configure
    # Nodes are admitted when they first register with their workload certificates.
    engine_configuration
}
caddy_root() {
    compose exec -T caddy cat /data/caddy/pki/authorities/local/root.crt > "$generated/caddy-root.crt.next" 2>/dev/null \
        && [ -s "$generated/caddy-root.crt.next" ]
}
# On a new installation Caddy starts first, so that the platform trusts its local CA from the platform's first start.
start_stack() {
    if [ "$(env_get CORFEDO_TLS)" = internal ] && [ ! -s "$generated/caddy-root.crt" ]; then
        step 'Creating the local certificate authority'
        compose up -d --no-deps caddy
        retry 20 caddy_root || die 'Caddy did not create its local CA.'
        chmod 644 "$generated/caddy-root.crt.next"
        mv "$generated/caddy-root.crt.next" "$generated/caddy-root.crt"
        trust_file
    fi
    step 'Starting Corfedo'
    # Containers of a profile removed from COMPOSE_PROFILES stop and are removed; their volumes stay.
    for service in caddy keycloak; do
        case ",$(env_get COMPOSE_PROFILES)," in *",$service,"*) continue ;; esac
        [ -z "$(compose_all ps -a -q "$service" 2>/dev/null)" ] || compose_all rm --stop --force "$service"
    done
    compose up -d --wait --wait-timeout 600 --remove-orphans
    # Caddy reads certificate files only when it loads its configuration, and a running container keeps the files it
    # loaded. A forced reload reads the files under generated/tls again; a key that does not match its certificate is
    # rejected and Caddy keeps serving the previous pair.
    case "$(env_get CORFEDO_TLS)" in /certs/*)
        [ -z "$(compose ps -q caddy 2>/dev/null)" ] || quiet compose exec -T caddy caddy reload --force --config /etc/caddy/Caddyfile --adapter caddyfile \
            || die 'Caddy rejected the certificate files in generated/tls; it keeps serving the previous certificate.' ;;
    esac
}
# Readiness: a healthy platform and engine nodes (engine nodes are healthy only while registered with valid certificates),
# the workspace address through Caddy, and issuer discovery and the Corfedo client of the bundled realm.
check_readiness() {
    step 'Checking readiness'
    for service in platform indexer search; do
        [ "$(service_health "$service")" = healthy ] || { warn "$service is $(service_health "$service")."; return 1; }
    done
    if env_get COMPOSE_PROFILES | grep -q caddy; then
        address=$(env_get CORFEDO_BIND); [ "$address" != 0.0.0.0 ] || address=127.0.0.1
        set -- --silent --show-error --max-time 10 --resolve "$(env_get CORFEDO_HOST):$(env_get CORFEDO_HTTPS_PORT):$address" \
            --resolve "auth.$(env_get CORFEDO_HOST):$(env_get CORFEDO_HTTPS_PORT):$address" -o /dev/null -w '%{http_code}'
        # Caddy's certificate comes from its local CA, from the files' CA when it is private, or from a public CA.
        case "$(env_get CORFEDO_TLS)" in
            internal) set -- "$@" --cacert "$generated/caddy-root.crt" ;;
            /certs/*) [ ! -s "$generated/tls/ca.crt" ] || set -- "$@" --cacert "$generated/tls/ca.crt" ;;
        esac
        code=$(curl "$@" "$(env_get CORFEDO_ORIGIN)/setup") || code=000
        case "$code" in 2*|3*) ;; *) warn "The workspace address answered $code."; return 1 ;; esac
        if bundled; then
            code=$(curl "$@" "$(env_get CORFEDO_AUTH_ORIGIN)/realms/corfedo/.well-known/openid-configuration") || code=000
            [ "$code" = 200 ] || { warn "Issuer discovery of the account service answered $code."; return 1; }
        fi
    fi
    if bundled; then
        as_deployment get clients -r corfedo -q clientId=corfedo-web --fields clientId | grep -q corfedo-web \
            || { warn 'The account service has no corfedo-web client.'; return 1; }
    fi
}
# Brings the active release to its declared state: the installation secrets, steps, platform configuration, start and
# readiness.
converge() {
    installation_secrets
    run_steps "$active_release"
    configure_platform
    start_stack
    retry 20 check_readiness || die 'Corfedo did not become ready; see install.sh status and install.sh compose logs.'
}

# --- Recovery sets -----------------------------------------------------------------------------------------------------
volume_name() { printf 'corfedo-%s-%s-%s' "$(env_get CORFEDO_INSTANCE "${3:-$dir/.env}")" "$1" "$2"; }
# Prints the data volumes that RELEASE's bundle.json lists (recoveryVolumes), one per line.
recovery_volumes() { # RELEASE
    json_flat < "$dir/releases/$1/bundle.json" | awk -F "$tab" '$1 ~ /^recoveryVolumes\.[0-9]+$/ { print $2; n++ } END { exit !n }' \
        || die "bundle.json of Corfedo $1 lists no recoveryVolumes."
}
# Takes a recovery set while every service is stopped: the installation directory and the data volumes the active
# release lists. In an update the active release is the installed one, so a target that drops a volume still takes it.
# The set is written under <name>.partial and renamed when every archive is complete, so restore never reads a set that
# an interrupted or failed run left behind; cleanup lists that directory for removal. Returns 1 when an archive fails.
take_recovery_set() { # LABEL
    set_name=$(date -u +%Y%m%dT%H%M%SZ)-$1
    set_dir=$dir/backups/$set_name
    generation=$(env_get CORFEDO_DATA_GENERATION)
    image=$(env_get CORFEDO_POSTGRES_IMAGE "$dir/releases/$active_release/release.env")
    volumes=$(recovery_volumes "$active_release")
    for volume in $volumes; do
        case "$volume" in *[!a-z0-9-]*|'') die "Invalid recovery volume $volume in bundle.json." ;; esac
    done
    mkdir -p "$set_dir.partial" || return 1
    step "Taking recovery set backups/$set_name"
    set -- .env VERSION releases generated
    [ ! -f "$dir/compose.override.yaml" ] || set -- "$@" compose.override.yaml
    tar -C "$dir" -czf "$set_dir.partial/installation.tar.gz" "$@" || return 1
    for volume in $volumes; do
        name=$(volume_name "$volume" "$generation")
        docker volume inspect "$name" >/dev/null 2>&1 || continue
        docker run --rm -v "$name:/volume:ro" --entrypoint tar "$image" -C /volume -czf - . > "$set_dir.partial/$volume.tar.gz" || return 1
    done
    mv "$set_dir.partial" "$set_dir" || return 1
}
# Restores a recovery set into a new installation directory and data generation; the current directory is renamed aside.
restore_recovery_set() { # SET
    set_dir=$1
    case "$set_dir" in *.partial|*.partial/) die "$set_dir is an incomplete recovery set; remove it with cleanup." ;; esac
    [ -f "$set_dir/installation.tar.gz" ] || die "$set_dir is not a recovery set."
    stamp=$(date -u +%Y%m%dT%H%M%SZ)
    step "Restoring $(basename "$set_dir")"
    quiet compose_project down
    target=$dir.restoring-$stamp
    mkdir "$target"; chmod 700 "$target"
    # Modes are kept: containers read the generated material as their own users.
    tar -C "$target" -xpzf "$set_dir/installation.tar.gz"
    instance_name=$(env_get CORFEDO_INSTANCE "$target/.env")
    # The new data generation is the first after the current one in which the installation has no volume at all, so that
    # neither restored nor newly created volumes reuse data.
    existing=$(docker volume ls --format '{{.Name}}' | grep "^corfedo-$instance_name-[a-z]*-[0-9]*\$" || true)
    generation=$(($(env_get CORFEDO_DATA_GENERATION) + 1))
    while printf '%s\n' "$existing" | grep -q -- "-$generation\$"; do generation=$((generation + 1)); done
    env_set CORFEDO_DATA_GENERATION "$generation" "$target/.env"
    image=$(env_get CORFEDO_POSTGRES_IMAGE "$target/releases/$(cat "$target/VERSION")/release.env")
    # Every volume archive in the set is restored, whichever release took it.
    for archive in "$set_dir"/*.tar.gz; do
        volume=$(basename "$archive" .tar.gz)
        [ "$volume" != installation ] || continue
        case "$volume" in *[!a-z0-9-]*|'') die "Unexpected file $archive in the recovery set." ;; esac
        name=$(volume_name "$volume" "$generation" "$target/.env")
        docker volume create --label "com.docker.compose.project=corfedo-$instance_name" --label "com.docker.compose.volume=$volume" "$name" >/dev/null
        docker run --rm -i -v "$name:/volume" --entrypoint tar "$image" -C /volume -xzf - < "$archive"
    done
    mv "$dir/backups" "$target/backups"
    mv "$dir" "$dir.previous-$stamp"
    mv "$target" "$dir"
    say "The replaced installation directory is $dir.previous-$stamp; its data generation stays until cleanup."
    active_release=$(cat "$dir/VERSION")
    keep_installer
    # The restored release's installer, which the set contains, brings that release to its declared state.
    run_release_installer "$active_release" "$dir/releases/$active_release/install.sh" converge --dir "$dir" \
        || die "Corfedo $active_release did not become ready after the restore."
}

# --- Commands ----------------------------------------------------------------------------------------------------------
print_summary() {
    say ''
    say "Corfedo $(cat "$dir/VERSION") is running at $(env_get CORFEDO_ORIGIN)/"
    say ''
    say "Open $(env_get CORFEDO_ORIGIN)/setup and enter the setup secret:"
    say "  $(cat "$generated/setup-secret")"
    if [ -s "$generated/keycloak/first-account" ]; then
        say ''
        say "Sign in with the first account of the account service: $(env_get EMAIL "$generated/keycloak/first-account")"
        say "  temporary password: $(env_get PASSWORD "$generated/keycloak/first-account") (you choose a new one at first sign-in; it is not shown again)"
        : > "$generated/keycloak/first-account"
    fi
    if [ -s "$generated/caddy-root.crt" ]; then
        say ''
        say "Browsers and clients on this machine trust the address once they trust Caddy's local CA:"
        say "  $generated/caddy-root.crt"
        case "$(uname -s)" in
            Darwin) say "  sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain $generated/caddy-root.crt" ;;
            Linux) say "  sudo cp $generated/caddy-root.crt /usr/local/share/ca-certificates/corfedo-local.crt && sudo update-ca-certificates" ;;
        esac
        say '  Firefox keeps its own certificate store; import the file there too.'
    fi
    say ''
    say "Operate the installation with: sh $dir/install.sh status --dir $dir (also update, renew-certificates, cleanup)"
    if [ -n "$interactive" ] && [ -z "$no_browser" ]; then
        if [ "$(uname -s)" = Darwin ]; then open "$(env_get CORFEDO_ORIGIN)/setup" 2>/dev/null || true
        elif [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && command -v xdg-open >/dev/null 2>&1; then
            xdg-open "$(env_get CORFEDO_ORIGIN)/setup" >/dev/null 2>&1 || true
        fi
    fi
}
# Runs SCRIPT as the installer of RELEASE.
run_release_installer() { # RELEASE SCRIPT ARGS...
    installer_release=$1 installer_script=$2; shift 2
    [ -f "$installer_script" ] || die "Release $installer_release has no installer at $installer_script."
    CORFEDO_INSTALLER_RELEASE=$installer_release sh "$installer_script" "$@"
}
# The bundle of install and update must be the release this installer belongs to.
require_bundle_release() {
    [ "$bundle_version" = "$release_installer" ] || die "This is the installer of Corfedo $release_installer, not of $bundle_version."
}
# The installation keeps the installer of its active release for later commands.
# Replaced by rename: the running installer may be this file, and sh reads its script while it runs.
keep_installer() {
    cp "$dir/releases/$active_release/install.sh" "$dir/install.sh.next"
    mv "$dir/install.sh.next" "$dir/install.sh"
}
ensure_images() { # RELEASE
    # The release's images; Compose cannot interpolate the release before its configuration steps ran.
    for image in $(sed -n 's/^CORFEDO_[A-Z_]*_IMAGE=//p' "$dir/releases/$1/release.env" | sort -u); do
        docker image inspect "$image" >/dev/null 2>&1 || docker pull "$image" >/dev/null || die "Pulling $image failed."
    done
}

install() {
    check_prerequisites
    if [ -f "$dir/VERSION" ]; then update; return; fi
    fetch_bundle
    require_bundle_release
    say "Installing Corfedo $bundle_version in $dir"
    answer_questions
    place_release
    active_release=$bundle_version
    generate_material
    ensure_images "$active_release"
    converge
    printf '%s\n' "$active_release" > "$dir/VERSION"
    keep_installer
    print_summary
}

update() {
    [ -f "$dir/VERSION" ] || die "$dir has no Corfedo installation."
    check_prerequisites
    active_release=$(cat "$dir/VERSION")
    fetch_bundle
    require_bundle_release
    if [ -f "$dir/UPDATING" ]; then
        previous=$(env_get PREVIOUS "$dir/UPDATING")
        pending=$(env_get TARGET "$dir/UPDATING")
        set_name=$(env_get RECOVERY_SET "$dir/UPDATING")
        recovery=$dir/backups/$set_name
        [ "$bundle_version" = "$pending" ] \
            || die "The update of Corfedo $previous to $pending did not finish; run update --version $pending to continue it."
        [ -f "$recovery/installation.tar.gz" ] || die "The recovery set backups/$set_name of the unfinished update is missing."
        step "Continuing the update of Corfedo $previous to $pending"
        place_release
        ensure_images "$bundle_version"
        step 'Stopping services'
        compose_project stop
        apply_update
        return
    fi
    if [ "$bundle_version" = "$active_release" ]; then
        step "Corfedo $active_release is installed; applying its configuration again"
        place_release
        generate_material
        converge
        return
    fi
    supported=$(printf '%s\n' "$bundle_flat" | awk -F "$tab" \
        '$1 ~ /^supportedStartingVersions\.[0-9]+$/ { list = list (n++ ? ", " : "") $2 } END { print list }')
    case ", $supported, " in
        *", $active_release, "*) ;;
        ', , ') die "Corfedo $bundle_version updates from no earlier release, not from $active_release; nothing changed." ;;
        *) die "Corfedo $bundle_version updates from $supported, not from $active_release; update to one of these first with --version. Nothing changed." ;;
    esac
    previous=$active_release
    step "Updating Corfedo $previous to $bundle_version"
    place_release
    ensure_images "$bundle_version"
    step 'Stopping services'
    compose_project stop
    take_recovery_set "$previous-to-$bundle_version"
    recovery=$set_dir
    # A rerun of an interrupted update continues it from this record and rolls back to the same recovery set. The set is
    # taken before the record exists, so a restored installation has none.
    printf 'PREVIOUS=%s\nTARGET=%s\nRECOVERY_SET=%s\n' "$previous" "$bundle_version" "$set_name" > "$dir/UPDATING.next"
    mv "$dir/UPDATING.next" "$dir/UPDATING"
    apply_update
}
# Activates the bundle's release and brings it to its declared state; when that fails, restores $recovery and Corfedo
# $previous with its installer.
apply_update() {
    set +e
    (
        set -e
        active_release=$bundle_version
        printf '%s\n' "$active_release" > "$dir/VERSION"
        generate_material
        converge
    )
    status=$?
    set -e
    active_release=$bundle_version
    if [ "$status" -ne 0 ]; then
        warn "The update failed; restoring the recovery set $recovery and Corfedo $previous."
        restore_recovery_set "$recovery"
        die "The update to $bundle_version failed and Corfedo $previous was restored."
    fi
    keep_installer
    rm -f "$dir/UPDATING"
    say "Corfedo is updated to $bundle_version. The recovery set is $recovery."
}

# Brings the active release to its declared state: restore and the rollback of a failed update run it in the restored
# release's installer. It checks no prerequisites and places no files, so it never replaces the script it runs from.
converge_installed() {
    active_release=$(cat "$dir/VERSION")
    generate_material
    converge
}

# Takes a recovery set of the running installation: every service stops while the archives are written and starts again
# afterwards, also when an archive fails. An unfinished update keeps its own recovery set and is finished first.
backup() {
    [ ! -f "$dir/UPDATING" ] \
        || die "The update of Corfedo $(env_get PREVIOUS "$dir/UPDATING") to $(env_get TARGET "$dir/UPDATING") did not finish; run update --version $(env_get TARGET "$dir/UPDATING") to finish it first."
    active_release=$(cat "$dir/VERSION")
    recovery_volumes "$active_release" >/dev/null
    step 'Stopping services'
    compose_project stop
    taken=1
    take_recovery_set backup || taken=''
    step 'Starting Corfedo'
    compose up -d --wait --wait-timeout 600
    [ -n "$taken" ] || die "The recovery set backups/$set_name could not be written; Corfedo is running again. Remove it with cleanup --remove recovery-set:$set_name.partial."
    retry 20 check_readiness || die 'Corfedo did not become ready after the backup; see install.sh status.'
    say "The recovery set is backups/$set_name."
}

renew_certificates() {
    [ -f "$dir/VERSION" ] || die "$dir has no Corfedo installation."
    active_release=$(cat "$dir/VERSION")
    step 'Renewing the workload certificates'
    workload_certificate platform 0 "spiffe://$workload_trust_domain/profile/combined"
    engine_certificates 0
    engine_configuration
    openssl x509 -checkend $((90 * 86400)) -noout -in "$generated/workload/ca.crt" >/dev/null \
        || warn 'The workload CA expires within 90 days; replace it as docs/operator.md describes.'
    # Roles and nodes read certificates at startup, so all of them restart together.
    compose up -d --wait --wait-timeout 600 --force-recreate platform indexer search
    retry 20 check_readiness || die 'Corfedo did not become ready after renewal.'
    say 'The workload certificates are renewed.'
}

status() {
    [ -f "$dir/VERSION" ] || die "$dir has no Corfedo installation."
    active_release=$(cat "$dir/VERSION")
    say "Release:          $active_release"
    [ ! -f "$dir/UPDATING" ] || say "Unfinished update: $(env_get PREVIOUS "$dir/UPDATING") to $(env_get TARGET "$dir/UPDATING"); run update --version $(env_get TARGET "$dir/UPDATING") to continue it."
    say "Address:          $(env_get CORFEDO_ORIGIN)/"
    say "Data generation:  $(env_get CORFEDO_DATA_GENERATION)"
    for name in ca platform indexer search; do say "Workload $name certificate: $(certificate_days "$generated/workload/$name.crt")"; done
    say ''
    compose ps --format 'table {{.Service}}\t{{.Status}}'
    say ''
    for role in indexer search; do
        printf 'Engine %s: ' "$role"; compose exec -T "$role" corfedo-engine ready 2>&1 || true
    done
    say ''
    say 'Artifact storage:'
    platform_command storage-status "{\"Storage\":{\"Driver\":\"Disk\",\"Disk\":{\"Root\":\"/storage\"}}}" \
        artifact-storage status 2>/dev/null || say '  not available'
    say ''
    if check_readiness >/dev/null; then say 'Ready.'; else say 'Not ready.'; return 1; fi
}

cleanup() {
    [ -f "$dir/VERSION" ] || die "$dir has no Corfedo installation."
    active_release=$(cat "$dir/VERSION")
    generation=$(env_get CORFEDO_DATA_GENERATION)
    # An unfinished update continues from its recovery set and rolls back to it, so cleanup does not offer that set.
    pending_set=''
    [ ! -f "$dir/UPDATING" ] || pending_set=$(env_get RECOVERY_SET "$dir/UPDATING")
    items=$(
        docker volume ls --format '{{.Name}}' | grep "^corfedo-$(env_get CORFEDO_INSTANCE)-[a-z]*-[0-9]*\$" \
            | grep -v -- "-$generation\$" | sed 's/^/volume:/' || true
        for path in "$dir".previous-* "$dir".restoring-*; do [ ! -d "$path" ] || printf 'directory:%s\n' "$path"; done
        for path in "$dir"/releases/*; do [ "$(basename "$path")" = "$active_release" ] || printf 'release:%s\n' "$(basename "$path")"; done
        for path in "$dir"/backups/*/; do
            [ ! -d "$path" ] || [ "$(basename "$path")" = "$pending_set" ] || printf 'recovery-set:%s\n' "$(basename "$path")"
        done
    )
    if [ -z "$remove_item" ]; then
        if [ -z "$items" ]; then say 'Nothing to clean up.'; return 0; fi
        say 'Earlier data generations, directories, releases and recovery sets:'
        printf '%s\n' "$items" | sed 's/^/  /'
        say 'Remove one with: install.sh cleanup --remove ITEM'
        return 0
    fi
    [ -z "$pending_set" ] || [ "$remove_item" != "recovery-set:$pending_set" ] \
        || die "The unfinished update of Corfedo $(env_get PREVIOUS "$dir/UPDATING") to $(env_get TARGET "$dir/UPDATING") continues from and rolls back to $pending_set; run update --version $(env_get TARGET "$dir/UPDATING") to finish it first."
    printf '%s\n' "$items" | grep -qx -- "$remove_item" || die "$remove_item is not listed by cleanup."
    confirm "Permanently remove $remove_item?" || die 'Not removed; confirm in a terminal.'
    case "$remove_item" in
        volume:*) docker volume rm "${remove_item#volume:}" ;;
        directory:*) rm -rf "${remove_item#directory:}" ;;
        release:*) rm -rf "$dir/releases/${remove_item#release:}" ;;
        recovery-set:*) rm -rf "$dir/backups/${remove_item#recovery-set:}" ;;
    esac
    say "Removed $remove_item."
}

uninstall() {
    [ -f "$dir/VERSION" ] || die "$dir has no Corfedo installation."
    active_release=$(cat "$dir/VERSION")
    [ -n "$assume_yes" ] || confirm 'Stop Corfedo and remove its containers and network (data, configuration and recovery sets stay)?' \
        || die 'Not uninstalled.'
    compose_project down
    say 'Containers and network are removed. These remain until you delete them:'
    say "  $dir (configuration, keys, certificates and recovery sets)"
    docker volume ls --format '{{.Name}}' | grep "^corfedo-$(env_get CORFEDO_INSTANCE)-" | sed 's/^/  volume /' || true
}

# The commands that read OPTION.
option_commands() { # OPTION
    case "$1" in
        --version|--bundle) echo install update ;;
        --remove) echo cleanup ;;
        # Only the questions of install and the confirmations of restore and uninstall; cleanup --remove confirms in a terminal.
        --yes) echo install restore uninstall ;;
        --no-browser) echo install ;;
    esac
}
# The words as "a, b and c".
listed() { printf '%s\n' "$@" | awk -v n="$#" '{ out = out (NR == 1 ? "" : NR == n ? " and " : ", ") $0 } END { print out }'; }

# --- Entry -------------------------------------------------------------------------------------------------------------
# Release-specific logic runs only in the installer of the release a command operates on: install and update run the
# verified bundle's install.sh, every other command the active release's releases/<VERSION>/install.sh. The entry runs
# that installer with the same arguments and exits with its status.
if [ -z "$release_installer" ]; then
    entry_status=0
    case "$command" in
        install|update)
            fetch_bundle
            run_release_installer "$bundle_version" "$staged/install.sh" "$command" "$@" --bundle "$staged" || entry_status=$? ;;
        *)
            [ -f "$dir/VERSION" ] || die "$dir has no Corfedo installation."
            entry_release=$(cat "$dir/VERSION")
            run_release_installer "$entry_release" "$dir/releases/$entry_release/install.sh" "$command" "$@" || entry_status=$? ;;
    esac
    exit "$entry_status"
fi
case "$command" in
    install|update) ;;
    *) [ -f "$dir/VERSION" ] || die "$dir has no Corfedo installation."
       [ "$(cat "$dir/VERSION")" = "$release_installer" ] \
           || die "This is the installer of Corfedo $release_installer; the installation runs $(cat "$dir/VERSION")." ;;
esac

# An option of another command is refused, not ignored. The first-install options apply only to install in a new directory;
# a rerun of an interrupted first install (.env without VERSION) continues with the answers in .env. Every other option is
# read by the commands option_commands names; --dir by all.
case "$first_install_option" in
    '') ;;
    --host) existing_setting='The host name is CORFEDO_HOST in .env.' ;;
    --port) existing_setting='The HTTPS port is CORFEDO_HTTPS_PORT in .env.' ;;
    --bind) existing_setting='The listen address is CORFEDO_BIND in .env; change it there and run update for the installed release.' ;;
    --tls|--acme-email) existing_setting='The certificate choice is CORFEDO_TLS in .env.' ;;
    --certificate|--key)
        existing_setting='The certificate and key are generated/tls/site.crt and site.key; replace them and run update for the installed release.' ;;
    --ca) existing_setting='The trusted CAs are generated/tls/ca.crt; edit it and run update for the installed release.' ;;
    --identity) existing_setting='The sign-in choice is CORFEDO_IDENTITY_PROVIDER in .env.' ;;
    --admin-email|--admin-name) existing_setting="Accounts are managed in the account service's administration console." ;;
    --storage-gib)
        existing_setting='The storage budget is CORFEDO_STORAGE_BUDGET_GIB in .env; change it there and run update for the installed release.' ;;
    --instance) existing_setting='The installation name is CORFEDO_INSTANCE in .env.' ;;
esac
if [ -n "$first_install_option" ] && { [ "$command" != install ] || [ -f "$dir/VERSION" ]; }; then
    die "$first_install_option applies only to a new installation. $existing_setting"
fi
for option in $given_options; do
    readers=$(option_commands "$option")
    case " $readers " in *" $command "*) ;; *) die "$option is an option of $(listed $readers)." ;; esac
done

compose_profiles=''
case "$command" in
    install) install ;;
    update) update ;;
    renew-certificates) renew_certificates ;;
    status) status ;;
    backup) backup ;;
    restore)
        [ -n "$restore_set" ] || die 'Name the recovery set to restore (cleanup lists them).'
        [ -f "$dir/VERSION" ] || die "$dir has no Corfedo installation."
        active_release=$(cat "$dir/VERSION")
        case "$restore_set" in /*) ;; *) restore_set=$dir/backups/$restore_set ;; esac
        [ -n "$assume_yes" ] || confirm "Restore $restore_set? Changes made since it was taken are lost." || die 'Not restored.'
        restore_recovery_set "$restore_set"
        say "Restored; the data generation is $(env_get CORFEDO_DATA_GENERATION)." ;;
    cleanup) cleanup ;;
    # The installation's one workspace; the platform commands take it when none is named.
    recover-sign-in) active_release=$(cat "$dir/VERSION"); platform_run recovery issue ;;
    clear-network-list) active_release=$(cat "$dir/VERSION"); platform_run network-policy clear ;;
    converge) converge_installed ;;
    uninstall) uninstall ;;
    compose)
        [ -f "$dir/VERSION" ] || die "$dir has no Corfedo installation."
        active_release=$(cat "$dir/VERSION")
        compose "$@" ;;
esac
