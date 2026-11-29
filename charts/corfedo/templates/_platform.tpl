{{/*
The settings of one profile: the defaults of platform with the profile's own values (roles.<name>) over them. A scalar, the
strategy or a scheduling setting of the profile replaces the default, also when it is empty; maps merge key by key and the
extra lists are appended. env is the list of platform's map and the profile's, which the container's environment merges in
that order. A stop delay that is not set follows the profile's listeners, and a grace period that is not set follows the
delay. Takes root, name and shape; returns YAML. With own, those values stand in for a profile's, for a pod that is not a
profile's and has no connection budget.
*/}}
{{- define "corfedo.platform.settings" -}}
{{- $defaults := .root.Values.platform }}
{{- $own := dict }}
{{- $settings := dict }}
{{- if hasKey . "own" }}
{{- $own = .own | default dict }}
{{- else }}
{{- $own = index .root.Values.roles .name | default dict }}
{{- $_ := set $settings "maxConnections" (required (printf "roles.%s.maxConnections is required." .name) $own.maxConnections) }}
{{- end }}
{{- range $key := list "replicas" "strategy" "nodeSelector" "tolerations" "affinity" "topologySpreadConstraints" }}
{{- $value := index $defaults $key }}
{{- if and (hasKey $own $key) (not (kindIs "invalid" (index $own $key))) }}
{{- $value = index $own $key }}
{{- end }}
{{- $_ := set $settings $key $value }}
{{- end }}
{{- $listeners := .shape.listeners | default list }}
{{- $delay := 0 }}
{{- if not (kindIs "invalid" $own.preStopSeconds) }}
{{- $delay = int $own.preStopSeconds }}
{{- else if and $listeners (not (kindIs "invalid" $defaults.preStopSeconds)) }}
{{- $delay = int $defaults.preStopSeconds }}
{{- else if has "internal" $listeners }}
{{- /* Callers look the pods of a headless Service up every 30 seconds. */}}
{{- $delay = 35 }}
{{- else if $listeners }}
{{- $delay = 10 }}
{{- end }}
{{- /* The process's shutdown timeout is 25 seconds. */}}
{{- $shortest := add $delay 30 | int }}
{{- $grace := $shortest }}
{{- range $source := list $defaults $own }}
{{- if not (kindIs "invalid" $source.terminationGracePeriodSeconds) }}
{{- $grace = int $source.terminationGracePeriodSeconds }}
{{- end }}
{{- end }}
{{- if lt $grace $shortest }}
{{- fail (printf "The grace period of %s (terminationGracePeriodSeconds) is %d seconds; it must be at least %d: its stop delay (preStopSeconds) of %d seconds and 30 seconds for the process to shut down." .name $grace $shortest $delay) }}
{{- end }}
{{- $_ := set $settings "preStopSeconds" $delay }}
{{- $_ := set $settings "terminationGracePeriodSeconds" $grace }}
{{- range $key := list "resources" "podAnnotations" "podLabels" }}
{{- $_ := set $settings $key (merge (deepCopy (index $own $key | default dict)) (index $defaults $key | default dict)) }}
{{- end }}
{{- $_ := set $settings "serviceAccountAnnotations" (merge (deepCopy (($own.serviceAccount).annotations | default dict)) (($defaults.serviceAccount).annotations | default dict)) }}
{{- $env := list }}
{{- range $source := list $defaults.env $own.env }}
{{- $variables := dict }}
{{- range $variable, $value := $source }}
{{- $_ := set $variables $variable (toString $value) }}
{{- end }}
{{- $env = append $env $variables }}
{{- end }}
{{- $_ := set $settings "env" $env }}
{{- range $key := list "extraEnv" "extraVolumes" "extraVolumeMounts" }}
{{- $_ := set $settings $key (concat (index $defaults $key | default list) (index $own $key | default list)) }}
{{- end }}
{{- toYaml $settings }}
{{- end }}

{{/* The directory a profile's secret files are mounted in. */}}
{{- define "corfedo.platform.secretsPath" -}}/etc/corfedo/secrets{{- end }}

