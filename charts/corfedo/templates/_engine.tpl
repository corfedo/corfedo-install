{{- define "corfedo.engine.image" -}}
{{- $image := .Values.image.engine }}
{{- $repository := required "image.engine.repository is required: the engine image." $image.repository }}
{{- if not (or $image.tag $image.digest) }}
{{- fail "image.engine.tag or image.engine.digest is required." }}
{{- end }}
{{- $repository }}{{ with $image.tag }}:{{ . }}{{ end }}{{ with $image.digest }}@{{ . }}{{ end }}
{{- end }}

{{/* The port of a search node's listener, of its pool's Service and of the endpoint the node advertises. */}}
{{- define "corfedo.engine.searchPort" -}}
8443
{{- end }}

{{/*
The profiles whose pods call the search nodes' listener: a node accepts their SPIFFE IDs (CORFEDO_GATEWAY_IDS), and the
search pods' NetworkPolicy admits their pods. Returns a YAML list.
*/}}
{{- define "corfedo.engine.searchCallers" -}}
- gateway
{{- end }}

{{/*
Decimal digits without their leading zeros, which a conversion to a number reads as the prefix of an octal number. Takes the
digits.
*/}}
{{- define "corfedo.digits" -}}
{{- regexReplaceAll "^0+([0-9])" . "${1}" }}
{{- end }}

{{/*
A number of bytes as a decimal integer, converted exactly. Takes value, a whole number of bytes or a Kubernetes quantity with
a binary (Ki, Mi, Gi, Ti, Pi) or decimal (k, M, G, T, P) suffix, and name, the value's path for messages. A value that is not
a whole number of bytes is refused, and so is a value that is not below 2^53 bytes: a YAML number and the arithmetic of the
templates are exact below that.
*/}}
{{- define "corfedo.bytes" -}}
{{- $value := .value }}
{{- if or (kindIs "invalid" $value) (and (kindIs "string" $value) (empty $value)) }}
{{- fail (printf "%s is required: a number of bytes or a quantity such as 4Gi." .name) }}
{{- end }}
{{- $limit := 9007199254740992 }}
{{- $large := printf "%s is %s; a size must be below 8Pi (2^53 bytes), up to which the chart computes exactly." .name (toString $value | quote) }}
{{- $text := toString $value }}
{{- if or (kindIs "float64" $value) (kindIs "int64" $value) (kindIs "int" $value) }}
{{- if ge (float64 $value) (float64 $limit) }}
{{- fail $large }}
{{- end }}
{{- /* A number prints with an exponent from a million on. */}}
{{- if and (ge (float64 $value) 0.0) (eq (float64 $value) (floor $value)) }}
{{- $text = int64 $value | toString }}
{{- end }}
{{- end }}
{{- if not (regexMatch "^[0-9]+(\\.[0-9]{1,18})?(k|M|G|T|P|Ki|Mi|Gi|Ti|Pi)?$" $text) }}
{{- fail (printf "%s is %s; it must be a number of bytes or a quantity with at most 18 decimal places and the suffix Ki, Mi, Gi, Ti, Pi, k, M, G, T or P." .name (quote $text)) }}
{{- end }}
{{- $factors := dict "" 1 "k" 1000 "M" 1000000 "G" 1000000000 "T" 1000000000000 "P" 1000000000000000
    "Ki" 1024 "Mi" 1048576 "Gi" 1073741824 "Ti" 1099511627776 "Pi" 1125899906842624 }}
{{- $suffix := regexFind "[A-Za-z]+$" $text }}
{{- $factor := index $factors $suffix }}
{{- $parts := trimSuffix $suffix $text | splitList "." }}
{{- $whole := include "corfedo.digits" (first $parts) }}
{{- $fraction := "" }}
{{- if gt (len $parts) 1 }}
{{- $fraction = regexReplaceAll "0+$" (last $parts) "" }}
{{- end }}
{{- /*
The fraction's bytes are its digits times the factor, divided by ten once per digit: by a ten of the factor, or by a two of
the factor and a five of the digits. Neither product leaves the integers.
*/}}
{{- $numerator := include "corfedo.digits" $fraction | int64 }}
{{- $scale := $factor }}
{{- range until (len $fraction) }}
{{- if eq (mod $scale 10) 0 }}
{{- $scale = div $scale 10 }}
{{- else if and (eq (mod $scale 2) 0) (eq (mod $numerator 5) 0) }}
{{- $scale = div $scale 2 }}
{{- $numerator = div $numerator 5 }}
{{- else }}
{{- fail (printf "%s is %s, which is not a whole number of bytes." $.name (quote $text)) }}
{{- end }}
{{- end }}
{{- if or (gt (len $whole) 16) (gt (int64 $whole) (div $limit $factor)) }}
{{- fail $large }}
{{- end }}
{{- $bytes := add (mul (int64 $whole) $factor) (mul $numerator $scale) }}
{{- if ge $bytes $limit }}
{{- fail $large }}
{{- end }}
{{- $bytes }}
{{- end }}

