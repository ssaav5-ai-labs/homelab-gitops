# homelab-gitops

[![ci](https://github.com/ssaav5-ai-labs/homelab-gitops/actions/workflows/ci.yml/badge.svg)](https://github.com/ssaav5-ai-labs/homelab-gitops/actions/workflows/ci.yml) ![last commit](https://img.shields.io/github/last-commit/ssaav5-ai-labs/homelab-gitops) [![handbook](https://img.shields.io/badge/docs-handbook-0b7285)](https://ssaav5-ai-labs.github.io/handbook/)

**Everything running on the k3s cluster, declared in Git and applied by Argo CD. People and AI agents change the cluster the same way: a reviewed pull request.**

Part of [ssaav5-ai-labs](https://github.com/ssaav5-ai-labs): an AI-native platform engineering lab, production-inspired, where AI agents operate Kubernetes behind human approval gates.

![Argo CD applications view: every app in the lab, from Argo CD itself to Hermes and Chaos Mesh, managed from this repo](docs/assets/argocd-apps.png)

![chaos-lab alert rules in Grafana Cloud, synced from this repo by CI: SLO burn-rate, OOM, traffic-failing and pod-not-ready rules](docs/assets/grafana-chaos-lab-alerts.png)

<sub>Alert rules for the game-day app, written in this repo and synced to Grafana Cloud by CI. Multi-window burn-rate alerts on a 99% SLO plus fast symptom alerts.</sub>

## What this shows

- **Git is the only write path.** Argo CD (app-of-apps) applies this repo. AI agents have no direct write access to desired state, and people make changes through the same reviewed path. A new file in `apps/` becomes a new application.
- **Secrets live in Git, safely.** Values are encrypted with SOPS and age and decrypted in-cluster by KSOPS. CI fails on any plain `kind: Secret`.
- **Policy is tested, not assumed.** CI runs gitleaks, shellcheck, kubeconform on every Helm and Kustomize render, version-pin checks, alert-rule tests and an admission-policy test suite for the agents' RBAC.
- **Observability as code.** Grafana-managed alert rules live here and are synced to Grafana Cloud by CI; alerts reach Slack and the Hermes agent.
- **A platform for AI agents.** A vendor-neutral LLM gateway with per-client virtual keys and fallbacks, Hermes, the SRE crews, Chaos Mesh and a sacrificial `chaos-lab` app with an SLO for game days.

## Where this sits

This repo is the highlighted layer.

```mermaid
flowchart TB
    HB["<b>handbook</b><br/>40+ ADRs · 14 playbooks · runbooks<br/>written for engineers and AI agents"]

    subgraph AI["AI operations · homelab-agents"]
        direction LR
        H["Hermes<br/>triages alerts in Slack"] --> C["CrewAI SRE crews<br/>read-only MCP tools"]
        H --> R["lab-remediate<br/>allow-listed fixes,<br/>rate limits + breaker"]
        X["Chaos runner<br/>scores every incident"]
    end

    subgraph PL["Platform · homelab-gitops"]
        direction LR
        A["Argo CD app-of-apps<br/>SOPS-encrypted secrets"]
        G["LLM gateway<br/>fast · code · reason"]
        M["Grafana Cloud<br/>alert rules as code"]
    end

    subgraph IN["Infrastructure · homelab-infra"]
        direction LR
        K["k3s HA<br/>3 etcd servers + kube-vip"]
        P["Proxmox<br/>3 nodes, OpenTofu"]
    end

    HB -. "decisions and playbooks" .-> AI
    AI -->|"pull requests"| PL
    PL -->|"Argo CD sync"| IN

    style PL fill:#fff4d6,stroke:#e8590c,stroke-width:3px
```

## Key design choices

| Choice | Why | Decision |
|---|---|---|
| Slim, self-managed Argo CD with app-of-apps | One reconciler for everything, including itself | [ADR-0019](https://github.com/ssaav5-ai-labs/handbook/blob/main/docs/decisions/0019-gitops-with-argo-cd-app-of-apps.md) |
| Secrets in Git with SOPS + age + KSOPS | No external vault to run; every change reviewed | [ADR-0020](https://github.com/ssaav5-ai-labs/handbook/blob/main/docs/decisions/0020-secrets-in-git-with-sops-age-ksops.md) |
| Grafana Cloud free tier, alert rules synced from Git by CI | Managed storage and alerting on 8 GB nodes; rules still reviewed | [ADR-0021](https://github.com/ssaav5-ai-labs/handbook/blob/main/docs/decisions/0021-grafana-cloud-for-monitoring.md), [ADR-0026](https://github.com/ssaav5-ai-labs/handbook/blob/main/docs/decisions/0026-grafana-managed-alert-rules-synced-from-git-by-ci.md) |
| LLM gateway on k3s with per-client virtual keys | Vendor-neutral model access with budgets and fallbacks per client | [ADR-0022](https://github.com/ssaav5-ai-labs/handbook/blob/main/docs/decisions/0022-llm-gateway-on-k3s.md), [ADR-0025](https://github.com/ssaav5-ai-labs/handbook/blob/main/docs/decisions/0025-gateway-virtual-keys-with-postgres.md) |
| Argo CD apps delete their resources; stateful data kept | Clean removals without losing data | [ADR-0032](https://github.com/ssaav5-ai-labs/handbook/blob/main/docs/decisions/0032-argo-cd-apps-delete-resources-stateful-data-kept.md) |
| Claude and agents change the lab only through PRs | One audited path for humans and AI | [ADR-0038](https://github.com/ssaav5-ai-labs/handbook/blob/main/docs/decisions/0038-claude-coordinates-changes-gitops-only-write-path.md) |

## How it's run

Built through AI-first playbooks: [04 Argo CD](https://github.com/ssaav5-ai-labs/handbook/blob/main/playbooks/04-argocd/PLAYBOOK.md), [05 monitoring and gateway](https://github.com/ssaav5-ai-labs/handbook/blob/main/playbooks/05-monitoring-gateway/PLAYBOOK.md), [06 Hermes](https://github.com/ssaav5-ai-labs/handbook/blob/main/playbooks/06-hermes/PLAYBOOK.md) and [07 SRE crews](https://github.com/ssaav5-ai-labs/handbook/blob/main/playbooks/07-sre-crews/PLAYBOOK.md). Day-two operations are in the handbook's [platform runbooks](https://ssaav5-ai-labs.github.io/handbook/domains/platform/).

## Layout

```
bootstrap/   versions.env, argocd/values.yaml, install.sh, root.yaml, project.yaml
apps/        one Argo CD Application per file (the root app watches this folder)
platform/    what the apps deploy: monitoring, llm-gateway, hermes, sre-crews, chaos-mesh, chaos-lab, ...
scripts/     checks used by CI
.sops.yaml   which files SOPS encrypts, for which age key
```

- `bootstrap/install.sh` installs Argo CD with Helm exactly once; after that Argo CD manages itself from `apps/argocd.yaml`.
- `apps/` is watched by the `root` Application — a new file here becomes a new app.
- Files named `*.enc.yaml` are SOPS-encrypted (values only); KSOPS decrypts them while Argo CD renders manifests.

## Local workflow

- Work in the dev container (`devpod up .`); `kubectl`, `helm`, `sops`, `age` and the Argo CD CLI are there.
- Never commit a plain `kind: Secret` — CI fails on it. Encrypt with `sops edit`.
- Never push to `main`; open a PR. Merging to `main` changes the cluster within ~3 minutes.

## What I'd do next

- Move alert delivery to Hermes from polling to an in-cluster webhook ([ADR-0024](https://github.com/ssaav5-ai-labs/handbook/blob/main/docs/decisions/0024-alerts-to-hermes-by-polling-then-in-cluster-webhook.md)).
- Deploy a plain Backstage IDP from here as the first AI-factory product ([ADR-0034](https://github.com/ssaav5-ai-labs/handbook/blob/main/docs/decisions/0034-plain-backstage-for-the-idp.md), proposed).

## For AI agents

Read [the handbook](https://github.com/ssaav5-ai-labs/handbook) first, then `AGENTS.md`. Never render, exec into or print anything that decrypts secrets.