{{/*
The secret files of one profile: for each, the setting that names it, its path below the secrets directory and the Secret
and key it comes from. Takes root, name and shape; returns YAML with the list under files.
*/}}
{{- define "corfedo.platform.secretFiles" -}}
{{- $root := .root }}
{{- $shape := .shape }}
{{- $values := $root.Values }}
{{- $installation := include "corfedo.installationSecrets" $root | fromYaml }}
{{- $files := list }}
{{- range $connection, $login := $shape.logins }}
{{- $files = append $files (dict "setting" (printf "Database__PasswordFiles__%s" $connection) "path" (printf "database/%s" $login)
    "value" (printf "database.logins.%s.password" $login) "reference" (index $values.database.logins $login).password) }}
{{- end }}
{{- if eq ($shape.oauth | default "") "keySet" }}
{{- $files = append $files (dict "setting" "Identity__OAuth__KeySetFile" "path" "oauth/keys.json"
    "value" "secrets.oauth.keySet" "reference" $installation.keySet) }}
{{- else if eq ($shape.oauth | default "") "verificationKeySet" }}
{{- $files = append $files (dict "setting" "Identity__OAuth__VerificationKeySetFile" "path" "oauth/verification.json"
    "value" "secrets.oauth.verificationKeySet" "reference" $installation.verificationKeySet) }}
{{- end }}
{{- if $shape.setupSecret }}
{{- $files = append $files (dict "setting" "Access__Setup__SecretFile" "path" "setup/secret"
    "value" "secrets.setup" "reference" $installation.setup) }}
{{- if ($values.keycloak).enabled }}
{{- /* The Secret key Keycloak's realm import takes the client's secret from. */}}
{{- $files = append $files (dict "setting" "Access__Setup__BundledProvider__ClientSecretFile" "path" "keycloak/client-secret"
    "value" "keycloak.client.secret" "reference" ($values.keycloak.client).secret) }}
{{- end }}
{{- end }}
{{- if and $shape.storage ($values.storage.s3.credentials).name }}
{{- $files = append $files (dict "setting" "Storage__S3__CredentialsFile" "path" "storage/credentials.json"
    "value" "storage.s3.credentials" "reference" $values.storage.s3.credentials) }}
{{- end }}
{{- $held := $shape.appSecrets | default list }}
{{- if $shape.apps }}
{{- range $index, $app := (($values.integrations).slack).apps }}
{{- $setting := printf "Integrations__Slack__Apps__%d" $index }}
{{- $value := printf "integrations.slack.apps[%d]" $index }}
{{- if has "slackClientSecret" $held }}
{{- $files = append $files (dict "setting" (printf "%s__ClientSecretFile" $setting) "path" (printf "slack/%d/client-secret" $index)
    "value" (printf "%s.clientSecret" $value) "reference" $app.clientSecret) }}
{{- end }}
{{- if has "slackSigningSecret" $held }}
{{- $files = append $files (dict "setting" (printf "%s__SigningSecretFile" $setting) "path" (printf "slack/%d/signing-secret" $index)
    "value" (printf "%s.signingSecret" $value) "reference" $app.signingSecret) }}
{{- end }}
{{- end }}
{{- if has "teamsCredential" $held }}
{{- range $index, $app := (($values.integrations).teams).apps }}
{{- $setting := printf "Integrations__Teams__Apps__%d" $index }}
{{- $value := printf "integrations.teams.apps[%d]" $index }}
{{- if eq (empty $app.clientSecret) (empty $app.certificate) }}
{{- fail (printf "%s requires one of clientSecret and certificate." $value) }}
{{- end }}
{{- if and $app.certificatePassword (not $app.certificate) }}
{{- fail (printf "%s.certificatePassword belongs to a certificate." $value) }}
{{- end }}
{{- with $app.clientSecret }}
{{- $files = append $files (dict "setting" (printf "%s__ClientSecretFile" $setting) "path" (printf "teams/%d/client-secret" $index)
    "value" (printf "%s.clientSecret" $value) "reference" .) }}
{{- end }}
{{- with $app.certificate }}
{{- $files = append $files (dict "setting" (printf "%s__CertificateFile" $setting) "path" (printf "teams/%d/certificate" $index)
    "value" (printf "%s.certificate" $value) "reference" .) }}
{{- end }}
{{- with $app.certificatePassword }}
{{- $files = append $files (dict "setting" (printf "%s__CertificatePasswordFile" $setting) "path" (printf "teams/%d/certificate-password" $index)
    "value" (printf "%s.certificatePassword" $value) "reference" .) }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- $resolved := list }}
{{- range $file := $files }}
{{- $reference := $file.reference | default dict }}
{{- $resolved = append $resolved (dict "setting" $file.setting "path" $file.path
    "secret" (tpl (required (printf "%s.name is required: the name of an existing Secret." $file.value) $reference.name) $root)
    "key" (required (printf "%s.key is required: the key of the Secret that holds the value." $file.value) $reference.key | toString)) }}
{{- end }}
{{- toYaml (dict "files" $resolved) }}
{{- end }}