{{/*
A whole number as a decimal integer. Takes value, name, the value's path for messages, and optionally min, the least value
that is accepted, and with it max, the greatest.
*/}}
{{- define "corfedo.engine.number" -}}
{{- $value := .value }}
{{- $text := toString $value }}
{{- if and (or (kindIs "float64" $value) (kindIs "int64" $value) (kindIs "int" $value)) (eq (float64 $value) (floor $value)) }}
{{- $text = int64 $value | toString }}
{{- end }}
{{- if or (kindIs "invalid" $value) (not (regexMatch "^[0-9]+$" $text)) }}
{{- fail (printf "%s is required: a whole number." .name) }}
{{- end }}
{{- $text = include "corfedo.digits" $text }}
{{- if hasKey . "max" }}
{{- /* More digits than a conversion reads exactly are above every maximum. */}}
{{- if or (gt (len $text) 16) (lt (int64 $text) (int64 .min)) (gt (int64 $text) (int64 .max)) }}
{{- fail (printf "%s is %s; it must be between %d and %d." .name $text .min .max) }}
{{- end }}
{{- else if and (hasKey . "min") (lt (int64 $text) (int64 .min)) }}
{{- fail (printf "%s is %s; it must be at least %d." .name $text .min) }}
{{- end }}
{{- $text }}
{{- end }}

{{/*
A variable of env that the engine reads as an unsigned number, read the way the engine reads it: decimal digits, which may
follow a plus sign and start with zeros, and an empty value as a variable that is not set. Takes env, variable, default,
max, optionally min, the least value the engine accepts, and path, the pool's.
*/}}
{{- define "corfedo.engine.envNumber" -}}
{{- $text := index .env .variable | default "" | toString }}
{{- if not $text }}
{{- .default }}
{{- else }}
{{- $digits := include "corfedo.digits" (trimPrefix "+" $text) }}
{{- $range := printf "of at most %d" .max }}
{{- if hasKey . "min" }}
{{- $range = printf "from %d to %d" .min .max }}
{{- end }}
{{- if or (not (regexMatch "^\\+?[0-9]+$" $text)) (gt (len $digits) 16) (lt (int64 $digits) (int64 (.min | default 0))) (gt (int64 $digits) (int64 .max)) }}
{{- fail (printf "%s: env sets %s to %s; the engine reads a decimal integer %s." .path .variable (quote $text) $range) }}
{{- end }}
{{- $digits }}
{{- end }}
{{- end }}

