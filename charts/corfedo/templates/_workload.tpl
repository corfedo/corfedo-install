{{/*
The trust domain of the workload certificates. A SPIFFE trust domain consists of lower case letters, digits, dots, hyphens
and underscores; anything else is refused, because the approval policies match the URIs of the domain by pattern.
*/}}
{{- define "corfedo.workload.trustDomain" -}}
{{- $domain := required "workload.trustDomain is required: the trust domain of the workload certificates." .Values.workload.trustDomain | toString }}
{{- if not (regexMatch "^[a-z0-9._-]{1,255}$" $domain) }}
{{- fail (printf "workload.trustDomain is %s; a trust domain consists of lower case letters, digits, dots, hyphens and underscores." (quote $domain)) }}
{{- end }}
{{- $domain }}
{{- end }}

{{/* The cert-manager issuer of the workload certificates (workload.issuerRef): name, kind and group. Returns YAML. */}}
{{- define "corfedo.workload.issuerRef" -}}
{{- $issuer := .Values.workload.issuerRef | default dict }}
{{- toYaml (dict
    "name" (required "workload.issuerRef.name is required: the cert-manager issuer of the workload certificates." $issuer.name | toString)
    "kind" (required "workload.issuerRef.kind is required: ClusterIssuer, Issuer or the kind of an external issuer." $issuer.kind | toString)
    "group" (required "workload.issuerRef.group is required." $issuer.group | toString)) }}
{{- end }}

{{/*
The seconds of a duration that consists of whole numbers with the units h, m and s, such as 24h, 90m or 1h30m. Takes value
and name, the value's path for messages. cert-manager reads a duration as Go does; of what Go accepts, a fraction (1.5h),
a unit below the second (ms, us, ns), a sign and a number of more than nine digits are refused.
*/}}
{{- define "corfedo.workload.seconds" -}}
{{- $text := toString .value }}
{{- if not (regexMatch "^([0-9]{1,9}[hms])+$" $text) }}
{{- fail (printf "%s is %s; a duration consists of whole numbers with the units h, m and s, such as 24h, 90m or 1h30m." .name (quote $text)) }}
{{- end }}
{{- $factors := dict "h" 3600 "m" 60 "s" 1 }}
{{- $seconds := 0 }}
{{- range $part := regexFindAll "[0-9]+[hms]" $text -1 }}
{{- $number := include "corfedo.digits" (regexFind "^[0-9]+" $part) | int64 }}
{{- $seconds = add $seconds (mul $number (index $factors (regexFind "[hms]$" $part))) }}
{{- end }}
{{- $seconds }}
{{- end }}

{{/*
The lifetime of a workload certificate and the time before its expiry at which it is replaced (workload.certificates):
duration and renewBefore, which is empty without a value. renewBefore is shorter than the lifetime. The renewal lead,
which is renewBefore and without it a third of the lifetime, is longer than one hour: cert-manager requests a Certificate
again one hour after a request that failed or was denied, and the certificate in use has to be valid until then. Returns
YAML.
*/}}
{{- define "corfedo.workload.certificates" -}}
{{- $certificates := .Values.workload.certificates | default dict }}
{{- $duration := required "workload.certificates.duration is required: the lifetime of a workload certificate." $certificates.duration | toString }}
{{- $renewBefore := $certificates.renewBefore | default "" | toString }}
{{- $lifetime := include "corfedo.workload.seconds" (dict "value" $duration "name" "workload.certificates.duration") | int64 }}
{{- /* Three times the lead, so that a third of the lifetime is compared exactly. */}}
{{- $lead := $lifetime }}
{{- if $renewBefore }}
{{- $before := include "corfedo.workload.seconds" (dict "value" $renewBefore "name" "workload.certificates.renewBefore") | int64 }}
{{- if ge $before $lifetime }}
{{- fail (printf "workload.certificates.renewBefore is %s and workload.certificates.duration is %s; renewBefore must be shorter than the duration, the lifetime of a certificate." (quote $renewBefore) (quote $duration)) }}
{{- end }}
{{- $lead = mul 3 $before }}
{{- end }}
{{- if le $lead 10800 }}
{{- fail (printf "workload.certificates.duration is %s and workload.certificates.renewBefore is %s; the renewal lead, which is renewBefore and without it a third of the duration, must be longer than one hour, because cert-manager retries a failed issuance after one hour and the certificate in use must be valid until then." (quote $duration) (empty $renewBefore | ternary "not set" (quote $renewBefore))) }}
{{- end }}
{{- toYaml (dict "duration" $duration "renewBefore" $renewBefore) }}
{{- end }}

