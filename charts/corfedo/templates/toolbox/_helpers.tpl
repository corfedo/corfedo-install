{{/* The name of the toolbox's Deployment, ServiceAccount, ConfigMap and NetworkPolicy. */}}
{{- define "corfedo.toolbox.name" -}}
{{- include "corfedo.fullname" . }}-toolbox
{{- end }}

{{/* The directory the toolbox's configuration files are mounted in. */}}
{{- define "corfedo.toolbox.configurationPath" -}}/etc/corfedo/toolbox{{- end }}

{{/* An operator command in the toolbox as a kubectl command line. Takes root and stdin, whether the command reads standard input. */}}
{{- define "corfedo.toolbox.exec" -}}
kubectl exec --namespace {{ .root.Release.Namespace }}{{ if .stdin }} --stdin{{ end }} deployment/{{ include "corfedo.toolbox.name" .root }} -- dotnet Corfedo.Host.dll
{{- end }}
