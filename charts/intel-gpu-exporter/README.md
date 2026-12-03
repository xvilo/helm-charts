# Intel GPU Exporter Helm Chart

Helm chart for [intel-gpu-exporter](https://github.com/AndrewGolikov55/intel-gpu-exporter), a small Python exporter that runs `intel_gpu_top -J` and exposes the readings as Prometheus metrics (`igpu_*`: engine busy/wait/sema %, frequency, power, RC6, IMC bandwidth, interrupts). It is deployed as a DaemonSet, one pod per Intel GPU node.

## Prerequisites

- Kubernetes 1.21+, Helm 3
- Nodes with an Intel GPU using the `i915` driver
- Something that labels those nodes. The default `nodeSelector` is `intel.feature.node.kubernetes.io/gpu: "true"`, which is set by [Node Feature Discovery](https://github.com/kubernetes-sigs/node-feature-discovery) with the [Intel device plugin](https://github.com/intel/intel-device-plugins-for-kubernetes) NFD rules installed. Without NFD, label the nodes yourself or change `nodeSelector`.
- Optional: [prometheus-operator](https://github.com/prometheus-operator/prometheus-operator) CRDs for `serviceMonitor.enabled`.

## Installing the Chart

```bash
helm repo add xvilo https://xvilo.github.io/helm-charts
helm install intel-gpu-exporter xvilo/intel-gpu-exporter -n observability --create-namespace
```

## Uninstalling the Chart

```bash
helm delete intel-gpu-exporter -n observability
```

## Image version

Upstream publishes no versioned releases or tags; Docker Hub has only `latest` (built 2023-10-23, `linux/amd64` only). The chart pins that build by digest (`image.digest`), so the image cannot change under you. If you build your own image (for example from newer upstream source), set `image.repository`, `image.tag` and `image.digest: ""`.

The published image only reads `REFRESH_PERIOD_MS`. The upstream source on GitHub has since added `EXPORTER_PORT` and `LOG_LEVEL`, but no image with those changes has been published, so the chart does not expose them and the exporter always listens on port 9100.

## Security

Upstream documents the container as needing `privileged` mode and root, with `/dev/dri` mounted. `intel_gpu_top` reads the i915 perf PMU, which the kernel only allows with `CAP_SYS_ADMIN`/`CAP_PERFMON` or a relaxed `kernel.perf_event_paranoid`. The chart therefore keeps:

- `securityContext.privileged: true` (and `SYS_ADMIN`, which only matters when `privileged` is `false`)
- the upstream image's root user (the image sets no other user)
- a `hostPath` mount of `/dev/dri`

What the chart does restrict: the root filesystem is read-only (the exporter writes nothing), no ServiceAccount token is mounted (it never talks to the Kubernetes API), and an optional NetworkPolicy limits traffic to the metrics port with no egress.

Running without `privileged` (for example `privileged: false` with `capabilities.add: [PERFMON]` on kernel 5.8+) may work but has not been tested by this chart. Don't request the `gpu.intel.com/i915` device-plugin resource for the exporter: with the default `sharedDevNum: 1` it would take the GPU away from your real workloads.

## Metrics

Every pod serves `http://<pod-ip>:9100/metrics`. The Service load balances across nodes, so scrape the pods (or endpoints), not the Service address, to get one series per node.

### With prometheus-operator

```yaml
serviceMonitor:
  enabled: true
  labels:
    release: kube-prometheus-stack   # whatever your Prometheus selects on
```

`serviceMonitor.attachNodeName` (default `true`) adds a `node` label to every series.

### Without prometheus-operator

```yaml
scrape_configs:
  - job_name: intel-gpu-exporter
    kubernetes_sd_configs:
      - role: pod
        namespaces:
          names: [observability]
    relabel_configs:
      - source_labels: [__meta_kubernetes_pod_label_app_kubernetes_io_name]
        action: keep
        regex: intel-gpu-exporter
      - source_labels: [__meta_kubernetes_pod_container_port_name]
        action: keep
        regex: http
      - source_labels: [__meta_kubernetes_pod_node_name]
        target_label: node
```

## Configuration

### Exporter

| Parameter | Description | Default |
| --------- | ----------- | ------- |
| `refreshPeriodMs` | `intel_gpu_top` sample period in ms (`REFRESH_PERIOD_MS`); keep it at or below the scrape interval | `5000` |
| `env` | Extra environment variables | `[]` |
| `envFrom` | Extra environment sources | `[]` |

### Image

| Parameter | Description | Default |
| --------- | ----------- | ------- |
| `image.repository` | Image repository | `andrewgolikov55/intel-gpu-exporter` |
| `image.tag` | Image tag | chart `appVersion` (`latest`) |
| `image.digest` | Image digest; wins over the tag. Set `""` to pull by tag | digest of `latest` on Docker Hub |
| `image.pullPolicy` | Image pull policy | `IfNotPresent` |
| `imagePullSecrets` | Image pull secrets | `[]` |
| `nameOverride` | Override the chart name | `""` |
| `fullnameOverride` | Override the full resource name | `""` |

### DaemonSet

| Parameter | Description | Default |
| --------- | ----------- | ------- |
| `serviceAccount.create` | Create a ServiceAccount | `true` |
| `serviceAccount.automount` | Mount the ServiceAccount token | `false` |
| `serviceAccount.annotations` | ServiceAccount annotations | `{}` |
| `serviceAccount.name` | ServiceAccount name | generated |
| `podAnnotations` | Pod annotations | `{}` |
| `podLabels` | Extra pod labels | `{}` |
| `priorityClassName` | Pod priority class | `""` |
| `podSecurityContext` | Pod security context | `{}` |
| `securityContext` | Container security context (see [Security](#security)) | `privileged: true`, `capabilities.add: [SYS_ADMIN]`, `readOnlyRootFilesystem: true` |
| `livenessProbe` | Liveness probe | HTTP GET `/metrics`, every 30s |
| `readinessProbe` | Readiness probe | HTTP GET `/metrics`, every 10s |
| `resources` | Resource requests and limits | `{}` |
| `nodeSelector` | Node selector | `intel.feature.node.kubernetes.io/gpu: "true"` |
| `tolerations` | Tolerations | `[]` |
| `affinity` | Affinity | `{}` |
| `updateStrategy` | DaemonSet update strategy | `RollingUpdate`, `maxUnavailable: 1` |
| `devices.dri.enabled` | Mount the host's `/dev/dri` | `true` |
| `devices.dri.hostPath` | Host path of the DRI devices | `/dev/dri` |
| `devices.dri.mountPath` | Mount path in the container | `/dev/dri` |

### Service and monitoring

| Parameter | Description | Default |
| --------- | ----------- | ------- |
| `service.type` | Service type | `ClusterIP` |
| `service.port` | Service port (the container always listens on 9100) | `9100` |
| `service.annotations` | Service annotations | `{}` |
| `serviceMonitor.enabled` | Create a prometheus-operator ServiceMonitor | `false` |
| `serviceMonitor.namespace` | ServiceMonitor namespace | release namespace |
| `serviceMonitor.labels` | Extra ServiceMonitor labels | `{}` |
| `serviceMonitor.annotations` | ServiceMonitor annotations | `{}` |
| `serviceMonitor.interval` | Scrape interval | `30s` |
| `serviceMonitor.scrapeTimeout` | Scrape timeout | `10s` |
| `serviceMonitor.attachNodeName` | Add a `node` label from the pod's node | `true` |
| `serviceMonitor.relabelings` | Extra relabelings | `[]` |
| `serviceMonitor.metricRelabelings` | Metric relabelings | `[]` |
| `networkPolicy.enabled` | Create a NetworkPolicy: ingress only to port 9100, no egress | `false` |
| `networkPolicy.ingressFrom` | NetworkPolicy `from` peers allowed to scrape; empty allows all | `[]` |

With `networkPolicy.ingressFrom` set, `helm test` only passes if the test pod matches one of the peers.