{{/*
The public addressing a process is given, as setting: value under Hosting: the mode with its origin or base domain, the
reserved names and, with trustedProxies, the proxies the ingress forwards from. Takes root and trustedProxies.
*/}}
{{- define "corfedo.platform.hosting" -}}
{{- $hosting := .root.Values.hosting }}
{{- $env := dict }}
{{- $mode := $hosting.mode | default "" }}
{{- if eq $mode "SingleTenant" }}
{{- if or $hosting.baseDomain $hosting.port $hosting.finderOrigin }}
{{- fail "hosting.mode SingleTenant takes only hosting.publicOrigin; hosting.baseDomain, hosting.port and hosting.finderOrigin belong to MultiTenant." }}
{{- end }}
{{- $_ := set $env "Hosting__PublicOrigin" (required "hosting.publicOrigin is required with hosting.mode SingleTenant: the HTTPS origin of the workspace." $hosting.publicOrigin) }}
{{- else if eq $mode "MultiTenant" }}
{{- if $hosting.publicOrigin }}
{{- fail "hosting.mode MultiTenant derives workspace origins from hosting.baseDomain; hosting.publicOrigin belongs to SingleTenant." }}
{{- end }}
{{- $_ := set $env "Hosting__BaseDomain" (required "hosting.baseDomain is required with hosting.mode MultiTenant." $hosting.baseDomain) }}
{{- $_ := set $env "Hosting__FinderOrigin" (required "hosting.finderOrigin is required with hosting.mode MultiTenant: the HTTPS origin of the workspace finder." $hosting.finderOrigin) }}
{{- with $hosting.port }}
{{- $_ := set $env "Hosting__Port" (toString .) }}
{{- end }}
{{- else }}
{{- fail "hosting.mode is required: SingleTenant or MultiTenant." }}
{{- end }}
{{- $_ := set $env "Hosting__Mode" $mode }}
{{- range $index, $slug := $hosting.reservedSlugs }}
{{- $_ := set $env (printf "Hosting__ReservedSlugs__%d" $index) $slug }}
{{- end }}
{{- if .trustedProxies }}
{{- if not $hosting.trustedProxies }}
{{- fail "hosting.trustedProxies is required: the addresses or networks the ingress forwards requests from." }}
{{- end }}
{{- range $index, $proxy := $hosting.trustedProxies }}
{{- $_ := set $env (printf "Hosting__TrustedProxies__%d" $index) $proxy }}
{{- end }}
{{- end }}
{{- toYaml $env }}
{{- end }}

