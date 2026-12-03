# Jackett Helm Chart

Helm chart for [Jackett](https://github.com/Jackett/Jackett), a proxy that translates Torznab/TorrentPotato queries from apps like Sonarr and Radarr into tracker-specific requests. It uses the [linuxserver.io image](https://github.com/linuxserver/docker-jackett).

## Prerequisites

- Kubernetes 1.19+
- Helm 3.1.0+
- A default StorageClass, or `persistence.storageClass` / `persistence.existingClaim`

## Installing the Chart

```bash
helm repo add xvilo https://xvilo.github.io/helm-charts
helm install my-release xvilo/jackett
```

## Uninstalling the Chart

```bash
helm delete my-release
```

The PersistentVolumeClaim `<fullname>-config` is deleted with the release, unless you supplied it via `persistence.existingClaim`.

## Setup

Jackett is configured in its web UI, not through the chart. After installing:

1. Open the UI (see the output of `helm install`, or `kubectl port-forward svc/<fullname> 9117:9117`).
2. Set an **admin password** at the bottom of the dashboard. Jackett has none by default, so anyone who can reach it can change settings.
3. Add indexers, then copy the Torznab feed URL and the API key into Sonarr/Radarr/etc. From inside the cluster use `http://<fullname>.<namespace>.svc:9117`.
4. FlareSolverr, an outgoing proxy and the base path are set on the same page. They are stored in `/config/Jackett/ServerConfig.json` on the PVC, together with the API key and the hashed admin password, so the chart has no Secret for them.

### Serving under a sub path

To serve Jackett at e.g. `https://example.com/jackett`, set the ingress path to `/jackett` **and** set "Base path override" in the Jackett UI to `/jackett`. The probes use `/health`, which keeps working with a base path.

### Indexer credentials key

Jackett encrypts the indexer credentials it stores in `/config` with a built-in key. You can supply your own through the `JACKETT_KEY` environment variable, e.g. from a Secret:

```yaml
env:
  - name: JACKETT_KEY
    valueFrom:
      secretKeyRef:
        name: jackett-key
        key: key
```

Set it before adding indexers: changing it later makes existing indexer credentials unreadable.

### Torrent blackhole

If you use Jackett's blackhole feature, mount a volume and set the blackhole directory in the UI to its path:

```yaml
volumes:
  - name: downloads
    persistentVolumeClaim:
      claimName: downloads
volumeMounts:
  - name: downloads
    mountPath: /downloads
```

### Running hardened (non-root, read-only root filesystem)

By default the container starts as root: the linuxserver.io init (s6-overlay) sets up the `abc` user from `PUID`/`PGID`, chowns `/config`, and then runs Jackett as that user. That is why the chart does not set `runAsNonRoot` or `readOnlyRootFilesystem`.

The image also [supports](https://docs.linuxserver.io/misc/non-root/) running as non-root and with a [read-only root filesystem](https://docs.linuxserver.io/misc/read-only/). Both need a writable `/run`, which `runVolume.enabled` provides:

```yaml
runVolume:
  enabled: true
podSecurityContext:
  runAsNonRoot: true
  runAsUser: 1000
  runAsGroup: 1000
  fsGroup: 1000
  seccompProfile:
    type: RuntimeDefault
securityContext:
  allowPrivilegeEscalation: false
  readOnlyRootFilesystem: true
  capabilities:
    drop:
      - ALL
```

In this mode `jackett.puid`, `pgid`, `umask` and `autoUpdate` have no effect, docker mods don't run, and you must make sure the `/config` volume is writable by the user (`fsGroup` does this for most volume types). Switching an existing install to this mode changes file ownership requirements; test it first. The chart fails if you set a non-root user or read-only root filesystem without `runVolume.enabled`, or together with `jackett.autoUpdate`.

## Parameters

### Jackett / image settings

| Parameter | Description | Default |
| --------- | ----------- | ------- |
| `image.repository` | Image repository | `linuxserver/jackett` |
| `image.tag` | Image tag | chart `appVersion` |
| `image.pullPolicy` | Image pull policy | `IfNotPresent` |
| `imagePullSecrets` | Image pull secrets | `[]` |
| `jackett.puid` | `PUID`: user ID Jackett runs as | `""` (image default 911) |
| `jackett.pgid` | `PGID`: group ID Jackett runs as | `""` (image default 911) |
| `jackett.tz` | `TZ`: time zone, e.g. `Europe/Amsterdam` | `""` (UTC) |
| `jackett.umask` | `UMASK` for files Jackett creates, e.g. `002` | `""` (022) |
| `jackett.autoUpdate` | `AUTO_UPDATE`: let Jackett update itself in the container. Lost on restart | `false` |
| `jackett.runOpts` | `RUN_OPTS`: extra Jackett arguments, e.g. `--Tracing` | `""` |
| `containerPort` | Port Jackett listens on in the container | `9117` |
| `env` | Extra environment variables | `[]` |
| `envFrom` | Extra environment sources | `[]` |

### Deployment

| Parameter | Description | Default |
| --------- | ----------- | ------- |
| `replicaCount` | `1`, or `0` to scale down. Higher values fail: Jackett supports a single instance | `1` |
| `nameOverride` | Override the chart name | `""` |
| `fullnameOverride` | Override the full resource name | `""` |
| `podAnnotations` | Pod annotations | `{}` |
| `podLabels` | Extra pod labels | `{}` |
| `podSecurityContext` | Pod security context | `{}` |
| `securityContext` | Container security context | `{}` |
| `runVolume.enabled` | Mount an in-memory emptyDir at `/run` (needed for non-root / read-only) | `false` |
| `runVolume.sizeLimit` | Size limit of that emptyDir | `""` |
| `resources` | Resource requests and limits | `{}` |
| `startupProbe` | Startup probe (`null` disables) | `GET /health`, up to 5 minutes |
| `livenessProbe` | Liveness probe (`null` disables) | `GET /health` every 30s |
| `readinessProbe` | Readiness probe (`null` disables) | `GET /health` every 10s |
| `volumes` | Extra volumes | `[]` |
| `volumeMounts` | Extra volume mounts | `[]` |
| `nodeSelector`, `tolerations`, `affinity` | Scheduling | empty |

The deployment uses the `Recreate` strategy and never mounts a service account token.

### Persistence

| Parameter | Description | Default |
| --------- | ----------- | ------- |
| `persistence.enabled` | Store `/config` on a PVC. When `false`, an emptyDir is used and settings are lost on restart | `true` |
| `persistence.existingClaim` | Use an existing PVC instead of creating `<fullname>-config` | `""` |
| `persistence.size` | PVC size | `5Gi` |
| `persistence.storageClass` | PVC storage class | `""` (cluster default) |
| `persistence.accessMode` | PVC access mode | `ReadWriteOnce` |
| `persistence.annotations` | PVC annotations, e.g. `helm.sh/resource-policy: keep` | `{}` |

### Service and ingress

| Parameter | Description | Default |
| --------- | ----------- | ------- |
| `service.type` | Service type | `ClusterIP` |
| `service.port` | Service port | `9117` |
| `service.nodePort` | Node port for `NodePort`/`LoadBalancer` | `""` |
| `service.annotations` | Service annotations | `{}` |
| `ingress.enabled` | Create an Ingress | `false` |
| `ingress.className` | Ingress class | `""` |
| `ingress.annotations` | Ingress annotations | `{}` |
| `ingress.hosts` | Hosts and paths | `chart-example.local` `/` |
| `ingress.tls` | TLS configuration | `[]` |

### NetworkPolicy

| Parameter | Description | Default |
| --------- | ----------- | ------- |
| `networkPolicy.enabled` | Create a NetworkPolicy | `false` |
| `networkPolicy.ingressFrom` | Peers allowed to reach the web port; empty allows all | `[]` |
| `networkPolicy.allowDNS` | Allow egress on port 53 | `true` |
| `networkPolicy.egressCIDRs` | `ipBlock`s allowed on any port (trackers) | `0.0.0.0/0` except private ranges |
| `networkPolicy.extraEgress` | Extra egress rules, e.g. to FlareSolverr or a proxy | `[]` |

With the default `egressCIDRs`, Jackett can't reach anything inside private ranges, including in-cluster FlareSolverr; add an `extraEgress` rule for it.
