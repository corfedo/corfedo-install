{{/*
The PostgreSQL connections of the operator commands: the pool of one command holds at most 80 connections, which no
setting changes, and the connection check counts one command at a time. The setup Job's commands run one after another,
and the toolbox holds no connection while it waits; the two run commands at once only when an operator starts one in the
toolbox while the setup Job runs: during an installation, or during a stopped update, whose stopped profiles leave their
connections free. During an upgrade whose profiles keep running, the two commands together can hold more connections
than the check counts.
*/}}
{{- define "corfedo.operator.connections" -}}80{{- end }}

{{/*
The variables every operator command is given, as NAME: value: the connection string of the migrator login, the file of
its password and, with certificateAuthorities, SSL_CERT_FILE. Takes root and files, the pod's secret files.
*/}}
{{- define "corfedo.operator.environment" -}}
{{- $root := .root }}
{{- $env := dict "CORFEDO_ConnectionStrings__Migration" (include "corfedo.connectionString" (dict "root" $root "login" "migrator")) }}
{{- range $file := .files }}
{{- if hasPrefix "Database__PasswordFiles__" $file.setting }}
{{- $_ := set $env (printf "CORFEDO_%s" $file.setting) (printf "%s/%s" (include "corfedo.platform.secretsPath" $root) $file.path) }}
{{- end }}
{{- end }}
{{- if ($root.Values.certificateAuthorities).name }}
{{- $_ := set $env "SSL_CERT_FILE" "/etc/corfedo/certificate-authorities/ca.crt" }}
{{- end }}
{{- toYaml $env }}
{{- end }}

{{/*
The shared storage as an operator command's configuration file names it (Storage), with the credentials file of the pod's
secret files. Takes root and files; returns YAML.
*/}}
{{- define "corfedo.operator.storage" -}}
{{- $storage := .root.Values.storage }}
{{- $s3 := dict "Bucket" (required "storage.s3.bucket is required." $storage.s3.bucket) "Region" (required "storage.s3.region is required." $storage.s3.region) }}
{{- with $storage.s3.prefix }}
{{- $_ := set $s3 "Prefix" . }}
{{- end }}
{{- with $storage.s3.serviceUrl }}
{{- $_ := set $s3 "ServiceUrl" . }}
{{- end }}
{{- if $storage.s3.forcePathStyle }}
{{- $_ := set $s3 "ForcePathStyle" true }}
{{- end }}
{{- range $file := .files }}
{{- if eq $file.setting "Storage__S3__CredentialsFile" }}
{{- $_ := set $s3 "CredentialsFile" (printf "%s/%s" (include "corfedo.platform.secretsPath" $.root) $file.path) }}
{{- end }}
{{- end }}
{{- toYaml (dict "Driver" "S3" "S3" $s3) }}
{{- end }}

{{/* The directory the setup commands' configuration files are mounted in. */}}
{{- define "corfedo.setup.configurationPath" -}}/etc/corfedo/setup{{- end }}