{{/*
The variables the chart sets for one profile, as NAME: value: its CORFEDO_ configuration and, with certificateAuthorities,
SSL_CERT_FILE. Takes root, name, shape, settings and files.
*/}}
{{- define "corfedo.platform.environment" -}}
{{- $root := .root }}
{{- $shape := .shape }}
{{- $values := $root.Values }}
{{- $env := dict }}
{{- $_ := set $env "Invocation__MaximumUnaryLifetime" (required "invocation.maximumUnaryLifetime is required." $values.invocation.maximumUnaryLifetime) }}
{{- $_ := set $env "Database__MaxConnections" (toString .settings.maxConnections) }}
{{- range $connection, $login := $shape.logins }}
{{- $_ := set $env (printf "ConnectionStrings__%s" $connection) (include "corfedo.connectionString" (dict "root" $root "login" $login)) }}
{{- end }}
{{- range $file := .files }}
{{- $_ := set $env $file.setting (printf "%s/%s" (include "corfedo.platform.secretsPath" $root) $file.path) }}
{{- end }}
{{- if $shape.keyDirectory }}
{{- $_ := set $env "Secrets__KeyDirectory" "/etc/corfedo/keys" }}
{{- end }}
{{- if and $shape.setupSecret ($values.keycloak).enabled }}
{{- $_ := set $env "Access__Setup__BundledProvider__Issuer" (include "corfedo.keycloak.addresses" $root | fromYaml).issuer }}
{{- $_ := set $env "Access__Setup__BundledProvider__ClientId" (include "corfedo.keycloak.realm" $root | fromYaml).client }}
{{- end }}
{{- if $shape.issuerEgress }}
{{- $mode := ($values.issuerEgress).mode | default "" }}
{{- if not (has $mode (list "" "Strict" "AllowPrivateNetwork")) }}
{{- fail (printf "issuerEgress.mode is %s; it is Strict, AllowPrivateNetwork or empty for the platform's default." $mode) }}
{{- end }}
{{- with $mode }}
{{- $_ := set $env "Identity__IssuerEgress__Mode" . }}
{{- end }}
{{- end }}
{{- if eq ($shape.oauth | default "") "keySet" }}
{{- $_ := set $env "Identity__OAuth__ClientMetadata__Enabled" (toString $values.oauth.clientMetadata.enabled) }}
{{- end }}
{{- if $shape.workload }}
{{- $_ := set $env "Workload__TrustDomain" (required "workload.trustDomain is required: the trust domain of the workload certificates." $values.workload.trustDomain) }}
{{- $_ := set $env "Workload__CertificateAuthorities" "/etc/corfedo/workload/ca.crt" }}
{{- $_ := set $env "Workload__Certificate" "/etc/corfedo/workload/tls.crt" }}
{{- $_ := set $env "Workload__Key" "/etc/corfedo/workload/tls.key" }}
{{- end }}
{{- if has "internal" ($shape.listeners | default list) }}
{{- $_ := set $env "Kestrel__Endpoints__internal__Url" "https://+:8443" }}
{{- end }}
{{- if has "engine" ($shape.listeners | default list) }}
{{- $_ := set $env "Kestrel__Endpoints__engine__Url" "https://+:8444" }}
{{- end }}
{{- range $callee := $shape.calls }}
{{- $_ := set $env (printf "Workload__Addresses__%s" $callee) (printf "dns:///%s:8443" (include "corfedo.platform.host" (dict "root" $root "name" $callee))) }}
{{- end }}
{{- if $shape.hosting }}
{{- $_ := merge $env (include "corfedo.platform.hosting" (dict "root" $root "trustedProxies" $shape.trustedProxies) | fromYaml) }}
{{- end }}
{{- if $shape.storage }}
{{- $storage := $values.storage }}
{{- $_ := set $env "Storage__Driver" "S3" }}
{{- $_ := set $env "Storage__S3__Bucket" (required "storage.s3.bucket is required." $storage.s3.bucket) }}
{{- $_ := set $env "Storage__S3__Region" (required "storage.s3.region is required." $storage.s3.region) }}
{{- with $storage.s3.prefix }}
{{- $_ := set $env "Storage__S3__Prefix" . }}
{{- end }}
{{- with $storage.s3.serviceUrl }}
{{- $_ := set $env "Storage__S3__ServiceUrl" . }}
{{- end }}
{{- if $storage.s3.forcePathStyle }}
{{- $_ := set $env "Storage__S3__ForcePathStyle" "true" }}
{{- end }}
{{- end }}
{{- if $shape.apps }}
{{- range $index, $app := (($values.integrations).slack).apps }}
{{- $setting := printf "Integrations__Slack__Apps__%d" $index }}
{{- $value := printf "integrations.slack.apps[%d]" $index }}
{{- if or (not (kindIs "string" $app.clientId)) (empty $app.clientId) }}
{{- fail (printf "%s.clientId is required, as a quoted string." $value) }}
{{- end }}
{{- $_ := set $env (printf "%s__SlackAppId" $setting) (required (printf "%s.slackAppId is required." $value) $app.slackAppId) }}
{{- $_ := set $env (printf "%s__ClientId" $setting) $app.clientId }}
{{- with $app.name }}
{{- $_ := set $env (printf "%s__Name" $setting) . }}
{{- end }}
{{- end }}
{{- range $index, $app := (($values.integrations).teams).apps }}
{{- $setting := printf "Integrations__Teams__Apps__%d" $index }}
{{- $value := printf "integrations.teams.apps[%d]" $index }}
{{- $_ := set $env (printf "%s__ApplicationId" $setting) (required (printf "%s.applicationId is required." $value) $app.applicationId) }}
{{- $_ := set $env (printf "%s__TenantId" $setting) (required (printf "%s.tenantId is required: the home tenant." $value) $app.tenantId) }}
{{- with $app.name }}
{{- $_ := set $env (printf "%s__Name" $setting) . }}
{{- end }}
{{- end }}
{{- end }}
{{- $named := dict }}
{{- range $setting, $value := $env }}
{{- $_ := set $named (printf "CORFEDO_%s" $setting) $value }}
{{- end }}
{{- if ($values.certificateAuthorities).name }}
{{- $_ := set $named "SSL_CERT_FILE" "/etc/corfedo/certificate-authorities/ca.crt" }}
{{- end }}
{{- toYaml $named }}
{{- end }}
