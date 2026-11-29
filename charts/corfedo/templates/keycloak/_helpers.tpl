{{/* The name of Keycloak's Deployment, Service, ConfigMap and NetworkPolicy. */}}
{{- define "corfedo.keycloak.name" -}}
{{- include "corfedo.fullname" . }}-keycloak
{{- end }}

{{/* The port of Keycloak's plain HTTP listener, which the ingress forwards to. */}}
{{- define "corfedo.keycloak.port" -}}8080{{- end }}

{{/* The directory a container of Keycloak's pod finds its secret files in. */}}
{{- define "corfedo.keycloak.secretsPath" -}}/etc/corfedo/keycloak/secrets{{- end }}

{{/* The temporary administrator of the master realm, which Keycloak creates at its first start and the setup removes. */}}
{{- define "corfedo.keycloak.bootstrapAdmin" -}}corfedo-bootstrap{{- end }}

{{/* The client of the master realm that the setup creates and applies the realm migrations as. */}}
{{- define "corfedo.keycloak.deploymentClient" -}}corfedo-deploy{{- end }}

{{- define "corfedo.keycloak.image" -}}
{{- $image := .Values.keycloak.image | default dict }}
{{- $repository := required "keycloak.image.repository is required with keycloak.enabled: the Corfedo Keycloak image." $image.repository }}
{{- if not (or $image.tag $image.digest) }}
{{- fail "keycloak.image.tag or keycloak.image.digest is required with keycloak.enabled." }}
{{- end }}
{{- $repository }}{{ with $image.tag }}:{{ . }}{{ end }}{{ with $image.digest }}@{{ . }}{{ end }}
{{- end }}

{{/*
The realm Keycloak imports at its first start, the install bundle's definition (files/keycloak/realm.json), by the names the
chart takes from it: the realm's and the ID of the client Corfedo signs in with. Returns YAML with name and client.
*/}}
{{- define "corfedo.keycloak.realm" -}}
{{- $realm := .Files.Get "files/keycloak/realm.json" | fromJson }}
{{- if or (not $realm.realm) (not $realm.clients) }}
{{- fail "files/keycloak/realm.json does not hold a realm with its client." }}
{{- end }}
{{- toYaml (dict "name" $realm.realm "client" (first $realm.clients).clientId) }}
{{- end }}

{{/*
Keycloak's public address and the workspace's, which the realm registers as its one redirect origin. Returns YAML with
host, origin (https://<host>), issuer, workspaceOrigin (without a trailing slash) and workspaceHost.
*/}}
{{- define "corfedo.keycloak.addresses" -}}
{{- $hosting := .Values.hosting }}
{{- if ne ($hosting.mode | default "") "SingleTenant" }}
{{- fail "keycloak.enabled requires hosting.mode SingleTenant: the realm of the chart's Keycloak registers the sign-in callbacks of one workspace origin, hosting.publicOrigin." }}
{{- end }}
{{- $workspace := urlParse (required "hosting.publicOrigin is required with hosting.mode SingleTenant: the HTTPS origin of the workspace." $hosting.publicOrigin) }}
{{- $host := required "keycloak.host is required with keycloak.enabled: the public host name of Keycloak, which is served at https://<host>." .Values.keycloak.host | toString }}
{{- if not (regexMatch "^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$" $host) }}
{{- fail (printf "keycloak.host is %s; it is a host name in lower case, without a scheme, a port or a path." $host) }}
{{- end }}
{{- if eq $host $workspace.hostname }}
{{- fail (printf "keycloak.host is %s, the host of hosting.publicOrigin; Keycloak is served on a host of its own." $host) }}
{{- end }}
{{- toYaml (dict
    "host" $host
    "origin" (printf "https://%s" $host)
    "issuer" (printf "https://%s/realms/%s" $host (include "corfedo.keycloak.realm" . | fromYaml).name)
    "workspaceOrigin" (printf "%s://%s" $workspace.scheme $workspace.host)
    "workspaceHost" $workspace.hostname) }}
{{- end }}