{{/*
The variables the chart owns for one kind of engine node, whether or not a render sets them, each with what the chart sets
it from: a value's path, a key of the pool's settings (written with a leading dot) or a description. The chart also owns
every variable of a storage backend (CORFEDO_STORAGE_). Takes kind; returns YAML.
*/}}
{{- define "corfedo.engine.reserved" -}}
{{- $certificate := "the pod's certificate, which workload.issuerRef issues" }}
{{- $reserved := dict
    "CORFEDO_PLATFORM_ENDPOINT" "the address of the release's control profile"
    "CORFEDO_IDENTITY_CERTIFICATE" $certificate
    "CORFEDO_IDENTITY_KEY" $certificate
    "CORFEDO_TRUST_BUNDLE" "workload.trustBundle"
    "CORFEDO_CONTROL_IDS" "workload.trustDomain"
    "CORFEDO_DATA_DIR" "the mount path of the pod's volume"
    "CORFEDO_STORAGE_SHARED_BUCKET" "storage.s3.bucket"
    "CORFEDO_STORAGE_SHARED_PREFIX" "storage.s3.prefix"
    "CORFEDO_STORAGE_SHARED_REGION" "storage.s3.region"
    "CORFEDO_STORAGE_SHARED_ENDPOINT" "storage.s3.serviceUrl"
    "CORFEDO_STORAGE_SHARED_FORCE_PATH_STYLE" "storage.s3.forcePathStyle"
    "CORFEDO_STORAGE_SHARED_CREDENTIALS_FILE" (printf "%s.storageCredentials" .kind)
    "SSL_CERT_FILE" "certificateAuthorities"
    "SSL_CERT_DIR" "certificateAuthorities" }}
{{- if eq .kind "search" }}
{{- $reserved = merge $reserved (dict
    "POD_NAME" "the pod's name"
    "CORFEDO_LISTEN" "the port of the pool's Service"
    "CORFEDO_ADVERTISED_ENDPOINT" "the pod's address under the pool's Service"
    "CORFEDO_GATEWAY_IDS" "workload.trustDomain"
    "CORFEDO_ZONE" ".zone"
    "CORFEDO_LOADS" ".loads"
    "CORFEDO_TRANSFER_BYTES" ".transfer"
    "CORFEDO_MAX_MEMORY_BYTES" ".maxMemory"
    "CORFEDO_MAX_DISK_BYTES" ".maxDisk"
    "CORFEDO_MAX_ASSIGNMENTS" ".maxAssignments"
    "CORFEDO_COMPUTE_SLOTS" ".computeSlots") }}
{{- else }}
{{- $reserved = merge $reserved (dict
    "CORFEDO_SLOTS" ".slots"
    "CORFEDO_MAX_BUILD_MEMORY_BYTES" ".maxBuildMemory"
    "CORFEDO_GIT_TIMEOUT_MS" ".gitTimeoutSeconds"
    "CORFEDO_GIT_CA_BUNDLE" "certificateAuthorities"
    "CORFEDO_REPOSITORY_CACHE_MAX_BYTES" ".repositoryCache"
    "CORFEDO_REPOSITORY_CACHE_MIN_FREE_DISK_BYTES" ".repositoryCache"
    "CORFEDO_REPOSITORY_CACHE_MAX_IDLE_HOURS" ".repositoryCache") }}
{{- end }}
{{- toYaml $reserved }}
{{- end }}

{{/*
The name of a pool's StatefulSet, which is also the name of a search pool's Service and the prefix of the pool's pod names.
Takes root, kind (search or indexer) and pool.
*/}}
{{- define "corfedo.engine.poolName" -}}
{{- $name := printf "%s-%s-%s" (include "corfedo.fullname" .root) .kind .pool }}
{{- if not (regexMatch "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$" .pool) }}
{{- fail (printf "%s.pools.%s: a pool name consists of lower case letters, digits and hyphens, and starts and ends with a letter or digit." .kind .pool) }}
{{- end }}
{{- /* A pod's controller-revision-hash label holds the StatefulSet's name and an 11-character suffix in 63 characters. */}}
{{- if gt (len $name) 52 }}
{{- fail (printf "%s.pools.%s: the StatefulSet name %s has %d characters and at most 52 fit; shorten the pool's name or fullnameOverride." .kind .pool $name (len $name)) }}
{{- end }}
{{- $name }}
{{- end }}

{{/* The labels a pool's StatefulSet selects its pods by. Takes root, kind and pool. */}}
{{- define "corfedo.engine.poolLabels" -}}
{{ include "corfedo.engine.podLabels" . }}
corfedo.ai/pool: {{ .pool | quote }}
{{- end }}