{{/*
The configuration files of the setup commands, as file name: JSON. artifact-storage.json names the shared storage, as the
profiles that use it are given it, and the storage budget; serving-policy.json exists with servingPolicy, whose two values
are within the ranges serving-policy configure accepts and whose copies the nodes of the search pools must cover when the
release has search nodes. Takes root and files, the Job's secret files.
*/}}
{{- define "corfedo.setup.configuration" -}}
{{- $values := .root.Values }}
{{- $storage := $values.storage }}
{{- if kindIs "invalid" $storage.budgetGiB }}
{{- fail "storage.budgetGiB is required: the storage budget of the artifact namespace in GiB." }}
{{- end }}
{{- /* artifact-storage configure refuses a budget below the build cap; the configuration file names none, so the cap is the platform's 16 GiB. */}}
{{- if lt (int64 $storage.budgetGiB) 16 }}
{{- fail (printf "storage.budgetGiB is %v; the minimum is 16, one build of the build cap (16 GiB)." $storage.budgetGiB) }}
{{- end }}
{{- $files := dict "artifact-storage.json" (dict
    "Storage" (include "corfedo.operator.storage" . | fromYaml)
    "Volume" "Unbounded"
    "BudgetBytes" (mul (int64 $storage.budgetGiB) 1073741824) | toPrettyJson) }}
{{- $policy := $values.servingPolicy | default dict }}
{{- if ne (kindIs "invalid" $policy.replicaCount) (kindIs "invalid" $policy.retentionSeconds) }}
{{- fail "servingPolicy.replicaCount and servingPolicy.retentionSeconds are set together." }}
{{- end }}
{{- if not (kindIs "invalid" $policy.replicaCount) }}
{{- $copies := include "corfedo.engine.number" (dict "value" $policy.replicaCount "name" "servingPolicy.replicaCount" "min" 1 "max" 3) | int64 }}
{{- $retention := include "corfedo.engine.number" (dict "value" $policy.retentionSeconds "name" "servingPolicy.retentionSeconds" "min" 30 "max" 3600) | int64 }}
{{- $nodes := include "corfedo.engine.searchNodes" (dict "root" .root) | int64 }}
{{- /* Control publishes a build once as many search nodes as the policy's copies hold it ready. A release without search nodes serves nothing under any policy. */}}
{{- if and (gt $nodes 0) (gt $copies $nodes) }}
{{- fail (printf "servingPolicy.replicaCount is %d and the search pools have %d node(s) (search.replicas, search.pools.<name>.replicas): a build is published once %d search nodes hold a ready copy of it, so this release would publish none. Run at least %d search nodes or set servingPolicy.replicaCount to %d." $copies $nodes $copies $copies $nodes) }}
{{- end }}
{{- $_ := set $files "serving-policy.json" (dict "ReplicaCount" $copies "RetentionSeconds" $retention | toPrettyJson) }}
{{- end }}
{{- toYaml $files }}
{{- end }}

{{/*
One command of the setup Job as a container. Takes root, name, args, variables (the maps of NAME: value the chart sets),
settings, configuration (whether the command reads a configuration file) and authorities.
*/}}
{{- define "corfedo.setup.container" -}}
- name: {{ .name }}
  image: {{ include "corfedo.platform.image" .root }}
  imagePullPolicy: {{ .root.Values.image.platform.pullPolicy }}
  args:
    {{- toYaml .args | nindent 4 }}
  securityContext:
    allowPrivilegeEscalation: false
    capabilities:
      drop: [ALL]
  env:
    {{- include "corfedo.environment" (dict "owner" "setup" "variables" (concat .variables .settings.env) "extraEnv" .settings.extraEnv) | nindent 4 }}
  {{- with .settings.resources }}
  resources:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  volumeMounts:
    - name: secrets
      mountPath: {{ include "corfedo.platform.secretsPath" .root }}
      readOnly: true
    {{- if .configuration }}
    - name: configuration
      mountPath: {{ include "corfedo.setup.configurationPath" .root }}
      readOnly: true
    {{- end }}
    {{- if .authorities.name }}
    - name: certificate-authorities
      mountPath: /etc/corfedo/certificate-authorities
      readOnly: true
    {{- end }}
    {{- with .settings.extraVolumeMounts }}
    {{- toYaml . | nindent 4 }}
    {{- end }}
{{- end }}

{{/*
The arguments of the setup Job's migrate as setup.update selects them: migrate --rolling for Rolling, migrate for
Stopped. Takes root; returns a YAML list.
*/}}
{{- define "corfedo.setup.migrateArgs" -}}
{{- $update := (.root.Values.setup).update }}
{{- if kindIs "invalid" $update }}
{{- fail "setup.update is required: Rolling, or Stopped for a stopped update." }}
{{- else if not (has $update (list "Rolling" "Stopped")) }}
{{- fail (printf "setup.update is %s; it is Rolling, or Stopped for a stopped update." (quote (toString $update))) }}
{{- else if eq $update "Rolling" }}
{{- toYaml (list "migrate" "--rolling") }}
{{- else }}
{{- toYaml (list "migrate") }}
{{- end }}
{{- end }}

