{{/* The name of the PostgreSQL server's StatefulSet, Service and NetworkPolicy. */}}
{{- define "corfedo.postgresql.name" -}}
{{- include "corfedo.fullname" . }}-postgresql
{{- end }}

{{/* The DNS name of the server's Service, which the profiles and the setup Job connect to. */}}
{{- define "corfedo.postgresql.host" -}}
{{- printf "%s.%s.svc.%s" (include "corfedo.postgresql.name" .) .Release.Namespace .Values.clusterDomain }}
{{- end }}

{{- define "corfedo.postgresql.port" -}}5432{{- end }}

{{/* The server's bootstrap superuser, the image's default. */}}
{{- define "corfedo.postgresql.superuser" -}}postgres{{- end }}

{{/*
The directory the password files are mounted in: superuser, logins/<login> for each login of database.logins and, with the
chart's Keycloak, logins/keycloak.
*/}}
{{- define "corfedo.postgresql.secretsPath" -}}/etc/corfedo/postgresql/secrets{{- end }}

{{- define "corfedo.postgresql.image" -}}
{{- $image := .Values.postgresql.image | default dict }}
{{- $repository := required "postgresql.image.repository is required: the PostgreSQL image." $image.repository }}
{{- if not (or $image.tag $image.digest) }}
{{- fail "postgresql.image.tag or postgresql.image.digest is required." }}
{{- end }}
{{- $repository }}{{ with $image.tag }}:{{ . }}{{ end }}{{ with $image.digest }}@{{ . }}{{ end }}
{{- end }}

{{/*
The logins the server's first start creates, as login: username, and the database; with keycloak.enabled also Keycloak's
login and database, under keycloak as username and database. The server creates a role per login, so the usernames differ
from each other and from the superuser's, and the databases, whose names are none of the server's and differ from each
other. Returns YAML with logins, database and keycloak, which is empty without Keycloak.
*/}}
{{- define "corfedo.postgresql.initial" -}}
{{- $superuser := include "corfedo.postgresql.superuser" . }}
{{- $logins := dict }}
{{- $owners := dict }}
{{- range $login := list "migrator" "runtime" "authentication" "issuer" "validation" "webhooks" }}
{{- $username := include "corfedo.database.username" (dict "root" $ "login" $login) }}
{{- if eq $username $superuser }}
{{- fail (printf "database.logins.%s.username is %s, the superuser of the chart's PostgreSQL server (postgresql.enabled); a login has a name of its own." $login $username) }}
{{- end }}
{{- if hasKey $owners $username }}
{{- fail (printf "database.logins.%s.username and database.logins.%s.username are both %s; the chart's PostgreSQL server (postgresql.enabled) creates a role per login, so the six usernames differ." (index $owners $username) $login $username) }}
{{- end }}
{{- $_ := set $owners $username $login }}
{{- $_ := set $logins $login $username }}
{{- end }}
{{- $database := required "database.name is required." .Values.database.name | toString }}
{{- if has $database (list "postgres" "template0" "template1") }}
{{- fail (printf "database.name is %s, a database the chart's PostgreSQL server (postgresql.enabled) creates for itself; the deployment's database has another name." $database) }}
{{- end }}
{{- $keycloak := dict }}
{{- if (.Values.keycloak).enabled }}
{{- $settings := include "corfedo.keycloak.database" . | fromYaml }}
{{- if eq $settings.username $superuser }}
{{- fail (printf "keycloak.database.username is %s, the superuser of the chart's PostgreSQL server (postgresql.enabled); Keycloak's login has a name of its own." $settings.username) }}
{{- end }}
{{- if hasKey $owners $settings.username }}
{{- fail (printf "keycloak.database.username and database.logins.%s.username are both %s; the chart's PostgreSQL server (postgresql.enabled) creates a role per login, so Keycloak's login has a name of its own." (index $owners $settings.username) $settings.username) }}
{{- end }}
{{- if has $settings.name (list "postgres" "template0" "template1" $database) }}
{{- fail (printf "keycloak.database.name is %s, the deployment's database (database.name) or one the chart's PostgreSQL server (postgresql.enabled) creates for itself; Keycloak's database has another name." $settings.name) }}
{{- end }}
{{- $keycloak = dict "username" $settings.username "database" $settings.name }}
{{- end }}
{{- toYaml (dict "logins" $logins "database" $database "keycloak" $keycloak) }}
{{- end }}

{{/*
The pods that connect to the server, as NetworkPolicy peers: the pods of every platform profile, of the setup Job and, when
they are enabled, of the toolbox and of Keycloak. Returns a YAML list.
*/}}
{{- define "corfedo.postgresql.clients" -}}
- podSelector:
    matchLabels:
      app.kubernetes.io/name: {{ include "corfedo.name" . }}
      app.kubernetes.io/instance: {{ .Release.Name }}
      {{- include "corfedo.platform.groupLabel" . | nindent 6 }}
- podSelector:
    matchLabels:
      {{- include "corfedo.selectorLabels" (dict "root" . "component" "setup") | nindent 6 }}
{{- if (.Values.toolbox).enabled }}
- podSelector:
    matchLabels:
      {{- include "corfedo.selectorLabels" (dict "root" . "component" "toolbox") | nindent 6 }}
{{- end }}
{{- if (.Values.keycloak).enabled }}
- podSelector:
    matchLabels:
      {{- include "corfedo.selectorLabels" (dict "root" . "component" "keycloak") | nindent 6 }}
{{- end }}
{{- end }}
