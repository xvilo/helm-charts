# iSponsorBlockTV Helm Chart

Helm chart for [iSponsorBlockTV](https://github.com/dmunozv04/iSponsorBlockTV), which connects to the YouTube app on your TV and skips SponsorBlock segments and ads.

## Prerequisites

- Kubernetes 1.19+
- Helm 3.1.0+

## Installing the Chart

```bash
helm repo add xvilo https://xvilo.github.io/helm-charts
helm install my-release xvilo/isponsorblocktv -f my-values.yaml
```

At least one device in `config.devices` is required; without one the app exits and the pod restarts.

## Pairing a device

You need a `screen_id` for every device. Run the setup in a throwaway pod, pair with the code shown in the YouTube app's settings (Settings → Link with TV code), and copy the printed config into your values:

```bash
kubectl run isponsorblocktv-setup --rm -it --restart=Never \
  --image=ghcr.io/dmunozv04/isponsorblocktv:v2.11.0 \
  --command -- sh -c 'python3 main.pyc --data /tmp setup-cli && cat /tmp/config.json'
```

Auto discovery during setup only finds devices on the same network as the pod; pairing with a TV code works from anywhere.

## Uninstalling the Chart

```bash
helm delete my-release
```

## Configuration

### App configuration

`config` is rendered as `config.json` and stored in a Secret. To manage it yourself, create a Secret with a `config.json` key and set `existingSecret`; the `config` block is then ignored.

| Parameter | Description | Default |
| --------- | ----------- | ------- |
| `config.devices` | Devices to connect to: `screen_id`, `name`, `offset` (ms) | `[]` |
| `config.apikey` | YouTube Data API key, required for `channel_whitelist` | `""` |
| `config.skip_categories` | SponsorBlock categories to skip | `[sponsor, selfpromo, intro, outro, music_offtopic, interaction, exclusive_access, preview, filler, hook]` |
| `config.channel_whitelist` | Channels never skipped: `id`, `name` | `[]` |
| `config.skip_count_tracking` | Report skips back to SponsorBlock | `true` |
| `config.mute_ads` | Mute ads | `true` |
| `config.skip_ads` | Press "Skip Ad" when available | `true` |
| `config.minimum_skip_length` | Don't skip segments shorter than this (seconds) | `1` |
| `config.auto_play` | Keep autoplay enabled on the device | `true` |
| `config.join_name` | Name shown on the TV when connecting | `iSponsorBlockTV` |
| `config.use_proxy` | Use `HTTP_PROXY`/`HTTPS_PROXY`/`NO_PROXY` from `env` | `false` |
| `config.sponsorblock_api_url` | SponsorBlock API server | `https://sponsor.ajay.app/api/` |
| `existingSecret` | Existing Secret with a `config.json` key | `""` |

### Deployment

| Parameter | Description | Default |
| --------- | ----------- | ------- |
| `image.repository` | Image repository | `ghcr.io/dmunozv04/isponsorblocktv` |
| `image.tag` | Image tag without the `v` prefix | chart `appVersion` |
| `image.pullPolicy` | Image pull policy | `IfNotPresent` |
| `imagePullSecrets` | Image pull secrets | `[]` |
| `debug` | Pass `--debug` | `false` |
| `httpTracing` | Pass `--http-tracing` | `false` |
| `extraArgs` | Extra command line arguments | `[]` |
| `env` | Extra environment variables | `[]` |
| `envFrom` | Extra environment sources | `[]` |
| `serviceAccount.create` | Create a ServiceAccount (its token is never mounted) | `true` |
| `serviceAccount.name` | ServiceAccount name | generated |
| `serviceAccount.annotations` | ServiceAccount annotations | `{}` |
| `podAnnotations` | Pod annotations | `{}` |
| `podSecurityContext` | Pod security context | non-root (1000), `RuntimeDefault` seccomp |
| `securityContext` | Container security context | read-only root FS, no privilege escalation, all capabilities dropped |
| `resources` | Resource requests and limits | `{}` |
| `nodeSelector`, `tolerations`, `affinity` | Scheduling | empty |
| `networkPolicy.enabled` | Create a NetworkPolicy: no ingress, egress only DNS and HTTPS | `false` |
| `networkPolicy.allowDNS` | Allow egress on port 53 | `true` |
| `networkPolicy.egressCIDRs` | `ipBlock`s allowed on port 443 | `0.0.0.0/0` except private ranges |
| `networkPolicy.extraEgress` | Extra egress rules | `[]` |

The deployment always runs a single pod with the `Recreate` strategy, since two instances connected to the same device would fight over it. Changing `config` restarts the pod.

### Using a proxy

```yaml
config:
  use_proxy: true
env:
  - name: HTTPS_PROXY
    value: http://proxy.example:3128
```