{{/*
The settings of one pool of engine nodes: the defaults of its kind (search or indexer) with the pool's own values
(<kind>.pools.<pool>) over them. A scalar, the update strategy, a scheduling setting, a key of volume or the repository cache
of the pool replaces the default, also when it is empty; the maps (resources, env, podAnnotations, podLabels) merge key by
key. A pool's null leaves the default in place, except for the byte limits the chart derives (maxMemory, maxDisk,
maxBuildMemory): there it replaces a value of the kind, and the limit follows the pool's own memory limit or volume. A
variable of env that the chart owns and a grace period that does not cover the node's stop are refused. Takes root, kind
and pool; returns YAML.
*/}}
{{- define "corfedo.engine.settings" -}}
{{- $kind := .kind }}
{{- $defaults := index .root.Values $kind }}
{{- $own := index $defaults.pools .pool | default dict }}
{{- $path := printf "%s.pools.%s" $kind .pool }}
{{- if hasKey $own "serviceAccount" }}
{{- fail (printf "%s.serviceAccount: the pools of %s share one ServiceAccount; set %s.serviceAccount." $path $kind $kind) }}
{{- end }}
{{- $settings := dict }}
{{- $replaced := list "replicas" "updateStrategy" "terminationGracePeriodSeconds" "nodeSelector" "tolerations" "affinity" "topologySpreadConstraints" }}
{{- if eq $kind "search" }}
{{- $replaced = concat $replaced (list "zone" "loads" "transfer" "maxMemory" "maxDisk" "maxAssignments" "computeSlots") }}
{{- else }}
{{- $replaced = concat $replaced (list "slots" "maxBuildMemory" "gitTimeoutSeconds" "repositoryCache") }}
{{- end }}
{{- $derived := list "maxMemory" "maxDisk" "maxBuildMemory" }}
{{- range $key := $replaced }}
{{- $value := index $defaults $key }}
{{- if and (hasKey $own $key) (or (has $key $derived) (not (kindIs "invalid" (index $own $key)))) }}
{{- $value = index $own $key }}
{{- end }}
{{- $_ := set $settings $key $value }}
{{- end }}
{{- $volume := dict }}
{{- $ownVolume := $own.volume | default dict }}
{{- range $key := list "storageClassName" "size" "annotations" }}
{{- $value := index ($defaults.volume | default dict) $key }}
{{- if and (hasKey $ownVolume $key) (not (kindIs "invalid" (index $ownVolume $key))) }}
{{- $value = index $ownVolume $key }}
{{- end }}
{{- $_ := set $volume $key $value }}
{{- end }}
{{- $_ := set $settings "volume" $volume }}
{{- range $key := list "resources" "podAnnotations" "podLabels" }}
{{- $_ := set $settings $key (merge (deepCopy (index $own $key | default dict)) (index $defaults $key | default dict)) }}
{{- end }}
{{- $reserved := include "corfedo.engine.reserved" (dict "kind" $kind) | fromYaml }}
{{- $env := dict }}
{{- range $source := list (dict "path" $kind "env" $defaults.env) (dict "path" $path "env" $own.env) }}
{{- range $variable, $value := $source.env }}
{{- $key := include "corfedo.environment.key" $variable }}
{{- $from := index $reserved $key | default "" }}
{{- if and (not $from) (hasPrefix "CORFEDO_STORAGE_" $key) }}
{{- $from = "storage.s3" }}
{{- end }}
{{- if $from }}
{{- /* A key of the pool's settings is named where env set the variable: in the pool or in the defaults of its kind. */}}
{{- fail (printf "%s.env sets %s; the chart sets that variable from %s." $source.path $variable (hasPrefix "." $from | ternary (printf "%s%s" $source.path $from) $from)) }}
{{- end }}
{{- /* A number prints with an exponent from a million on, which the engine does not read. */}}
{{- if and (kindIs "float64" $value) (eq $value (floor $value)) }}
{{- $value = int64 $value }}
{{- end }}
{{- $_ := set $env $variable (toString $value) }}
{{- end }}
{{- end }}
{{- $_ := set $settings "env" $env }}
{{- $grace := include "corfedo.engine.number" (dict "value" $settings.terminationGracePeriodSeconds "name" (printf "%s.terminationGracePeriodSeconds" $path)) | int64 }}
{{- /* A call to Control that is running when the stop begins ends within the request timeout, before the node's stop sequence starts. */}}
{{- $timeout := include "corfedo.engine.envNumber" (dict "env" $env "variable" "CORFEDO_RPC_TIMEOUT_MS" "default" 15000 "min" 10 "max" 60000 "path" $path) | int64 }}
{{- /* The engine checks the shutdown grace in both roles; an indexer's stop alone waits for it. */}}
{{- $shutdown := include "corfedo.engine.envNumber" (dict "env" $env "variable" "CORFEDO_SHUTDOWN_MS" "default" 10000 "min" 100 "max" 300000 "path" $path) | int64 }}
{{- if eq $kind "search" }}
{{- /* Then the node tells Control within the same timeout and waits for the running requests, whose deadline is at most 60 seconds. */}}
{{- $stop := div (add (mul 2 $timeout) 60000) 1000 }}
{{- if le $grace $stop }}
{{- fail (printf "%s.terminationGracePeriodSeconds is %d; it must be above %d: two calls to Control (CORFEDO_RPC_TIMEOUT_MS, %d ms each), the one that is running when the stop begins and the one that tells Control of the stop, and the longest request deadline of 60 seconds." $path $grace $stop $timeout) }}
{{- end }}
{{- else }}
{{- /* Then the indexer ends or cancels its builds within its shutdown grace. */}}
{{- $stop := div (add $timeout $shutdown) 1000 }}
{{- if le $grace $stop }}
{{- fail (printf "%s.terminationGracePeriodSeconds is %d; it must be above %d: a call to Control that is running when the stop begins (CORFEDO_RPC_TIMEOUT_MS, %d ms) and the indexer's shutdown grace (CORFEDO_SHUTDOWN_MS, %d ms)." $path $grace $stop $timeout $shutdown) }}
{{- end }}
{{- end }}
{{- $_ := set $settings "terminationGracePeriodSeconds" $grace }}
{{- toYaml $settings }}
{{- end }}

