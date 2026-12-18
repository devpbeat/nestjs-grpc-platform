{{- define "service.selector" -}}
app.kubernetes.io/name: {{ .Release.Name }}
{{- end }}

{{- define "service.labels" -}}
{{ include "service.selector" . }}
app.kubernetes.io/part-of: paved-road
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}
