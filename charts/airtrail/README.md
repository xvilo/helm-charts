# AirTrail

Helm chart for [AirTrail](https://github.com/johanohly/AirTrail), a modern,
open-source personal flight tracking system.

| Resource | What it is |
|---|---|
| `Deployment` + `Service` | AirTrail app (`johly/airtrail`), port 3000 |
| `Secret` | Inline database password/URL, OAuth client secret and API keys (only when any are set) |
| `PersistentVolumeClaim` | Uploads volume mounted at `/app/uploads` |
| `Ingress` | Routes the host to the app |
| `ServiceAccount` | Dedicated account; its token is never mounted |
| `NetworkPolicy` | Optional, disabled by default |

No database is bundled. Bring your own PostgreSQL (managed service, operator, or
a separate chart) and point this chart at it.

## Install

```bash
helm install airtrail ./charts/airtrail \
  --namespace airtrail --create-namespace \
  --set ingress.host=airtrail.example.com \
  --set ingress.tls.enabled=true \
  --set database.host=postgres.db.svc \
  --set database.password=changeme
```

`origin` (AirTrail's `ORIGIN`) must be the exact URL users open AirTrail at. It
defaults to `ingress.host`, over https when `ingress.tls.enabled` is true and
http otherwise. Set it explicitly when TLS is terminated in front of the
ingress, when the ingress is disabled (the chart fails without it), or to allow
several origins (comma-separated). Sign-in is rejected from any other origin.

The first account you register becomes the owner.

## Database

AirTrail reads a single `DB_URL`. Give it one of three ways:

1. **Components** (`database.host`, `port`, `name`, `username`, `password`).
   The chart assembles `DB_URL` at runtime from them via Kubernetes `$(VAR)`
   interpolation. Use only `A-Za-z0-9` in the password: it is put into the URL
   without escaping.
2. **`database.url`**: a complete `postgres://` URL.
3. **`existingSecret`** with a `DB_URL` key, when neither of the above is set.

Inline `database.password` and `database.url` strings are stored in a Secret
created by the chart (`<release>-airtrail`), not in the pod spec. Any value can
also be a map that is rendered verbatim as the env var's source, so it can come
straight from a Secret you manage:

```yaml
database:
  host: db.example.com
  password:
    valueFrom:
      secretKeyRef:
        name: airtrail-db
        key: password
```

A `wait-for-db` init container (`waitForDb.enabled`, default true) blocks the
start until the database is reachable. AirTrail applies its migrations on every
start and stops if one fails. On PostgreSQL older than 13, or when the database
user lacks `CREATE` on the database, create the required extensions as a
superuser first (the pod log names them).

## Secrets

Sensitive settings are never written to the pod spec as plain values:

| Setting | Env var |
|---|---|
| `database.url` | `DB_URL` |
| `database.password` | `DB_PASSWORD` |
| `oauth.clientSecret` | `OAUTH_CLIENT_SECRET` |
| `integrations.aeroDataBox.key` | `INTEGRATIONS_AERO_DATA_BOX_KEY` |
| `integrations.openAIP.key` | `INTEGRATIONS_OPEN_AIP_KEY` |
| `map.carto.apiKey` | `MAP_CARTO_API_KEY` |
| `map.protomaps.apiKey` | `MAP_PROTOMAPS_API_KEY` |

For each one you can:

- set an inline string: it goes into the chart's Secret, and a
  `checksum/secret` annotation restarts the pod when it changes;
- set a `valueFrom` map: rendered as-is;
- leave it empty and set `existingSecret`: the value is read from the key named
  after the env var in that Secret (optional, so missing keys are skipped).

Pods are not restarted automatically when a Secret you manage changes.

## Uploads

Persistent storage for uploads (airline icons, etc.) is enabled by default and
mounted at `UPLOAD_LOCATION=/app/uploads`. Disable with `persistence.enabled=false`
(uploads are then turned off), or point at a pre-created claim with
`persistence.existingClaim`.

## OAuth (SSO)

AirTrail can authenticate users via an external OIDC identity provider.
Register a confidential web application (Authorization Code grant) with
`<origin>/login` as redirect URI (e.g. `https://airtrail.example.com/login`),
then:

```yaml
oauth:
  enabled: true
  issuerURL: https://idp.example.com
  clientID: airtrail
  clientSecret:
    valueFrom:
      secretKeyRef:
        name: airtrail-oauth
        key: client-secret
```

`issuerURL`, `clientID` and `clientSecret` (or `OAUTH_CLIENT_SECRET` in
`existingSecret`) are required when `enabled=true`. Optional settings are passed
as `OAUTH_*` env vars; empty values fall back to AirTrail's defaults (see
[the app docs](https://airtrail.johan.ohly.dk/docs/features/oauth)). For
providers that send no username, such as Google, add `email` to `oauth.scope`
so new users can be registered from their verified email.

Settings passed through the environment are locked in AirTrail's settings
pages. This applies to OAuth, integrations and basemap settings. Leave a value
empty to manage it in the app instead.

## Behind the ingress

Login and OAuth rate limits are keyed on the client address. Behind an ingress
controller every request comes from the controller, so all clients share one
limit unless you set `addressHeader: X-Forwarded-For` (and `xffDepth` when more
than one proxy sits in front of AirTrail). Only do this when all traffic goes
through a proxy that sets the header.

## Outbound proxy

AirTrail uses Node's built-in proxy support:

```yaml
env:
  - name: NODE_USE_ENV_PROXY
    value: "1"
  - name: HTTPS_PROXY
    value: http://proxy.example.com:8080
  - name: NO_PROXY
    value: localhost,127.0.0.1,.svc,.cluster.local
```

For a TLS-inspecting proxy, mount the CA with `extraVolumes`/`extraVolumeMounts`
and point `NODE_EXTRA_CA_CERTS` at it.

## Security

By default the pod runs as UID/GID 1000 (the image's `node` user) with a
read-only root filesystem, all capabilities dropped, the RuntimeDefault seccomp
profile and no service account token. `fsGroup: 1000` makes the uploads volume
writable. `/tmp` is an `emptyDir`.

Since 3.13.0 the image starts as root, hands the uploads directory to
`PUID:PGID` and drops to that user; started as non-root (as here) it skips that
step. To use the root start instead, for example to run as other IDs via
`PUID`/`PGID` in `env`, set `podSecurityContext` and `securityContext` to
`null`.

## Scaling

AirTrail keeps its settings and rate limits in memory per process and runs
migrations on start, so it is meant to run as a single instance. The default
`Recreate` strategy stops the old pod before starting the new one, which also
lets a `ReadWriteOnce` uploads volume move between nodes. `replicas: 0` scales
it down.

## NetworkPolicy

`networkPolicy.enabled=true` allows inbound traffic to the HTTP port (from
`networkPolicy.ingressFrom`, or anywhere when empty) and outbound DNS,
PostgreSQL on `database.port` (to `networkPolicy.database.to`, or anywhere when
empty) and HTTPS outside the private ranges (`networkPolicy.egressCIDRs`) for
the OAuth provider, AeroDataBox, basemaps and Planespotters. Add an in-cluster
identity provider or proxy with `networkPolicy.extraEgress`.

## TLS

With [cert-manager](https://cert-manager.io) + nginx-ingress:

```bash
--set ingress.tls.enabled=true \
--set ingress.tls.secretName=airtrail-tls \
--set 'ingress.annotations.cert-manager\.io/cluster-issuer=letsencrypt-prod'
```

## Parameters

| Key | Default | Description |
|---|---|---|
| `image.repository` | `johly/airtrail` | Image repository |
| `image.tag` | `""` | Image tag, defaults to `appVersion`; the `v` prefix is added when missing |
| `image.pullPolicy` | `IfNotPresent` | Image pull policy |
| `imagePullSecrets` | `[]` | Image pull secrets |
| `nameOverride` / `fullnameOverride` | `""` | Override resource names |
| `replicas` | `1` | Replica count; AirTrail supports one instance |
| `strategy` | `{type: Recreate}` | Deployment strategy |
| `origin` | `""` | `ORIGIN`; defaults to the ingress URL. Required when the ingress is disabled |
| `addressHeader` | `""` | `ADDRESS_HEADER`, e.g. `X-Forwarded-For` |
| `xffDepth` | `""` | `XFF_DEPTH` (app default 1) |
| `bodySizeLimit` | `""` | `BODY_SIZE_LIMIT` (image default `20M`) |
| `existingSecret` | `""` | Secret with keys named after the env vars in [Secrets](#secrets) |
| `database.url` | `""` | Full `DB_URL`; string (stored in the chart's Secret) or `valueFrom` map |
| `database.host` | `""` | PostgreSQL host |
| `database.port` | `5432` | PostgreSQL port |
| `database.name` | `airtrail` | Database name |
| `database.username` | `airtrail` | Database user |
| `database.password` | `""` | Password; string (stored in the chart's Secret) or `valueFrom` map |
| `waitForDb.enabled` | `true` | Init container that waits for the database |
| `waitForDb.image` | `postgres:16-alpine` | Image providing `pg_isready` |
| `waitForDb.pullPolicy` | `IfNotPresent` | Pull policy |
| `waitForDb.resources` | `{}` | Init container resources |
| `oauth.enabled` | `false` | `OAUTH_ENABLED` |
| `oauth.issuerURL` | `""` | `OAUTH_ISSUER_URL` (required when enabled) |
| `oauth.clientID` | `""` | `OAUTH_CLIENT_ID` (required when enabled) |
| `oauth.clientSecret` | `""` | `OAUTH_CLIENT_SECRET`; string or `valueFrom` map |
| `oauth.tokenEndpointAuthMethod` | `""` | `client_secret_post` (app default) or `client_secret_basic` |
| `oauth.scope` | `""` | App default `openid profile` |
| `oauth.prompt` | `""` | `login`, `consent` or `select_account` |
| `oauth.autoRegister` | `true` | Create accounts on first OAuth login |
| `oauth.autoLogin` | `false` | Redirect to the provider automatically |
| `oauth.hidePasswordForm` | `false` | Hide the username/password form |
| `oauth.buttonText` | `""` | App default `Log in with SSO` |
| `oauth.allowInsecureHttp` | `false` | Allow a provider served over plain HTTP |
| `integrations.aeroDataBox.key` | `""` | AeroDataBox API key for flight lookups |
| `integrations.aeroDataBox.endpoint` | `""` | `rapidapi` (app default) or `direct` |
| `integrations.openAIP.key` | `""` | OpenAIP API key for the map overlay |
| `integrations.aircraftPhotos.enabled` | `""` | `true`/`false`: aircraft photos from Planespotters.net |
| `map.provider` | `""` | `openfreemap` (app default), `carto` or `protomaps` |
| `map.carto.apiKey` | `""` | CARTO API key |
| `map.protomaps.sourceKind` | `""` | `hosted` (app default), `pmtiles`, `tilejson` or `zxy` |
| `map.protomaps.apiKey` | `""` | Protomaps API key (hosted) |
| `map.protomaps.sourceUrl` | `""` | Self-hosted tile source URL |
| `map.protomaps.maxZoom` | `""` | App default 15 |
| `map.protomaps.assetsBaseUrl` | `""` | App default `https://protomaps.github.io/basemaps-assets` |
| `map.protomaps.language` | `""` | App default `en` |
| `map.lightStyleUrl` / `map.darkStyleUrl` | `""` | Raw MapLibre style URLs |
| `env` | `[]` | Extra env vars |
| `envFrom` | `[]` | Extra env sources |
| `extraVolumes` / `extraVolumeMounts` | `[]` | Extra volumes for the app container |
| `serviceAccount.create` | `true` | Create a ServiceAccount |
| `serviceAccount.annotations` | `{}` | ServiceAccount annotations |
| `serviceAccount.name` | `""` | Name; defaults to the fullname (or `default` when not created) |
| `resources` | requests 100m/256Mi, limit 512Mi | Container resources |
| `podAnnotations` / `podLabels` | `{}` | Extra pod metadata |
| `podSecurityContext` | non-root 1000:1000, fsGroup 1000, RuntimeDefault seccomp | Pod security context |
| `securityContext` | no privilege escalation, read-only root, drop ALL | Container security context (also used by `wait-for-db`) |
| `startupProbe` | `/api/ping`, up to 5 min | Startup probe (covers migrations) |
| `readinessProbe` | `/api/ping` every 10s | Readiness probe |
| `livenessProbe` | `/api/ping` every 20s | Liveness probe |
| `nodeSelector` / `tolerations` / `affinity` | empty | Scheduling |
| `service.type` | `ClusterIP` | Service type |
| `service.port` | `3000` | Service port |
| `persistence.enabled` | `true` | Uploads volume |
| `persistence.size` | `1Gi` | Size |
| `persistence.storageClass` | `""` | Storage class |
| `persistence.accessMode` | `ReadWriteOnce` | Access mode |
| `persistence.existingClaim` | `""` | Use an existing PVC |
| `ingress.enabled` | `true` | Create an Ingress |
| `ingress.className` | `nginx` | Ingress class |
| `ingress.host` | `airtrail.example.com` | Host |
| `ingress.annotations` | `{}` | Ingress annotations |
| `ingress.tls.enabled` | `false` | Enable TLS |
| `ingress.tls.secretName` | `""` | TLS Secret; empty uses the controller's default certificate |
| `networkPolicy.enabled` | `false` | Create a NetworkPolicy |
| `networkPolicy.ingressFrom` | `[]` | Peers allowed to reach the app; empty allows all |
| `networkPolicy.allowDNS` | `true` | Allow DNS egress |
| `networkPolicy.database.to` | `[]` | PostgreSQL peers; empty allows any destination |
| `networkPolicy.egressCIDRs` | `0.0.0.0/0` minus private ranges | HTTPS egress destinations |
| `networkPolicy.extraEgress` | `[]` | Extra egress rules |

## Render without installing

```bash
helm template airtrail ./charts/airtrail \
  --set ingress.host=airtrail.example.com \
  --set database.host=postgres.db.svc
```
