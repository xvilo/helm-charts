{{- define "stonker.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Resource name prefix. Kept as <release>-<name> (no dedup when the release name
contains the chart name) so existing releases keep their resource names, in
particular the Secret holding APP_SECRET.
*/}}
{{- define "stonker.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name (include "stonker.name" .) | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{- define "stonker.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" }}
app.kubernetes.io/name: {{ include "stonker.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "stonker.selectorLabels" -}}
app.kubernetes.io/name: {{ include "stonker.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "stonker.backendImage" -}}
{{- printf "%s:%s" .Values.image.backend.repository (.Values.image.backend.tag | default .Chart.AppVersion) -}}
{{- end -}}

{{- define "stonker.frontendImage" -}}
{{- printf "%s:%s" .Values.image.frontend.repository (.Values.image.frontend.tag | default .Chart.AppVersion) -}}
{{- end -}}

{{- define "stonker.jwtSecretName" -}}
{{- if .Values.jwt.existingSecret -}}{{ .Values.jwt.existingSecret }}{{- else -}}{{ include "stonker.fullname" . }}-jwt{{- end -}}
{{- end -}}

{{/* Host used for DEFAULT_URI and the default CORS origin. */}}
{{- define "stonker.defaultUri" -}}
{{- .Values.app.defaultUri | default (printf "https://%s" .Values.ingress.host) -}}
{{- end -}}

{{/* Fail early on settings the app cannot start with. */}}
{{- define "stonker.validate" -}}
{{- if not .Values.database.host -}}
{{- fail "database.host is required: point the chart at an external Postgres (see the Database section of the README)" -}}
{{- end -}}
{{- if not .Values.database.name -}}
{{- fail "database.name is required" -}}
{{- end -}}
{{- if and (not .Values.app.defaultUri) (not .Values.ingress.host) -}}
{{- fail "Set ingress.host (or app.defaultUri and app.corsAllowOrigin)" -}}
{{- end -}}
{{- end -}}

{{/*
Pod-level settings shared by every pod.
*/}}
{{- define "stonker.podSpecCommon" -}}
automountServiceAccountToken: false
{{- with .Values.imagePullSecrets }}
imagePullSecrets:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .Values.podSecurityContext }}
securityContext:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .Values.nodeSelector }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .Values.affinity }}
affinity:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .Values.tolerations }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/* Shared env: non-secret config, the chart's Secret, then user sources. */}}
{{- define "stonker.envFrom" -}}
- configMapRef:
    name: {{ include "stonker.fullname" . }}-config
- secretRef:
    name: {{ include "stonker.fullname" . }}
{{- with .Values.existingSecret }}
- secretRef:
    name: {{ . }}
{{- end }}
{{- with .Values.envFrom }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/* JWT key files mounted at the path the app expects. */}}
{{- define "stonker.jwtVolume" -}}
- name: jwt-keys
  secret:
    secretName: {{ include "stonker.jwtSecretName" . }}
{{- end -}}
{{- define "stonker.jwtVolumeMount" -}}
- name: jwt-keys
  mountPath: /app/config/jwt
  readOnly: true
{{- end -}}

{{/*
Render a name->value map as container `env:` entries. Each value may be:
  - a scalar (string/number) -> rendered as `value: "..."`
  - a map                    -> rendered as-is (e.g. `valueFrom: { secretKeyRef: {...} }`)
Empty/nil values are skipped so the image's .env defaults apply.
Expects a dict with "env" (the map) and "sensitive" (bool). For sensitive maps
scalars are skipped: they are stored in the chart's Secret and loaded via envFrom.
*/}}
{{- define "stonker.renderEnvMap" -}}
{{- $sensitive := .sensitive -}}
{{- range $name, $value := .env }}
{{- if $value }}
{{- if kindIs "map" $value }}
- name: {{ $name }}
{{ toYaml $value | indent 2 }}
{{- else if not $sensitive }}
- name: {{ $name }}
  value: {{ $value | quote }}
{{- end }}
{{- end }}
{{- end }}
{{- end -}}

