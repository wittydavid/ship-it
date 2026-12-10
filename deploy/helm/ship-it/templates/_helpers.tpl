{{- define "ship-it.selectorLabels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "ship-it.labels" -}}
{{ include "ship-it.selectorLabels" . }}
app.kubernetes.io/version: {{ required "image.tag is required" .Values.image.tag | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "ship-it.postgresSelectorLabels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}-postgres
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}
