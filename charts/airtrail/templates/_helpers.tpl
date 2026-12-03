{{- define "airtrail.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "airtrail.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name (include "airtrail.name" .) | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{- define "airtrail.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" }}
app.kubernetes.io/name: {{ include "airtrail.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "airtrail.selectorLabels" -}}
app.kubernetes.io/name: {{ include "airtrail.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "airtrail.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
{{- default (include "airtrail.fullname" .) .Values.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{/* Image reference. Upstream tags carry a "v" prefix; add it when missing. */}}
{{- define "airtrail.image" -}}
{{- printf "%s:v%s" .Values.image.repository (.Values.image.tag | default .Chart.AppVersion | toString | trimPrefix "v") -}}
{{- end -}}

{{/* ORIGIN: explicit value, else derived from the ingress host. */}}
{{- define "airtrail.origin" -}}
{{- if .Values.origin -}}
{{- .Values.origin -}}
{{- else if and .Values.ingress.enabled .Values.ingress.host -}}
{{- printf "%s://%s" (ternary "https" "http" .Values.ingress.tls.enabled) .Values.ingress.host -}}
{{- end -}}
{{- end -}}

{{/*
Validate combinations AirTrail rejects at startup.
*/}}
{{- define "airtrail.validate" -}}
{{- if not (include "airtrail.origin" .) }}
{{- fail "airtrail: origin is required when the ingress is disabled (AirTrail needs ORIGIN to accept sign-ins)" }}
{{- end }}
{{- if .Values.oauth.enabled }}
{{- if not .Values.oauth.issuerURL }}
{{- fail "airtrail: oauth.issuerURL is required when oauth.enabled is true" }}
{{- end }}
{{- if not .Values.oauth.clientID }}
{{- fail "airtrail: oauth.clientID is required when oauth.enabled is true" }}
{{- end }}
{{- if and (not .Values.oauth.clientSecret) (not .Values.existingSecret) }}
{{- fail "airtrail: oauth.clientSecret (or OAUTH_CLIENT_SECRET in existingSecret) is required when oauth.enabled is true" }}
{{- end }}
{{- end }}
{{- with .Values.map.provider }}
{{- if not (has . (list "openfreemap" "carto" "protomaps")) }}
{{- fail (printf "airtrail: map.provider must be openfreemap, carto or protomaps, got %q" .) }}
{{- end }}
{{- end }}
{{- with .Values.integrations.aeroDataBox.endpoint }}
{{- if not (has . (list "rapidapi" "direct")) }}
{{- fail (printf "airtrail: integrations.aeroDataBox.endpoint must be rapidapi or direct, got %q" .) }}
{{- end }}
{{- end }}
{{- with .Values.oauth.tokenEndpointAuthMethod }}
{{- if not (has . (list "client_secret_post" "client_secret_basic")) }}
{{- fail (printf "airtrail: oauth.tokenEndpointAuthMethod must be client_secret_post or client_secret_basic, got %q" .) }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
Sensitive settings: env var name -> value. Inline (scalar) values are stored in
the chart's Secret; maps are rendered verbatim as the env var's source.
DB_URL and DB_PASSWORD are only included when they are actually used.
*/}}
{{- define "airtrail.sensitiveValues" -}}
{{- $v := dict
  "INTEGRATIONS_AERO_DATA_BOX_KEY" .Values.integrations.aeroDataBox.key
  "INTEGRATIONS_OPEN_AIP_KEY" .Values.integrations.openAIP.key
  "MAP_CARTO_API_KEY" .Values.map.carto.apiKey
  "MAP_PROTOMAPS_API_KEY" .Values.map.protomaps.apiKey
-}}
{{- if .Values.oauth.enabled }}
{{- $_ := set $v "OAUTH_CLIENT_SECRET" .Values.oauth.clientSecret }}
{{- end }}
{{- if .Values.database.url }}
{{- $_ := set $v "DB_URL" .Values.database.url }}
{{- else if .Values.database.host }}
{{- $_ := set $v "DB_PASSWORD" .Values.database.password }}
{{- end }}
{{- toYaml $v }}
{{- end -}}

{{/* Inline sensitive values as Secret data (name -> string). */}}
{{- define "airtrail.secretData" -}}
{{- $data := dict }}
{{- range $name, $value := (include "airtrail.sensitiveValues" . | fromYaml) }}
{{- if and $value (not (kindIs "map" $value)) }}
{{- $_ := set $data $name (toString $value) }}
{{- end }}
{{- end }}
{{- if $data }}
{{- toYaml $data }}
{{- end }}
{{- end -}}

{{/*
Render one sensitive env var. Expects (dict "ctx" $ "name" NAME "value" VALUE).
  map    -> rendered as-is
  scalar -> secretKeyRef to the chart's Secret
  empty  -> optional secretKeyRef to existingSecret, or nothing
*/}}
{{- define "airtrail.sensitiveEnv" -}}
{{- $ctx := .ctx }}
{{- if kindIs "map" .value }}
- name: {{ .name }}
{{ toYaml .value | indent 2 }}
{{- else if .value }}
- name: {{ .name }}
  valueFrom:
    secretKeyRef:
      name: {{ include "airtrail.fullname" $ctx }}
      key: {{ .name }}
{{- else if $ctx.Values.existingSecret }}
- name: {{ .name }}
  valueFrom:
    secretKeyRef:
      name: {{ $ctx.Values.existingSecret }}
      key: {{ .name }}
      optional: true
{{- end }}
{{- end -}}

{{/*
Render a name->value map as container `env:` entries. Each value may be:
  - a scalar (string/number/bool) -> rendered as `value: "..."`
  - a map                    -> rendered as-is (e.g. `valueFrom: { secretKeyRef: {...} }`)
Empty/nil strings are skipped; booleans are always rendered so an explicit
`false` reaches the app. Entries are emitted in alphabetical (env var name) order.
Expects the map as `.`.
*/}}
{{- define "airtrail.renderEnvMap" -}}
{{- range $name, $value := . }}
{{- if or (kindIs "map" $value) (kindIs "bool" $value) $value }}
- name: {{ $name }}
{{- if kindIs "map" $value }}
{{ toYaml $value | indent 2 }}
{{- else }}
  value: {{ $value | quote }}
{{- end }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
Database env. With database.url, DB_URL is used as given. With database.host,
the components are set individually and DB_URL is assembled from them at
runtime via Kubernetes $(VAR) interpolation; DB_URL comes last so every
referenced var is declared before it. Otherwise DB_URL is read from
existingSecret.
*/}}
{{- define "airtrail.databaseEnv" -}}
{{- if .Values.database.url }}
{{- include "airtrail.sensitiveEnv" (dict "ctx" . "name" "DB_URL" "value" .Values.database.url) }}
{{- else if .Values.database.host }}
{{- include "airtrail.renderEnvMap" (dict
  "DB_HOST" .Values.database.host
  "DB_PORT" .Values.database.port
  "DB_NAME" .Values.database.name
  "DB_USERNAME" .Values.database.username
) }}
{{- include "airtrail.sensitiveEnv" (dict "ctx" . "name" "DB_PASSWORD" "value" .Values.database.password) }}
- name: DB_URL
  value: "postgres://$(DB_USERNAME):$(DB_PASSWORD)@$(DB_HOST):$(DB_PORT)/$(DB_NAME)"
{{- else if .Values.existingSecret }}
- name: DB_URL
  valueFrom:
    secretKeyRef:
      name: {{ .Values.existingSecret }}
      key: DB_URL
{{- end }}
{{- end -}}

{{/* True when the chart has a way to build DB_URL. */}}
{{- define "airtrail.hasDatabase" -}}
{{- if or .Values.database.url .Values.database.host .Values.existingSecret }}true{{ end }}
{{- end -}}

{{/* Environment of the AirTrail container. Entries start with a newline. */}}
{{- define "airtrail.containerEnv" -}}
- name: ORIGIN
  value: {{ include "airtrail.origin" . | quote }}
{{- include "airtrail.databaseEnv" . }}
{{- if .Values.persistence.enabled }}
- name: UPLOAD_LOCATION
  value: /app/uploads
{{- end }}
{{- include "airtrail.renderEnvMap" (dict
  "ADDRESS_HEADER" .Values.addressHeader
  "XFF_DEPTH" .Values.xffDepth
  "BODY_SIZE_LIMIT" .Values.bodySizeLimit
  "INTEGRATIONS_AERO_DATA_BOX_ENDPOINT" .Values.integrations.aeroDataBox.endpoint
  "INTEGRATIONS_AIRCRAFT_PHOTOS_ENABLED" .Values.integrations.aircraftPhotos.enabled
  "MAP_PROVIDER" .Values.map.provider
  "MAP_PROTOMAPS_SOURCE_KIND" .Values.map.protomaps.sourceKind
  "MAP_PROTOMAPS_SOURCE_URL" .Values.map.protomaps.sourceUrl
  "MAP_PROTOMAPS_MAX_ZOOM" .Values.map.protomaps.maxZoom
  "MAP_PROTOMAPS_ASSETS_BASE_URL" .Values.map.protomaps.assetsBaseUrl
  "MAP_PROTOMAPS_LANGUAGE" .Values.map.protomaps.language
  "MAP_LIGHT_STYLE_URL" .Values.map.lightStyleUrl
  "MAP_DARK_STYLE_URL" .Values.map.darkStyleUrl
) }}
{{- include "airtrail.sensitiveEnv" (dict "ctx" . "name" "INTEGRATIONS_AERO_DATA_BOX_KEY" "value" .Values.integrations.aeroDataBox.key) }}
{{- include "airtrail.sensitiveEnv" (dict "ctx" . "name" "INTEGRATIONS_OPEN_AIP_KEY" "value" .Values.integrations.openAIP.key) }}
{{- include "airtrail.sensitiveEnv" (dict "ctx" . "name" "MAP_CARTO_API_KEY" "value" .Values.map.carto.apiKey) }}
{{- include "airtrail.sensitiveEnv" (dict "ctx" . "name" "MAP_PROTOMAPS_API_KEY" "value" .Values.map.protomaps.apiKey) }}
{{- if .Values.oauth.enabled }}
{{- include "airtrail.renderEnvMap" (dict
  "OAUTH_ENABLED" .Values.oauth.enabled
  "OAUTH_ISSUER_URL" .Values.oauth.issuerURL
  "OAUTH_CLIENT_ID" .Values.oauth.clientID
  "OAUTH_TOKEN_ENDPOINT_AUTH_METHOD" .Values.oauth.tokenEndpointAuthMethod
  "OAUTH_SCOPE" .Values.oauth.scope
  "OAUTH_PROMPT" .Values.oauth.prompt
  "OAUTH_AUTO_REGISTER" .Values.oauth.autoRegister
  "OAUTH_AUTO_LOGIN" .Values.oauth.autoLogin
  "OAUTH_HIDE_PASSWORD_FORM" .Values.oauth.hidePasswordForm
  "OAUTH_BUTTON_TEXT" .Values.oauth.buttonText
  "OAUTH_ALLOW_INSECURE_HTTP" .Values.oauth.allowInsecureHttp
) }}
{{- include "airtrail.sensitiveEnv" (dict "ctx" . "name" "OAUTH_CLIENT_SECRET" "value" .Values.oauth.clientSecret) }}
{{- end }}
{{- with .Values.env }}
{{ toYaml . }}
{{- end }}
{{- end -}}