{{/*
The workload identity of every profile that has one (workload in files/roles.yaml), by profile: uri, the profile's SPIFFE ID,
and dnsNames, the names its certificate is checked against. A caller of an internal listener checks the name of the
address it connects to, the profile's Service; the certificate of Control's engine listener carries the name the engine
nodes connect to, which they do not check. A profile that only calls serves its certificate nowhere and has no name.
Returns YAML.
*/}}
{{- define "corfedo.workload.profiles" -}}
{{- $root := . }}
{{- $domain := include "corfedo.workload.trustDomain" . }}
{{- $identities := dict }}
{{- range $name, $shape := include "corfedo.roles" . | fromYaml }}
{{- if $shape.workload }}
{{- $listeners := $shape.listeners | default list }}
{{- $names := list }}
{{- if or (has "internal" $listeners) (has "engine" $listeners) }}
{{- $names = list (include "corfedo.platform.host" (dict "root" $root "name" $name)) }}
{{- end }}
{{- $_ := set $identities $name (dict "uri" (printf "spiffe://%s/profile/%s" $domain $name) "dnsNames" $names) }}
{{- end }}
{{- end }}
{{- toYaml $identities }}
{{- end }}

{{/*
The usages of a profile's certificate, as cert-manager names them: the digitalSignature key usage, which an ECDSA key
needs alone, and the two extended key usages the platform requires together of every workload certificate.
*/}}
{{- define "corfedo.workload.profileUsages" -}}
- digital signature
- server auth
- client auth
{{- end }}

{{/* The usages an engine pod's certificate request carries, as cert-manager names them. */}}
{{- define "corfedo.engine.certificateUsages" -}}
- digital signature
- key encipherment
- server auth
- client auth
{{- end }}

{{/*
The DNS name patterns of the search pods: a pod's name under the headless Service of its pool, for every pool. Returns a
YAML list.
*/}}
{{- define "corfedo.engine.searchHostPatterns" -}}
{{- $root := . }}
{{- $pools := .Values.search.pools | default dict }}
{{- $patterns := list }}
{{- range $pool := keys $pools | sortAlpha }}
{{- if not (kindIs "invalid" (index $pools $pool)) }}
{{- $name := include "corfedo.engine.poolName" (dict "root" $root "kind" "search" "pool" $pool) }}
{{- $patterns = append $patterns (printf "%s-*.%s.%s.svc.%s" $name $name $root.Release.Namespace $root.Values.clusterDomain) }}
{{- end }}
{{- end }}
{{- toYaml $patterns }}
{{- end }}

{{/*
The name of an approval policy. A CertificateRequestPolicy belongs to no namespace, so its name holds the release's
namespace before a dot, which no namespace name contains, and the release's object prefix after it: the policies of two
installations never share a name. Takes root and family: profiles, search or indexer.
*/}}
{{- define "corfedo.workload.policyName" -}}
{{- printf "%s.%s-%s" .root.Release.Namespace (include "corfedo.fullname" .root) .family }}
{{- end }}

{{/*
The three families of workload certificates and who requests each, in the order profiles, search, indexer: family,
component (the label of its objects), requester (the ServiceAccount's name and namespace), uris and dnsNames (the values
its policy allows, with * for any characters) and usages. cert-manager's controller requests the certificates of the
profiles' Certificate objects; the certificate driver requests an engine pod's as the pod's ServiceAccount. Returns YAML
with the list under families.
*/}}
{{- define "corfedo.workload.families" -}}
{{- $root := . }}
{{- $fullname := include "corfedo.fullname" . }}
{{- $domain := include "corfedo.workload.trustDomain" . }}
{{- $account := (.Values.workload.certManager).serviceAccount | default dict }}
{{- $uris := list }}
{{- $names := list }}
{{- $profiles := include "corfedo.workload.profiles" . | fromYaml }}
{{- range $name := keys $profiles | sortAlpha }}
{{- $identity := index $profiles $name }}
{{- $uris = append $uris $identity.uri }}
{{- $names = concat $names $identity.dnsNames }}
{{- end }}
{{- $families := list (dict "family" "profiles" "component" "workload"
    "requester" (dict
      "name" (required "workload.certManager.serviceAccount.name is required: the ServiceAccount of cert-manager's controller." $account.name | toString)
      "namespace" (required "workload.certManager.serviceAccount.namespace is required: the namespace cert-manager runs in." $account.namespace | toString))
    "uris" $uris "dnsNames" $names
    "usages" (include "corfedo.workload.profileUsages" . | fromYamlArray)) }}
{{- range $kind := list "search" "indexer" }}
{{- $families = append $families (dict "family" $kind "component" $kind
    "requester" (dict "name" (printf "%s-%s" $fullname $kind) "namespace" $root.Release.Namespace)
    "uris" (list (printf "spiffe://%s/engine/%s/*" $domain $kind))
    "dnsNames" (eq $kind "search" | ternary (include "corfedo.engine.searchHostPatterns" $root | fromYamlArray) list)
    "usages" (include "corfedo.engine.certificateUsages" $root | fromYamlArray)) }}
{{- end }}
{{- toYaml (dict "families" $families) }}
{{- end }}