{{/*
The database Keycloak connects to: with postgresql.enabled the chart's PostgreSQL server, whose first start creates the
database and the login, and keycloak.database.host names another server and is refused; otherwise the server of
keycloak.database. The database's name is part of the JDBC URL and, like the login's, a lowercase PostgreSQL identifier on
either server. Returns YAML with host, port, name, username and poolSize.
*/}}
{{- define "corfedo.keycloak.database" -}}
{{- $database := .Values.keycloak.database | default dict }}
{{- $name := required "keycloak.database.name is required: the name of Keycloak's database." $database.name | toString }}
{{- if not (regexMatch "^[a-z_][a-z0-9_]{0,62}$" $name) }}
{{- fail (printf "keycloak.database.name is %s; the name of Keycloak's database is a lowercase PostgreSQL identifier (a letter a-z or an underscore, then letters a-z, digits and underscores, at most 63 characters)." $name) }}
{{- end }}
{{- $settings := dict
    "name" $name
    "username" (include "corfedo.database.loginName" (dict "value" "keycloak.database.username" "username" $database.username)) }}
{{- if or (kindIs "invalid" $database.poolSize) (lt (int $database.poolSize) 1) }}
{{- fail "keycloak.database.poolSize is required: the PostgreSQL connections Keycloak opens at most, 1 or more." }}
{{- end }}
{{- $_ := set $settings "poolSize" (int $database.poolSize) }}
{{- if (.Values.postgresql).enabled }}
{{- if $database.host }}
{{- fail (printf "keycloak.database.host is %s while postgresql.enabled is set: Keycloak connects to the chart's PostgreSQL server. Remove keycloak.database.host, or disable postgresql to use that server." $database.host) }}
{{- end }}
{{- $_ := set $settings "host" (include "corfedo.postgresql.host" .) }}
{{- $_ := set $settings "port" (include "corfedo.postgresql.port" .) }}
{{- else }}
{{- $_ := set $settings "host" (required "keycloak.database.host is required without postgresql.enabled: the PostgreSQL host of Keycloak's database." $database.host | toString) }}
{{- $_ := set $settings "port" (required "keycloak.database.port is required." $database.port | toString) }}
{{- end }}
{{- toYaml $settings }}
{{- end }}

{{/*
The connections of Keycloak's pool to the chart's PostgreSQL server, which the connection check adds up; 0 when Keycloak
is not enabled or connects to another server.
*/}}
{{- define "corfedo.keycloak.connections" -}}
{{- if and (.Values.keycloak).enabled (.Values.postgresql).enabled }}
{{- (include "corfedo.keycloak.database" . | fromYaml).poolSize }}
{{- else }}0{{- end }}
{{- end }}

{{/*
One secret of keycloak's values as a source of a projected volume. Takes root, value (the value's name in the messages),
reference ({name, key}) and path, the file's path in the volume.
*/}}
{{- define "corfedo.keycloak.secretSource" -}}
{{- $reference := .reference | default dict -}}
- secret:
    name: {{ tpl (required (printf "%s.name is required: the name of an existing Secret." .value) $reference.name) .root | quote }}
    items:
      - key: {{ required (printf "%s.key is required: the key of the Secret that holds the value." .value) $reference.key | toString | quote }}
        path: {{ .path | quote }}
{{- end }}

{{/*
The realm migrations of the install bundle (the steps of the kind keycloak.migration in files/bundle.json, in their order)
as the setup reads them: list, one line per migration with its ID and the files it merges into the client and into the
realm (- for none), and files, each migration file's content by its name. A file that is missing, is not a JSON object or
has no list of steps, each an object with a kind, fails the render; a list without a migration is none to apply. Returns
YAML with list and files.
*/}}
{{- define "corfedo.keycloak.migrations" -}}
{{- $root := . }}
{{- $lines := list }}
{{- $files := dict }}
{{- $content := .Files.Get "files/bundle.json" }}
{{- if not $content }}
{{- fail "files/bundle.json is missing or empty; it declares the install bundle's steps, among them the realm migrations." }}
{{- end }}
{{- $bundle := fromJson $content }}
{{- if and (hasKey $bundle "Error") (not (hasKey $bundle "steps")) }}
{{- fail (printf "files/bundle.json is not a JSON object: %v" $bundle.Error) }}
{{- end }}
{{- if not (kindIs "slice" $bundle.steps) }}
{{- fail "files/bundle.json has no list of steps (steps); an empty list declares no realm migration." }}
{{- end }}
{{- range $index, $step := $bundle.steps }}
{{- if or (not (kindIs "map" $step)) (not (kindIs "string" $step.kind)) }}
{{- fail (printf "Step %d of files/bundle.json is not an object with a kind." $index) }}
{{- end }}
{{- if eq $step.kind "keycloak.migration" }}
{{- if not (regexMatch "^[a-z0-9]([a-z0-9-]*[a-z0-9])?$" ($step.id | default "")) }}
{{- fail (printf "files/bundle.json declares the realm migration %v; an ID is lower case letters, digits and hyphens." $step.id) }}
{{- end }}
{{- $names := dict }}
{{- range $target := list "client" "realm" }}
{{- $_ := set $names $target "-" }}
{{- with index $step $target }}
{{- if not (kindIs "string" .) }}
{{- fail (printf "files/bundle.json declares for the realm migration %s the %s file %v; it is a path below files." $step.id $target .) }}
{{- end }}
{{- $name := printf "%s.%s.json" $step.id $target }}
{{- $_ := set $names $target $name }}
{{- $_ := set $files $name (required (printf "files/%s, a file of the realm migration %s, is missing." . $step.id) ($root.Files.Get (printf "files/%s" .))) }}
{{- end }}
{{- end }}
{{- $lines = append $lines (printf "%s %s %s" $step.id $names.client $names.realm) }}
{{- end }}
{{- end }}
{{- toYaml (dict "list" (join "\n" $lines) "files" $files) }}
{{- end }}
