{{/*
Expand the name of the chart.
*/}}
{{- define "iSponsorBlockTV.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "iSponsorBlockTV.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "iSponsorBlockTV.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "iSponsorBlockTV.labels" -}}
helm.sh/chart: {{ include "iSponsorBlockTV.chart" . }}
{{ include "iSponsorBlockTV.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "iSponsorBlockTV.selectorLabels" -}}
app.kubernetes.io/name: {{ include "iSponsorBlockTV.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Create the name of the service account to use
*/}}
{{- define "iSponsorBlockTV.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "iSponsorBlockTV.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Rendered config.json. Fails early on combinations the app rejects at startup.
*/}}
{{- define "iSponsorBlockTV.configJson" -}}
{{- if and .Values.config.channel_whitelist (not .Values.config.apikey) }}
{{- fail "config.channel_whitelist requires config.apikey (a YouTube Data API key)" }}
{{- end }}
{{- .Values.config | toPrettyJson }}
{{- end }}

{{/*
Name of the Secret holding config.json
*/}}
{{- define "iSponsorBlockTV.configSecretName" -}}
{{- default (printf "%s-config" (include "iSponsorBlockTV.fullname" .)) .Values.existingSecret }}
{{- end }}
