# gitlab-helm-chart

A Validated Patterns **building block**: a working GitLab on OpenShift at demo
footprint — a single-pod GitLab CE with its own PostgreSQL and Redis, exposed
through an edge-terminated Route. Consumed by patterns (e.g.
[tssc-validated-pattern](https://github.com/tkiss28/tssc-validated-pattern))
through one clustergroup application entry.

## Why this shape

- **Small and prereq-free.** One GitLab pod (250m/1Gi), one PostgreSQL, one
  Redis, three RWO PVCs on the cluster default StorageClass. No operator, no
  cert-manager, no object storage, no OLM subscription — TLS comes from the
  OpenShift router's edge termination.
- **OpenShift-tailored.** The pod needs `privileged`/`anyuid` SCCs (it is a
  GitLab Omnibus image); the chart renders the bindings. The Route carries a
  300 s HAProxy timeout because repository imports and pipeline `git push`
  run past the 30 s default.
- **Seeding stays with the consumer.** This chart delivers GitLab itself.
  Everything pattern-specific — groups, repositories, labels, webhooks,
  access tokens, Pipelines-as-Code wiring — belongs to the consuming
  pattern's seeding Job, which drives GitLab through the Route and the API.

## Provenance

Extracted from `tssc-validated-pattern/components/gitlab` (itself adapted
from `redhat-ads-tech/ocp-app-platform-demo-helm` v1.4.2), where it runs the
reference SSC demo. The GitLab image is `quay.io/redhat-gpte/gitlab` — Red
Hat GPTE's workshop packaging of the official GitLab Omnibus as a single
container. It is **demo-grade**: frozen at 17.4.1, no upgrade path, committed
default credentials. For a supported, upgradable GitLab use the
[GitLab Operator](https://docs.gitlab.com/operator/) instead (at roughly
~10x the footprint).

## What the chart renders

| Resource | Notes |
|---|---|
| `Deployment/gitlab` | single-pod Omnibus GitLab, data on a 10Gi PVC |
| `Deployment/gitlab-postgresql`, `Deployment/gitlab-redis` | non-HA backends, 10Gi PVCs each |
| `Route/gitlab` | `gitlab-<namespace>.<cluster.subdomain>`, edge TLS, 300 s timeout |
| `ConfigMap/cm-create-root-pat` | rails script mounted at `/scripts` in the GitLab pod — the interface a seeding Job uses to mint the root personal access token (`oc exec` into the `app=gitlab` pod) |
| `Secret/gitlab-secret` | rendered from non-secret values (DB password, key bases) |
| `Secret/<rootPasswordSecret>` | rendered only when `gitlab.rootPassword` is set; otherwise an external mechanism (e.g. External Secrets Operator) must create it with a `password` key |
| ServiceAccount + SCC RoleBindings | `anyuid` ClusterRoleBinding, `privileged`/`admin` RoleBindings |

Intra-component Argo CD sync waves (`-2`…`2`) are kept, so the chart drops
into a wave-ordered pattern unchanged.

## Values

| Value | Default | Notes |
|---|---|---|
| `cluster.subdomain` | `""` | apps subdomain, no leading dot; the only required value (unless `gitlab.host` is set) |
| `gitlab.image` | `quay.io/redhat-gpte/gitlab:17.4.1` | |
| `gitlab.host` | `""` | explicit public hostname; derived from `cluster.subdomain` when empty |
| `gitlab.pvcSize` | `10Gi` | repository/data PVC |
| `gitlab.rootPassword` | `""` | set to have the chart render the root password Secret |
| `gitlab.rootPasswordSecret` | `gitlab-root-password` | name of the Secret the Deployment reads `GITLAB_ROOT_PASSWORD` from |
| `gitlab.keyBase.*` | demo values | encrypted-column keys; changing after first boot orphans stored credentials |
| `gitlab.smtp.*`, `gitlab.email.*`, `gitlab.rootEmail` | demo values | |
| `postgresql.image` / `postgresql.pvcSize` | GPTE 14 image / `10Gi` | `dbUser`/`dbPassword`/`dbName` also settable |
| `redis.image` / `redis.pvcSize` | `redis:6.2.6` / `10Gi` | |

## Consuming from a pattern (clustergroup entry)

Unpublished, consume via git reference (single-source style, no
`chartVersion`):

```yaml
gitlab:
  repoURL: https://github.com/tkiss28/gitlab-helm-chart.git
  targetRevision: main
  path: .
  namespace: gitlab
  overrides:
    cluster:
      subdomain: apps.cluster-abcde.example.com
    gitlab:
      rootPasswordSecret: tssc-gitlab-root-password
```

Once published to `charts.validatedpatterns.io`, switch to the
`chart: gitlab` + `chartVersion:` multisource style.

## Troubleshooting

**Login fails on a fresh install and `User.find(1)` does not exist.** The
image creates the root account (`db:seed_fu` → `db/fixtures/production/003_admin.rb`,
reading `GITLAB_ROOT_PASSWORD`) only during first boot. If that seed step
fails — most commonly because the password is rejected by GitLab's complexity
check ("must not contain commonly used combinations of words and letters";
`gitlab-devtest` fails, a random 16-character string passes) — the container
exits 1, restarts, and the second boot sees an existing schema and skips
seeding entirely. GitLab then comes up looking healthy but with zero users.
Two preventions:

- Use a strong `gitlab.rootPassword` at install time.
- If it already happened, re-run the seed step (it is idempotent while the
  users table is empty):

```bash
kubectl -n gitlab exec deploy/gitlab -- ./bin/rails db:seed_fu
```

Consumers that seed GitLab (like tssc's initialization Job) should self-heal:
before minting the root PAT, check `User.count`, and run `db:seed_fu` when it
is zero.

## Development

```bash
make lint        # helm lint
make unittests   # helm unittest (plugin required)
make template    # render smoke test
```
