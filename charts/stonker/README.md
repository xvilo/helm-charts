# Stonker Helm Chart

Helm chart for Stonker, a self-hosted stocks & ETF portfolio tracker
([backend](https://github.com/xvilo/stonker-backend): Symfony API on FrankenPHP,
[frontend](https://github.com/xvilo/stonker-frontend): React SPA on nginx).

| Resource | What it is |
|---|---|
| `backend` Deployment + Service | Symfony API (FrankenPHP, port 8080) |
| `worker` Deployment | 1 replica running the scheduler: price fetch (weekdays 06:30), IBKR Flex pull (daily 07:00), retry of failed broker syncs (every 30 minutes) |
| `migrate` Job | Doctrine migrations, run after every install/upgrade (Helm hook) |
| `frontend` Deployment + Service | React SPA on nginx (port 80) |
| `Ingress` | routes `/api` to the backend, everything else to the frontend |
| `Secret` / `ConfigMap` | APP_SECRET, JWT passphrase, credentials given as plain strings; app config |
| `NetworkPolicy` | optional, see [Network policy](#network-policy) |

> **No database is bundled.** Provide an external Postgres (e.g. via the
> [Zalando postgres-operator](https://github.com/zalando/postgres-operator)) and
> point the chart at it, see [Database](#database).

## Prerequisites

- Kubernetes 1.21+
- Helm 3.8+
- PostgreSQL 16 (or set `database.serverVersion`)

## Versions

The backend and frontend are released separately. The chart's `appVersion` is
the backend version; `image.frontend.tag` pins the frontend release that goes
with it.

| Chart | Backend | Frontend |
|---|---|---|
| 0.2.0 | 0.3.0 | 0.4.0 |

## 1. Generate JWT signing keys (once)

The API signs login tokens with an RS256 key pair:

```bash
openssl genpkey -algorithm RSA -out private.pem -pkeyopt rsa_keygen_bits:4096
openssl pkey -in private.pem -pubout -out public.pem
```

For an encrypted private key, add `-aes256` to the first command and pass the
passphrase as `jwt.passphrase` (or `JWT_PASSPHRASE` in `existingSecret`).

## 2. Install

```bash
helm repo add xvilo https://xvilo.github.io/helm-charts
helm install stonker xvilo/stonker \
  --namespace stonker --create-namespace \
  --set ingress.host=stonker.example.com \
  --set-file jwt.privateKey=private.pem \
  --set-file jwt.publicKey=public.pem \
  --values db-values.yaml   # database.*, see Database below
```

Then open `https://<ingress.host>` and register. **Registration is open to
anyone who can reach `/api/register`**: restrict access at the ingress (VPN,
IP allow list, auth proxy) if the instance is reachable from the internet.

`APP_SECRET` is auto-generated and **persisted across upgrades** (the chart reads
back the existing Secret). It also encrypts stored broker credentials, so it must
stay stable: let the chart manage it, or set your own with `app.secret` or an
`APP_SECRET` key in `existingSecret`. Back it up.

> **Argo CD, Flux and other tools that render with `helm template`** cannot read
> back the generated value, so a new `APP_SECRET` would be generated on every
> sync. Set `app.secret` or use `existingSecret` with those tools.

Upgrades re-run migrations automatically:

```bash
helm upgrade stonker xvilo/stonker --reuse-values
```

## TLS

With [cert-manager](https://cert-manager.io) + ingress-nginx:

```bash
--set ingress.tls.enabled=true \
--set 'ingress.annotations.cert-manager\.io/cluster-issuer=letsencrypt-prod'
```

The certificate Secret defaults to `<fullname>-tls`; set `ingress.tls.secretName`
to use another.

## Database

The chart connects to an external Postgres via
`DATABASE_HOST/PORT/NAME/USER/PASSWORD/SERVER_VERSION`. Each `database.*` value is
a string **or** a Kubernetes-native object (rendered verbatim), so the user and
password can come straight from an operator-managed Secret. A plain-string
password is stored in the chart's Secret, not in the pod spec.

With the **Zalando postgres-operator**, which creates a Secret (keys `username` /
`password`) named like `<role>.<cluster>.credentials.postgresql.acid.zalan.do`,
a `db-values.yaml`:

```yaml
database:
  host: stonker-db.my-namespace.svc.cluster.local   # the operator's cluster service
  name: stonker
  port: 5432
  serverVersion: "16"
  user:
    valueFrom:
      secretKeyRef:
        name: stonker.stonker-db.credentials.postgresql.acid.zalan.do
        key: username
  password:
    valueFrom:
      secretKeyRef:
        name: stonker.stonker-db.credentials.postgresql.acid.zalan.do
        key: password
```

For a plain managed DB you can use strings instead:

```bash
--set database.host=your-db --set database.name=stonker \
--set database.user=stonker --set database.password=secret
```

The migration Job and a `wait-for-db` init container in every backend-image pod
use this connection, so rollout waits until the database is reachable.

## Market data

Prices are fetched by the worker from, in order: EODHD (`marketData.eodhdApiKey`,
free tier 20 calls/day), Yahoo Finance (no key, unofficial and rate limited) and
Twelve Data (`marketData.twelveDataApiKey`). OpenFIGI resolves ISINs to tickers
for imported instruments and works without a key at a lower rate limit.

Each `marketData.*` value accepts **either** a string **or** a Kubernetes-native
object rendered verbatim as the env var's source:

```yaml
marketData:
  eodhdApiKey:
    valueFrom:
      secretKeyRef:
        name: stonker-market-data   # a Secret you manage
        key: eodhd
```

String API keys and the Yahoo cookie are stored in the chart's Secret. Empty
values are omitted, so the image's `.env` default applies. The keys are also
injected into the backend so one-off commands work, e.g.
`kubectl exec deploy/stonker-stonker-backend -- php bin/console app:prices:fetch`.
Other commands: `app:prices:backfill`, `app:brokers:sync`,
`app:instruments:resolve`, `app:cleanup`.

## Keeping credentials in your own Secret

Set `existingSecret` to a Secret whose keys are loaded as environment variables
into the backend, worker and migration pods. Its keys take precedence over the
chart's Secret, so it can hold any of `APP_SECRET`, `JWT_PASSPHRASE`,
`DATABASE_PASSWORD`, `EODHD_API_KEY`, `TWELVEDATA_API_KEY`, `OPENFIGI_API_KEY`
and `YAHOO_COOKIE`:

```bash
kubectl create secret generic stonker-credentials -n stonker \
  --from-literal=APP_SECRET="$(openssl rand -hex 16)" \
  --from-literal=EODHD_API_KEY=...
```

The JWT key pair has its own option, `jwt.existingSecret`: a Secret with
`private.pem` and `public.pem` keys.

## Security

Every pod runs without a service account token, with the `RuntimeDefault`
seccomp profile and `allowPrivilegeEscalation: false`.

Both images run as root (FrankenPHP and the stock nginx image listening on port
80), so the chart does **not** enable `runAsNonRoot`, `readOnlyRootFilesystem` or
dropping all capabilities by default. Enabling them is untested: the backend
writes to `/app/var` (Symfony cache, logs, rate-limiter state), `/data` and
`/config` (Caddy), and nginx needs root (or a different image) to bind port 80.

## Network policy

With `networkPolicy.enabled=true` the chart creates two NetworkPolicies:

- backend, worker and migration pods: inbound on 8080 from `networkPolicy.ingressFrom`
  (anyone when empty); outbound DNS, Postgres on `database.port` (to
  `networkPolicy.databaseTo`, anywhere when empty), HTTPS to
  `networkPolicy.egressCIDRs` (public addresses by default) and
  `networkPolicy.extraEgress`.
- frontend pods: inbound on 80 from `networkPolicy.ingressFrom`; no outbound traffic.

Example for ingress-nginx and a Zalando cluster:

```yaml
networkPolicy:
  enabled: true
  ingressFrom:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: ingress-nginx
  databaseTo:
    - podSelector:
        matchLabels:
          cluster-name: stonker-db
```

## Uninstalling

```bash
helm uninstall stonker -n stonker
```

The database is external and is not touched.

## Parameters

### Images

| Parameter | Description | Default |
|---|---|---|
| `image.backend.repository` | Backend image | `ghcr.io/xvilo/stonker-backend` |
| `image.backend.tag` | Backend tag | `""` (chart `appVersion`) |
| `image.backend.pullPolicy` | Backend pull policy | `IfNotPresent` |
| `image.frontend.repository` | Frontend image | `ghcr.io/xvilo/stonker-frontend` |
| `image.frontend.tag` | Frontend tag | `0.4.0` |
| `image.frontend.pullPolicy` | Frontend pull policy | `IfNotPresent` |
| `imagePullSecrets` | Pull secrets for all pods | `[]` |
| `nameOverride` | Override the chart name in resource names and labels | `""` |
| `fullnameOverride` | Override the resource name prefix (`<release>-<chart>`). Renames the APP_SECRET Secret on existing releases | `""` |

### Components

| Parameter | Description | Default |
|---|---|---|
| `backend.replicas` | Backend replicas (stateless, can scale) | `1` |
| `backend.resources` | Backend resources | requests `100m`/`192Mi`, limit `512Mi` |
| `worker.enabled` | Run the scheduler worker. Without it nothing is fetched automatically | `true` |
| `worker.timeLimit` | Seconds before the worker exits and is restarted (`--time-limit`) | `3600` |
| `worker.extraArgs` | Extra `messenger:consume` arguments, e.g. `--memory-limit=200M` | `[]` |
| `worker.resources` | Worker resources | requests `50m`/`128Mi`, limit `256Mi` |
| `frontend.replicas` | Frontend replicas | `1` |
| `frontend.resources` | Frontend resources | requests `25m`/`32Mi`, limit `64Mi` |
| `migrate.resources` | Migration Job resources | `{}` |

### Application

| Parameter | Description | Default |
|---|---|---|
| `app.env` | `APP_ENV` | `prod` |
| `app.debug` | `APP_DEBUG`; shows stack traces, never on a public instance | `false` |
| `app.secret` | `APP_SECRET`; empty = generated once and kept | `""` |
| `app.trustedProxies` | `TRUSTED_PROXIES` for `X-Forwarded-*` | `10.0.0.0/8,172.16.0.0/12,192.168.0.0/16` |
| `app.corsAllowOrigin` | `CORS_ALLOW_ORIGIN` regex | `""` (`^https?://<ingress.host>$`) |
| `app.defaultUri` | `DEFAULT_URI` for URLs built outside requests | `""` (`https://<ingress.host>`) |
| `existingSecret` | Secret loaded as env vars into backend, worker and migration pods; wins over the chart's Secret | `""` |
| `jwt.existingSecret` | Secret with `private.pem` and `public.pem` | `""` |
| `jwt.privateKey` | PEM private key (use `--set-file`) | `""` |
| `jwt.publicKey` | PEM public key (use `--set-file`) | `""` |
| `jwt.passphrase` | `JWT_PASSPHRASE` for an encrypted private key | `""` |
| `marketData.eodhdApiKey` | `EODHD_API_KEY` (string or env source object) | `""` |
| `marketData.twelveDataApiKey` | `TWELVEDATA_API_KEY` | `""` |
| `marketData.openFigiApiKey` | `OPENFIGI_API_KEY` | `""` |
| `marketData.yahooUserAgent` | `YAHOO_USER_AGENT` | `""` (browser UA from the image) |
| `marketData.yahooCookie` | `YAHOO_COOKIE` (`A1=...; A3=...; A1S=...`) | `""` (fetched automatically) |
| `database.host` | `DATABASE_HOST` (**required**) | `""` |
| `database.port` | `DATABASE_PORT` | `5432` |
| `database.name` | `DATABASE_NAME` (**required**) | `""` |
| `database.user` | `DATABASE_USER` (string or env source object) | `""` |
| `database.password` | `DATABASE_PASSWORD` (string or env source object) | `""` |
| `database.serverVersion` | `DATABASE_SERVER_VERSION` | `"16"` |
| `env` | Extra env vars for backend, worker and migration containers | `[]` |
| `envFrom` | Extra envFrom sources for backend, worker and migration containers | `[]` |

### Pods

| Parameter | Description | Default |
|---|---|---|
| `podAnnotations` | Annotations for every pod | `{}` |
| `podSecurityContext` | Pod security context for every pod | `seccompProfile: RuntimeDefault` |
| `securityContext` | Container security context for every container | `allowPrivilegeEscalation: false` |
| `nodeSelector` | Node selector for every pod | `{}` |
| `tolerations` | Tolerations for every pod | `[]` |
| `affinity` | Affinity for every pod | `{}` |

To remove a default security setting, set it to `null`, e.g.
`--set securityContext.allowPrivilegeEscalation=null`.

### Ingress

| Parameter | Description | Default |
|---|---|---|
| `ingress.enabled` | Create the Ingress | `true` |
| `ingress.className` | Ingress class | `nginx` |
| `ingress.host` | Host name; also the default for `DEFAULT_URI` and CORS | `stonker.example.com` |
| `ingress.annotations` | Ingress annotations | `{}` |
| `ingress.tls.enabled` | Enable TLS | `false` |
| `ingress.tls.secretName` | TLS Secret | `""` (`<fullname>-tls`) |

### Network policy

| Parameter | Description | Default |
|---|---|---|
| `networkPolicy.enabled` | Create the NetworkPolicies | `false` |
| `networkPolicy.ingressFrom` | Peers allowed to reach the backend and frontend; empty = anyone | `[]` |
| `networkPolicy.allowDNS` | Allow DNS on port 53 | `true` |
| `networkPolicy.databaseTo` | Peers allowed for Postgres; empty = anywhere | `[]` |
| `networkPolicy.egressCIDRs` | `ipBlock`s allowed on port 443 | `0.0.0.0/0` except private ranges |
| `networkPolicy.extraEgress` | Extra egress rules for backend-image pods | `[]` |
