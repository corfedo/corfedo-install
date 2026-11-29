{{- define "corfedo.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 40 | trimSuffix "-" }}
{{- end }}

{{/* The prefix of every object name. It is cut to 40 characters so that the longest suffix (-ai-executor-workload) fits a name. */}}
{{- define "corfedo.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 40 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 40 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 40 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/* Labels of an object of one component. Takes root and component. */}}
{{- define "corfedo.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .root.Chart.Name .root.Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{ include "corfedo.selectorLabels" . }}
app.kubernetes.io/version: {{ .root.Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
{{- end }}

{{- define "corfedo.selectorLabels" -}}
app.kubernetes.io/name: {{ include "corfedo.name" .root }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
app.kubernetes.io/component: {{ .component }}
{{- end }}

{{/*
The label the Deployment of every platform profile and its pods carry and no other object does; with the release's instance
label it selects them all.
*/}}
{{- define "corfedo.platform.groupLabel" -}}
corfedo.ai/group: platform
{{- end }}

{{/* The selector of the release's platform Deployments and of their pods, as kubectl takes it. */}}
{{- define "corfedo.platform.groupSelector" -}}
{{- printf "app.kubernetes.io/instance=%s,corfedo.ai/group=platform" .Release.Name }}
{{- end }}

{{/* The label the setup Job carries and no other object does. */}}
{{- define "corfedo.setup.jobLabel" -}}
corfedo.ai/job: setup
{{- end }}

{{/* The selector of the release's setup Job, as kubectl takes it. */}}
{{- define "corfedo.setup.jobSelector" -}}
{{- printf "app.kubernetes.io/instance=%s,corfedo.ai/job=setup" .Release.Name }}
{{- end }}

{{/*
The labels every pod of one kind of engine node carries, whichever of its workloads runs it. Takes root and kind: search or
indexer.
*/}}
{{- define "corfedo.engine.podLabels" -}}
{{- include "corfedo.selectorLabels" (dict "root" .root "component" .kind) }}
{{- end }}

{{/* The platform profiles and what each one is given (files/roles.yaml). */}}
{{- define "corfedo.roles" -}}
{{- .Files.Get "files/roles.yaml" }}
{{- end }}

{{- define "corfedo.platform.image" -}}
{{- $image := .Values.image.platform }}
{{- $repository := required "image.platform.repository is required: the platform image." $image.repository }}
{{- if not (or $image.tag $image.digest) }}
{{- fail "image.platform.tag or image.platform.digest is required." }}
{{- end }}
{{- $repository }}{{ with $image.tag }}:{{ . }}{{ end }}{{ with $image.digest }}@{{ . }}{{ end }}
{{- end }}

{{/* The DNS name of a profile's Service, which its workload certificate carries. Takes root and name. */}}
{{- define "corfedo.platform.host" -}}
{{- printf "%s-%s.%s.svc.%s" (include "corfedo.fullname" .root) .name .root.Release.Namespace .root.Values.clusterDomain }}
{{- end }}

{{/*
The server the profiles and the setup Job connect to: host, port and sslMode (Npgsql's SSL Mode). They are database's
values, or with postgresql.enabled the Service of the chart's PostgreSQL server, which speaks plain TCP inside the cluster;
database.host names another server and is refused there. Returns YAML.
*/}}
{{- define "corfedo.database.server" -}}
{{- $database := .Values.database }}
{{- if (.Values.postgresql).enabled }}
{{- if $database.host }}
{{- fail (printf "database.host is %s while postgresql.enabled is set: the profiles and the setup Job connect to the chart's PostgreSQL server. Remove database.host, or disable postgresql to use that server." $database.host) }}
{{- end }}
{{- toYaml (dict "host" (include "corfedo.postgresql.host" .) "port" (include "corfedo.postgresql.port" .) "sslMode" "Disable") }}
{{- else }}
{{- toYaml (dict
    "host" (required "database.host is required: the PostgreSQL host." $database.host | toString)
    "port" ($database.port | toString)
    "sslMode" (required "database.sslMode is required." $database.sslMode | toString)) }}
{{- end }}
{{- end }}

{{/*
The name of a PostgreSQL login, checked: a lowercase identifier as the platform's grants accept it (a letter a-z or an
underscore, then letters, digits and underscores, 63 characters at most) outside the prefix pg_, which PostgreSQL reserves
for its own roles. Takes value, the value's name in the messages, and username.
*/}}
{{- define "corfedo.database.loginName" -}}
{{- $username := required (printf "%s is required." .value) .username | toString }}
{{- if or (not (regexMatch "^[a-z_][a-z0-9_]{0,62}$" $username)) (hasPrefix "pg_" $username) }}
{{- fail (printf "%s is %s; a login's name is a lowercase PostgreSQL identifier (a letter a-z or an underscore, then letters a-z, digits and underscores, at most 63 characters) that does not start with pg_, which PostgreSQL reserves." .value $username) }}
{{- end }}
{{- $username }}
{{- end }}

{{/* The username of one login of database.logins. Takes root and login. */}}
{{- define "corfedo.database.username" -}}
{{- include "corfedo.database.loginName" (dict "value" (printf "database.logins.%s.username" .login) "username" (index .root.Values.database.logins .login).username) }}
{{- end }}

{{/*
A connection string without a password, which the login's password file supplies. Takes root and login.
*/}}
{{- define "corfedo.connectionString" -}}
{{- $database := .root.Values.database }}
{{- $server := include "corfedo.database.server" .root | fromYaml }}
{{- $commandTimeouts := dict "migrator" 300 "runtime" 30 "authentication" 15 "issuer" 15 "validation" 30 "webhooks" 30 }}
{{- printf "Host=%s;Port=%s;Database=%s;Username=%s;SSL Mode=%s;GSS Encryption Mode=Disable;Timeout=5;Command Timeout=%d"
    $server.host
    $server.port
    (required "database.name is required." $database.name)
    (include "corfedo.database.username" (dict "root" .root "login" .login))
    $server.sslMode
    (index $commandTimeouts .login) }}
{{- end }}

{{/*
The name a variable is compared by. The platform reads the variables under the CORFEDO_ prefix as configuration keys, which
have no case, so CORFEDO_DATABASE__MAXCONNECTIONS and CORFEDO_Database__MaxConnections are one variable; every other name
is case-sensitive. Takes the name.
*/}}
{{- define "corfedo.environment.key" -}}
{{- if hasPrefix "CORFEDO_" (upper .) }}{{ upper . }}{{ else }}{{ . }}{{ end }}
{{- end }}

{{/*
The environment of one container, one entry per variable: a YAML list in the pod format. Takes owner (the profile or
setup), variables (maps of NAME: value) and extraEnv (entries in the pod format). A later map replaces a variable of an
earlier one, and an extraEnv entry a variable of the maps or of an earlier entry; the entry that remains keeps the name as
its own source spells it. The variables of the maps come first, by name, then the extraEnv entries in their order.
*/}}
{{- define "corfedo.environment" -}}
{{- $owner := .owner }}
{{- $names := dict }}
{{- $values := dict }}
{{- range $source := .variables }}
{{- $own := dict }}
{{- range $name, $value := $source }}
{{- $key := include "corfedo.environment.key" $name }}
{{- if hasKey $own $key }}
{{- fail (printf "An env map of %s sets %s and %s, which the platform reads as one setting; keep one." $owner (index $own $key) $name) }}
{{- end }}
{{- $_ := set $own $key $name }}
{{- $_ := set $names $key $name }}
{{- $_ := set $values $key (toString $value) }}
{{- end }}
{{- end }}
{{- /* The position of the last extraEnv entry of each variable. */}}
{{- $extra := dict }}
{{- range $index, $entry := .extraEnv }}
{{- $_ := set $extra (include "corfedo.environment.key" (required (printf "Every extraEnv entry of %s requires a name." $owner) $entry.name | toString)) $index }}
{{- end }}
{{- $entries := list }}
{{- range $key, $name := $names }}
{{- if not (hasKey $extra $key) }}
{{- $entries = append $entries (printf "- name: %s\n  value: %s" (quote $name) (index $values $key | quote)) }}
{{- end }}
{{- end }}
{{- range $index, $entry := .extraEnv }}
{{- if eq $index (index $extra (include "corfedo.environment.key" (toString $entry.name))) }}
{{- $entries = append $entries (toYaml (list $entry)) }}
{{- end }}
{{- end }}
{{- join "\n" $entries }}
{{- end }}

{{/*
The Secrets of the installation secrets, which installation-secrets generate can create: the secret key directory, the
issuer's OAuth key set with its verification set, and the setup secret. A reference whose name renders to a name is the
operator's Secret, which the chart never creates or changes; a reference without a name is the Secret <fullname>-keys,
<fullname>-oauth or <fullname>-setup with the keys the command writes, which the installation-secrets hook creates when it
is missing. A name that is given but renders empty is refused, and so is an operator's name that is one of the names the
hook creates; several references may name the same Secret of the operator's. The OAuth key set and its verification set
are one Secret, so the two names are given together or both left empty. Returns YAML: keyDirectory (name), keySet,
verificationKeySet and setup (name and key), and generate, the hook's configuration with the name of each Secret it
creates.
*/}}
{{- define "corfedo.installationSecrets" -}}
{{- $secrets := .Values.secrets | default dict }}
{{- $oauth := $secrets.oauth | default dict }}
{{- $fullname := include "corfedo.fullname" . }}
{{- $references := list
    (dict "value" "secrets.keyDirectory" "reference" ($secrets.keyDirectory | default dict) "result" "keyDirectory" "secret" "keys" "generate" "KeysSecret")
    (dict "value" "secrets.oauth.keySet" "reference" ($oauth.keySet | default dict) "result" "keySet" "secret" "oauth" "key" "keys.json" "generate" "OAuthSecret")
    (dict "value" "secrets.oauth.verificationKeySet" "reference" ($oauth.verificationKeySet | default dict) "result" "verificationKeySet" "secret" "oauth" "key" "verification.json" "generate" "OAuthSecret")
    (dict "value" "secrets.setup" "reference" ($secrets.setup | default dict) "result" "setup" "secret" "setup" "key" "setup-secret" "generate" "SetupSecret") }}
{{- /* Each reference's rendered name, empty for a Secret the hook creates. */}}
{{- $names := dict }}
{{- range $entry := $references }}
{{- $name := "" }}
{{- if not (kindIs "invalid" $entry.reference.name) }}
{{- $given := toString $entry.reference.name }}
{{- if $given }}
{{- $name = tpl $given $ | trim }}
{{- if not $name }}
{{- fail (printf "%s.name renders empty. Leave the name empty for the Secret the chart creates, or give a template that renders the name of your Secret." $entry.value) }}
{{- end }}
{{- end }}
{{- end }}
{{- $_ := set $names $entry.result $name }}
{{- end }}
{{- if ne (empty $names.keySet) (empty $names.verificationKeySet) }}
{{- fail "secrets.oauth.keySet.name and secrets.oauth.verificationKeySet.name are given together, for a Secret of yours, or both left empty for the Secret the chart creates: the verification set is derived from the key set." }}
{{- end }}
{{- $result := dict "generate" dict }}
{{- range $entry := $references }}
{{- $name := index $names $entry.result }}
{{- if $name }}
{{- $reference := dict "name" $name }}
{{- if $entry.key }}
{{- $_ := set $reference "key" (required (printf "%s.key is required: the key of the Secret that holds the value." $entry.value) $entry.reference.key | toString) }}
{{- end }}
{{- $_ := set $result $entry.result $reference }}
{{- else }}
{{- if and $entry.key $entry.reference.key (ne (toString $entry.reference.key) $entry.key) }}
{{- fail (printf "%s.key is %s without a name; the Secret the chart creates holds the key %s. Give the name of your Secret, or leave the key at %s." $entry.value $entry.reference.key $entry.key $entry.key) }}
{{- end }}
{{- $name = printf "%s-%s" $fullname $entry.secret }}
{{- $reference := dict "name" $name }}
{{- if $entry.key }}
{{- $_ := set $reference "key" $entry.key }}
{{- end }}
{{- $_ := set $result $entry.result $reference }}
{{- $_ := set $result.generate $entry.generate $name }}
{{- end }}
{{- end }}
{{- range $entry := $references }}
{{- $name := index $names $entry.result }}
{{- range $generated := values $result.generate }}
{{- if eq $name $generated }}
{{- fail (printf "%s.name is %s, the name of a Secret the chart creates for an installation secret whose name is left empty. Give that secret a name as well, or name your Secret differently." $entry.value $name) }}
{{- end }}
{{- end }}
{{- end }}
{{- toYaml $result }}
{{- end }}