{{- define "stonker.sensitiveEnvMap" -}}
{{- dict
  "DATABASE_PASSWORD" .Values.database.password
  "EODHD_API_KEY" .Values.marketData.eodhdApiKey
  "TWELVEDATA_API_KEY" .Values.marketData.twelveDataApiKey
  "OPENFIGI_API_KEY" .Values.marketData.openFigiApiKey
  "YAHOO_COOKIE" .Values.marketData.yahooCookie
  | toYaml -}}
{{- end -}}

{{/* Sensitive values given as plain strings, as KEY: value pairs for the chart's Secret. */}}
{{- define "stonker.secretEnvData" -}}
{{- range $name, $value := (include "stonker.sensitiveEnvMap" . | fromYaml) }}
{{- if and $value (not (kindIs "map" $value)) }}
{{ $name }}: {{ $value | toString | quote }}
{{- end }}
{{- end }}
{{- end -}}

{{/* Database connection env (string or secretKeyRef object per field). */}}
{{- define "stonker.databaseEnv" -}}
{{- include "stonker.renderEnvMap" (dict "sensitive" false "env" (dict
  "DATABASE_HOST" .Values.database.host
  "DATABASE_PORT" .Values.database.port
  "DATABASE_NAME" .Values.database.name
  "DATABASE_USER" .Values.database.user
  "DATABASE_SERVER_VERSION" .Values.database.serverVersion
)) -}}
{{- include "stonker.renderEnvMap" (dict "sensitive" true "env" (dict
  "DATABASE_PASSWORD" .Values.database.password
)) -}}
{{- end -}}

{{/* Market-data env (string or secretKeyRef object per field). */}}
{{- define "stonker.marketDataEnv" -}}
{{- include "stonker.renderEnvMap" (dict "sensitive" false "env" (dict
  "YAHOO_USER_AGENT" .Values.marketData.yahooUserAgent
)) -}}
{{- include "stonker.renderEnvMap" (dict "sensitive" true "env" (dict
  "EODHD_API_KEY" .Values.marketData.eodhdApiKey
  "TWELVEDATA_API_KEY" .Values.marketData.twelveDataApiKey
  "OPENFIGI_API_KEY" .Values.marketData.openFigiApiKey
  "YAHOO_COOKIE" .Values.marketData.yahooCookie
)) -}}
{{- end -}}

{{/* Full env list for containers running the backend image. */}}
{{- define "stonker.backendEnv" -}}
{{- include "stonker.databaseEnv" . }}
{{- include "stonker.marketDataEnv" . }}
{{- with .Values.env }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/* Checksums that restart pods when their config or credentials change. */}}
{{- define "stonker.checksumAnnotations" -}}
checksum/config: {{ include (print $.Template.BasePath "/configmap.yaml") . | sha256sum }}
checksum/secret: {{ include (print $.Template.BasePath "/secret.yaml") . | sha256sum }}
{{- if not .Values.jwt.existingSecret }}
checksum/jwt: {{ include (print $.Template.BasePath "/jwt-secret.yaml") . | sha256sum }}
{{- end }}
{{- end -}}

{{/* Init container that blocks until the (external) database accepts connections. */}}
{{- define "stonker.waitForDb" -}}
- name: wait-for-db
  image: {{ include "stonker.backendImage" . }}
  imagePullPolicy: {{ .Values.image.backend.pullPolicy }}
  command:
    - sh
    - -c
    - 'until php bin/console dbal:run-sql "SELECT 1" >/dev/null 2>&1; do echo "waiting for database…"; sleep 2; done'
  {{- with .Values.securityContext }}
  securityContext:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  env:
    {{- include "stonker.databaseEnv" . | trim | nindent 4 }}
  envFrom:
    {{- include "stonker.envFrom" . | nindent 4 }}
{{- end -}}