{{/*
The pod of the setup Job: migrate, artifact-storage configure and, with a serving policy, serving-policy configure, the
last one as the container and the ones before it as init containers. A failed command fails the pod, and the Job runs the
commands again from migrate in a new pod. Every command connects as the migrator login; migrate also receives the logins
each grant set goes to. Takes root, settings, files (the secret files) and configuration (the configuration files).
*/}}
{{- define "corfedo.setup.pod" -}}
{{- $root := .root }}
{{- $settings := .settings }}
{{- $authorities := $root.Values.certificateAuthorities | default dict }}
{{- $common := include "corfedo.operator.environment" (dict "root" $root "files" .files) | fromYaml }}
{{- $usernames := dict }}
{{- range $login := list "runtime" "authentication" "issuer" "validation" "webhooks" }}
{{- $_ := set $usernames $login (include "corfedo.database.username" (dict "root" $root "login" $login)) }}
{{- end }}
{{- $grants := dict
    "CORFEDO_Database__Grants__Runtime" $usernames.runtime
    "CORFEDO_Database__Grants__Authentication" (printf "%s,%s" $usernames.authentication $usernames.issuer)
    "CORFEDO_Database__Grants__OAuthIssuer" $usernames.issuer
    "CORFEDO_Database__Grants__OAuthValidation" $usernames.validation
    "CORFEDO_Database__Grants__Webhooks" $usernames.webhooks }}
{{- $commands := list (dict "name" "migrate" "args" (include "corfedo.setup.migrateArgs" (dict "root" $root) | fromYamlArray) "variables" (list $common $grants)) }}
{{- range $command := list "artifact-storage" "serving-policy" }}
{{- $file := printf "%s.json" $command }}
{{- if hasKey $.configuration $file }}
{{- $commands = append $commands (dict "name" (printf "%s-configure" $command) "configuration" true "variables" (list $common)
    "args" (list $command "configure" "--configuration" (printf "%s/%s" (include "corfedo.setup.configurationPath" $root) $file))) }}
{{- end }}
{{- end -}}
# The Job's podFailurePolicy requires Never.
restartPolicy: Never
serviceAccountName: {{ include "corfedo.fullname" $root }}-setup
automountServiceAccountToken: false
# Service variables of Services named after the release would fall under the CORFEDO_ configuration prefix.
enableServiceLinks: false
{{- with $root.Values.imagePullSecrets }}
imagePullSecrets:
  {{- toYaml . | nindent 2 }}
{{- end }}
# The user and group of the platform image; secret files are readable through the group.
securityContext:
  runAsNonRoot: true
  runAsUser: 10001
  runAsGroup: 10001
  fsGroup: 10001
  seccompProfile:
    type: RuntimeDefault
initContainers:
  {{- range $command := initial $commands }}
  {{- include "corfedo.setup.container" (merge (dict "root" $root "settings" $settings "authorities" $authorities) $command) | nindent 2 }}
  {{- end }}
containers:
  {{- include "corfedo.setup.container" (merge (dict "root" $root "settings" $settings "authorities" $authorities) (last $commands)) | nindent 2 }}
volumes:
  - name: secrets
    projected:
      defaultMode: 0440
      sources:
        {{- range $file := .files }}
        - secret:
            name: {{ $file.secret | quote }}
            items:
              - key: {{ $file.key | quote }}
                path: {{ $file.path | quote }}
        {{- end }}
  - name: configuration
    configMap:
      name: {{ include "corfedo.fullname" $root }}-setup
  {{- if $authorities.name }}
  - name: certificate-authorities
    configMap:
      name: {{ tpl $authorities.name $root | quote }}
      items:
        - key: {{ required "certificateAuthorities.key is required: the key of the ConfigMap that holds the certificates." $authorities.key | quote }}
          path: ca.crt
  {{- end }}
  {{- with $settings.extraVolumes }}
  {{- toYaml . | nindent 2 }}
  {{- end }}
{{- with $settings.nodeSelector }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with $settings.tolerations }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with $settings.affinity }}
affinity:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{/*
The pod template of the setup Job: the pod with its labels and annotations. Takes what corfedo.setup.pod takes.
*/}}
{{- define "corfedo.setup.podTemplate" -}}
metadata:
  labels:
    {{- merge (include "corfedo.selectorLabels" (dict "root" .root "component" "setup") | fromYaml) .settings.podLabels | toYaml | nindent 4 }}
  {{- with .settings.podAnnotations }}
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
spec:
  {{- include "corfedo.setup.pod" . | nindent 2 }}
{{- end }}
