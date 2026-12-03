{{/*
Expand the name of the chart.
*/}}
{{- define "jackett.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "jackett.fullname" -}}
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
{{- define "jackett.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "jackett.labels" -}}
helm.sh/chart: {{ include "jackett.chart" . }}
{{ include "jackett.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "jackett.selectorLabels" -}}
app.kubernetes.io/name: {{ include "jackett.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Name of the PersistentVolumeClaim holding /config
*/}}
{{- define "jackett.pvcName" -}}
{{- default (printf "%s-config" (include "jackett.fullname" .)) .Values.persistence.existingClaim }}
{{- end }}

{{/*
True (non-empty) when the pod is configured to run without root or with a read-only root filesystem.
*/}}
{{- define "jackett.restricted" -}}
{{- $pod := .Values.podSecurityContext | default dict }}
{{- $ctr := .Values.securityContext | default dict }}
{{- if or $ctr.readOnlyRootFilesystem $pod.runAsNonRoot $ctr.runAsNonRoot $pod.runAsUser $ctr.runAsUser }}true{{ end }}
{{- end }}

{{/*
Fail early on values that can't work.
*/}}
{{- define "jackett.validate" -}}
{{- if gt (int .Values.replicaCount) 1 }}
{{- fail "replicaCount can only be 0 or 1: Jackett keeps its state in /config and supports a single instance only" }}
{{- end }}
{{- if and .Values.persistence.existingClaim (not .Values.persistence.enabled) }}
{{- fail "persistence.existingClaim is set but persistence.enabled is false" }}
{{- end }}
{{- if include "jackett.restricted" . }}
{{- if .Values.jackett.autoUpdate }}
{{- fail "jackett.autoUpdate does not work with a read-only root filesystem or a non-root user" }}
{{- end }}
{{- if not .Values.runVolume.enabled }}
{{- fail "a read-only root filesystem or a non-root user needs a writable /run: set runVolume.enabled=true" }}
{{- end }}
{{- end }}
{{- end }}