{{/*
The number of search nodes of the release: the replicas of its search pools together. Takes root.
*/}}
{{- define "corfedo.engine.searchNodes" -}}
{{- $nodes := 0 }}
{{- range $pool, $own := .root.Values.search.pools | default dict }}
{{- if not (kindIs "invalid" $own) }}
{{- $replicas := (include "corfedo.engine.settings" (dict "root" $.root "kind" "search" "pool" $pool) | fromYaml).replicas }}
{{- $nodes = add $nodes (include "corfedo.engine.number" (dict "value" $replicas "name" (printf "search.pools.%s.replicas" $pool)) | int64) }}
{{- end }}
{{- end }}
{{- $nodes }}
{{- end }}

{{/*
The Secret and key of the storage credentials of one kind of engine node (<kind>.storageCredentials), or nothing when the
reference has no name and the node uses its pod's identity. Takes root and kind; returns YAML.
*/}}
{{- define "corfedo.engine.storageCredentials" -}}
{{- $reference := (index .root.Values .kind).storageCredentials | default dict }}
{{- if $reference.name }}
{{- toYaml (dict "secret" (tpl $reference.name .root)
    "key" (required (printf "%s.storageCredentials.key is required: the key of the Secret that holds the value." .kind) $reference.key | toString)) }}
{{- end }}
{{- end }}

{{/*
The variables the chart sets for the nodes of one pool, as NAME: value: the engine's CORFEDO_ configuration and, with
certificateAuthorities, the variables that name them. The engine refuses a CORFEDO_ variable its role does not read, so
each kind receives only its own. A byte limit without a value follows the pod: a search node's memory envelope and an
indexer's working memory are three quarters of the container's memory limit, a search node's artifact cache is four fifths
of the volume, and an indexer's repository cache holds at most half of the volume and keeps a quarter of it free. Refused
are a memory envelope without a value and without a memory limit, one that is not below the limit, disk use beyond the
volume, and a value below what the engine starts with. Takes root, kind, pool, name (the StatefulSet's), settings and
credentials.
*/}}
{{- define "corfedo.engine.environment" -}}
{{- $root := .root }}
{{- $values := $root.Values }}
{{- $settings := .settings }}
{{- $path := printf "%s.pools.%s" .kind .pool }}
{{- $trustDomain := required "workload.trustDomain is required: the trust domain of the workload certificates." $values.workload.trustDomain }}
{{- $s3 := $values.storage.s3 }}
{{- $env := dict
    "PLATFORM_ENDPOINT" (printf "https://%s:8444" (include "corfedo.platform.host" (dict "root" $root "name" "control")))
    "IDENTITY_CERTIFICATE" "/etc/corfedo/identity/tls.crt"
    "IDENTITY_KEY" "/etc/corfedo/identity/tls.key"
    "TRUST_BUNDLE" "/etc/corfedo/trust/ca.crt"
    "CONTROL_IDS" (printf "spiffe://%s/profile/control" $trustDomain)
    "DATA_DIR" (printf "/var/lib/corfedo/%s" .kind)
    "STORAGE_BACKENDS" "shared"
    "STORAGE_SHARED_KIND" "s3"
    "STORAGE_SHARED_BUCKET" (required "storage.s3.bucket is required." $s3.bucket)
    "STORAGE_SHARED_REGION" (required "storage.s3.region is required." $s3.region) }}
{{- with $s3.prefix }}
{{- $_ := set $env "STORAGE_SHARED_PREFIX" . }}
{{- end }}
{{- with $s3.serviceUrl }}
{{- if not (hasPrefix "https://" .) }}
{{- fail "storage.s3.serviceUrl must be an HTTPS address: search nodes and indexers refuse a plain HTTP endpoint." }}
{{- end }}
{{- $_ := set $env "STORAGE_SHARED_ENDPOINT" . }}
{{- end }}
{{- if $s3.forcePathStyle }}
{{- $_ := set $env "STORAGE_SHARED_FORCE_PATH_STYLE" "true" }}
{{- end }}
{{- if .credentials }}
{{- $_ := set $env "STORAGE_SHARED_CREDENTIALS_FILE" (printf "%s/storage/credentials.json" (include "corfedo.platform.secretsPath" $root)) }}
{{- end }}
{{- $limit := 0 }}
{{- with (($settings.resources).limits).memory }}
{{- $limit = include "corfedo.bytes" (dict "value" . "name" (printf "%s.resources.limits.memory" $path)) | int64 }}
{{- end }}
{{- $volume := include "corfedo.bytes" (dict "value" ($settings.volume).size "name" (printf "%s.volume.size" $path)) | int64 }}
{{- if eq .kind "search" }}
{{- $port := include "corfedo.engine.searchPort" . }}
{{- $transfer := include "corfedo.bytes" (dict "value" $settings.transfer "name" (printf "%s.transfer" $path)) | int64 }}
{{- if or (lt $transfer 1) (gt $transfer 4294967296) }}
{{- fail (printf "%s.transfer (%d bytes) must be between 1 byte and 4Gi (4294967296 bytes)." $path $transfer) }}
{{- end }}
{{- $memory := 0 }}
{{- $memoryOrigin := "" }}
{{- if kindIs "invalid" $settings.maxMemory }}
{{- if not $limit }}
{{- fail (printf "%s.maxMemory has no value and the pool has no memory limit to derive it from: set %s.resources.limits.memory, of which the memory envelope is three quarters, or %s.maxMemory." $path $path $path) }}
{{- end }}
{{- /* The quarter outside the envelope is for what the node does not admit against: the process beyond its managed allocations and mapped shard files. */}}
{{- $memory = div (mul $limit 3) 4 }}
{{- $memoryOrigin = ", three quarters of resources.limits.memory" }}
{{- else }}
{{- $memory = include "corfedo.bytes" (dict "value" $settings.maxMemory "name" (printf "%s.maxMemory" $path)) | int64 }}
{{- end }}
{{- if and $limit (ge $memory $limit) }}
{{- fail (printf "%s.maxMemory (%d bytes) must be below resources.limits.memory (%d bytes): the node admits its loads against the envelope, which does not cap the memory of the process." $path $memory $limit) }}
{{- end }}
{{- if lt $memory $transfer }}
{{- fail (printf "%s.maxMemory (%d bytes%s) must be at least %s.transfer (%d bytes): the engine does not start with a memory envelope smaller than one transfer." $path $memory $memoryOrigin $path $transfer) }}
{{- end }}
{{- /* Loads are admitted within the envelope less the headroom, a third of it unless env sets it, and the compaction reserve. */}}
{{- $headroom := include "corfedo.engine.envNumber" (dict "env" $settings.env "variable" "CORFEDO_MEMORY_HEADROOM_BYTES" "default" (div $memory 3) "max" 9007199254740991 "path" $path) | int64 }}
{{- $reserve := div $memory 32 }}
{{- if le (sub (sub $memory $headroom) $reserve) 0 }}
{{- fail (printf "%s.maxMemory (%d bytes) leaves loads no memory: the headroom (CORFEDO_MEMORY_HEADROOM_BYTES, %d bytes) and the compaction reserve (%d bytes) take all of it." $path $memory $headroom $reserve) }}
{{- end }}
{{- $disk := 0 }}
{{- $diskOrigin := "" }}
{{- if kindIs "invalid" $settings.maxDisk }}
{{- /* The fifth outside the cache is for the file system and the node's own records; the cache's bytes include its downloads in progress. */}}
{{- $disk = div (mul $volume 4) 5 }}
{{- $diskOrigin = ", four fifths of volume.size" }}
{{- else }}
{{- $disk = include "corfedo.bytes" (dict "value" $settings.maxDisk "name" (printf "%s.maxDisk" $path)) | int64 }}
{{- end }}
{{- if gt $disk $volume }}
{{- fail (printf "%s.maxDisk (%d bytes) exceeds volume.size (%d bytes), the volume that holds the node's artifact cache." $path $disk $volume) }}
{{- end }}
{{- if lt $disk $transfer }}
{{- fail (printf "%s.maxDisk (%d bytes%s) must be at least %s.transfer (%d bytes): the engine does not start with an artifact cache smaller than one transfer." $path $disk $diskOrigin $path $transfer) }}
{{- end }}
{{- $_ := set $env "LISTEN" (printf "0.0.0.0:%s" $port) }}
{{- $_ := set $env "ADVERTISED_ENDPOINT" (printf "https://$(POD_NAME).%s.%s.svc.%s:%s" .name $root.Release.Namespace $values.clusterDomain $port) }}
{{- $callers := list }}
{{- range $caller := include "corfedo.engine.searchCallers" $root | fromYamlArray }}
{{- $callers = append $callers (printf "spiffe://%s/profile/%s" $trustDomain $caller) }}
{{- end }}
{{- $_ := set $env "GATEWAY_IDS" (join "," $callers) }}
{{- $_ := set $env "LOADS" (include "corfedo.engine.number" (dict "value" $settings.loads "name" (printf "%s.loads" $path) "min" 1 "max" 64)) }}
{{- $_ := set $env "TRANSFER_BYTES" (toString $transfer) }}
{{- $_ := set $env "MAX_MEMORY_BYTES" (toString $memory) }}
{{- $_ := set $env "MAX_DISK_BYTES" (toString $disk) }}
{{- $_ := set $env "MAX_ASSIGNMENTS" (include "corfedo.engine.number" (dict "value" $settings.maxAssignments "name" (printf "%s.maxAssignments" $path) "min" 1 "max" 16384)) }}
{{- $_ := set $env "COMPUTE_SLOTS" (include "corfedo.engine.number" (dict "value" $settings.computeSlots "name" (printf "%s.computeSlots" $path) "min" 1 "max" 256)) }}
{{- with $settings.zone }}
{{- $zone := toString . }}
{{- if or (gt (len $zone) 64) (regexMatch "\\p{Cc}" $zone) }}
{{- fail (printf "%s.zone is %s; it must be at most 64 bytes without control characters." $path (quote $zone)) }}
{{- end }}
{{- $_ := set $env "ZONE" $zone }}
{{- end }}
{{- else }}
{{- $memory := 0 }}
{{- $memoryOrigin := "" }}
{{- if kindIs "invalid" $settings.maxBuildMemory }}
{{- if not $limit }}
{{- fail (printf "%s.maxBuildMemory has no value and the pool has no memory limit to derive it from: set %s.resources.limits.memory, of which the working memory is three quarters, or %s.maxBuildMemory." $path $path $path) }}
{{- end }}
{{- /* The quarter outside the working memory is for Git, uploads and the process itself. */}}
{{- $memory = div (mul $limit 3) 4 }}
{{- $memoryOrigin = ", three quarters of resources.limits.memory" }}
{{- else }}
{{- $memory = include "corfedo.bytes" (dict "value" $settings.maxBuildMemory "name" (printf "%s.maxBuildMemory" $path)) | int64 }}
{{- end }}
{{- if and $limit (ge $memory $limit) }}
{{- fail (printf "%s.maxBuildMemory (%d bytes) must be below resources.limits.memory (%d bytes): the indexer admits its builds against the envelope, and Git, uploads and the process itself use memory outside it." $path $memory $limit) }}
{{- end }}
{{- if lt $memory 268435456 }}
{{- fail (printf "%s.maxBuildMemory (%d bytes%s) must be at least 256Mi (268435456 bytes): the indexer does not start with less working memory." $path $memory $memoryOrigin) }}
{{- end }}
{{- $_ := set $env "SLOTS" (include "corfedo.engine.number" (dict "value" $settings.slots "name" (printf "%s.slots" $path) "min" 1 "max" 64)) }}
{{- $_ := set $env "MAX_BUILD_MEMORY_BYTES" (toString $memory) }}
{{- $_ := set $env "GIT_TIMEOUT_MS" (include "corfedo.engine.number" (dict "value" $settings.gitTimeoutSeconds "name" (printf "%s.gitTimeoutSeconds" $path) "min" 1 "max" 3600) | int64 | mul 1000 | toString) }}
{{- $cache := $settings.repositoryCache | default dict }}
{{- $given := list }}
{{- range $key := list "maxSize" "minFreeDisk" "maxIdleHours" }}
{{- if not (kindIs "invalid" (index $cache $key)) }}
{{- $given = append $given $key }}
{{- end }}
{{- end }}
{{- if and $given (not (has "maxIdleHours" $given)) }}
{{- fail (printf "%s.repositoryCache.maxIdleHours is required with a repository cache; an indexer without a cache has none of maxSize, minFreeDisk and maxIdleHours." $path) }}
{{- end }}
{{- if $given }}
{{- /* Without a value the cache holds at most half of the volume and keeps a quarter of it free, for the builds in progress. */}}
{{- $size := div $volume 2 }}
{{- $sizeOrigin := ", half of volume.size" }}
{{- if has "maxSize" $given }}
{{- $size = include "corfedo.bytes" (dict "value" $cache.maxSize "name" (printf "%s.repositoryCache.maxSize" $path)) | int64 }}
{{- $sizeOrigin = "" }}
{{- end }}
{{- if lt $size 67108864 }}
{{- fail (printf "%s.repositoryCache.maxSize (%d bytes%s) must be at least 64Mi (67108864 bytes): the indexer does not start with a smaller repository cache." $path $size $sizeOrigin) }}
{{- end }}
{{- $free := div $volume 4 }}
{{- if has "minFreeDisk" $given }}
{{- $free = include "corfedo.bytes" (dict "value" $cache.minFreeDisk "name" (printf "%s.repositoryCache.minFreeDisk" $path)) | int64 }}
{{- end }}
{{- /* Compared without the sum of the two, which can exceed what the arithmetic holds exactly. */}}
{{- if or (gt $free $volume) (gt $size (sub $volume $free)) }}
{{- fail (printf "%s.repositoryCache: maxSize (%d bytes) and minFreeDisk (%d bytes) together exceed volume.size (%d bytes), the volume that holds the cache." $path $size $free $volume) }}
{{- end }}
{{- $_ := set $env "REPOSITORY_CACHE_MAX_BYTES" (toString $size) }}
{{- $_ := set $env "REPOSITORY_CACHE_MIN_FREE_DISK_BYTES" (toString $free) }}
{{- $_ := set $env "REPOSITORY_CACHE_MAX_IDLE_HOURS" (include "corfedo.engine.number" (dict "value" $cache.maxIdleHours "name" (printf "%s.repositoryCache.maxIdleHours" $path) "min" 1 "max" 8760)) }}
{{- end }}
{{- if ($values.certificateAuthorities).name }}
{{- /* Git receives only this variable's file from the indexer's environment. */}}
{{- $_ := set $env "GIT_CA_BUNDLE" "/etc/corfedo/certificate-authorities/ca.crt" }}
{{- end }}
{{- end }}
{{- $named := dict }}
{{- range $setting, $value := $env }}
{{- $_ := set $named (printf "CORFEDO_%s" $setting) $value }}
{{- end }}
{{- if ($values.certificateAuthorities).name }}
{{- /* The storage client reads its roots from these two when either is set, so the image's directory is named with the file. */}}
{{- $_ := set $named "SSL_CERT_FILE" "/etc/corfedo/certificate-authorities/ca.crt" }}
{{- $_ := set $named "SSL_CERT_DIR" "/etc/ssl/certs" }}
{{- end }}
{{- toYaml $named }}
{{- end }}
