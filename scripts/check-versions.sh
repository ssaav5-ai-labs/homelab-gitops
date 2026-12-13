#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$SCRIPT_DIR"

source bootstrap/versions.env
FAIL=0

if [[ -f apps/argocd.yaml ]]; then
  echo "=== Checking ARGOCD_CHART_VERSION vs apps/argocd.yaml ==="
  APP_REV=$(grep 'targetRevision:' apps/argocd.yaml | head -1 | sed 's/.*targetRevision:\s*//' | tr -d '"')
  if [[ "$APP_REV" != "$ARGOCD_CHART_VERSION" ]]; then
    echo "FAIL: ARGOCD_CHART_VERSION=$ARGOCD_CHART_VERSION but apps/argocd.yaml targetRevision=$APP_REV" >&2
    FAIL=1
  else
    echo "OK: ARGOCD_CHART_VERSION=$ARGOCD_CHART_VERSION matches apps/argocd.yaml"
  fi

  echo ""
  echo "=== Checking KSOPS_VERSION vs bootstrap/argocd/values.yaml ==="
  VALUES_TAG=$(grep 'viaductoss/ksops:' bootstrap/argocd/values.yaml | sed 's/.*viaductoss\/ksops://' | tr -d '"')
  if [[ "$VALUES_TAG" != "$KSOPS_VERSION" ]]; then
    echo "FAIL: KSOPS_VERSION=$KSOPS_VERSION but values.yaml tag=$VALUES_TAG" >&2
    FAIL=1
  else
    echo "OK: KSOPS_VERSION=$KSOPS_VERSION matches values.yaml"
  fi

  echo ""
  echo "=== Checking K8S_MONITORING_CHART_VERSION vs apps/monitoring.yaml ==="
  MON_REV=$(grep -A1 'k8s-monitoring' apps/monitoring.yaml | grep 'targetRevision' | sed 's/.*targetRevision:\s*//' | tr -d '"')
  if [[ "$MON_REV" != "$K8S_MONITORING_CHART_VERSION" ]]; then
    echo "FAIL: K8S_MONITORING_CHART_VERSION=$K8S_MONITORING_CHART_VERSION but apps/monitoring.yaml targetRevision=$MON_REV" >&2
    FAIL=1
  else
    echo "OK: K8S_MONITORING_CHART_VERSION=$K8S_MONITORING_CHART_VERSION matches apps/monitoring.yaml"
  fi

  echo ""
  echo "=== Checking PROM_OPERATOR_CRDS_CHART_VERSION vs apps/prometheus-operator-crds.yaml ==="
  CRDS_REV=$(grep 'targetRevision:' apps/prometheus-operator-crds.yaml | sed 's/.*targetRevision:\s*//' | tr -d '"')
  if [[ "$CRDS_REV" != "$PROM_OPERATOR_CRDS_CHART_VERSION" ]]; then
    echo "FAIL: PROM_OPERATOR_CRDS_CHART_VERSION=$PROM_OPERATOR_CRDS_CHART_VERSION but apps/prometheus-operator-crds.yaml targetRevision=$CRDS_REV" >&2
    FAIL=1
  else
    echo "OK: PROM_OPERATOR_CRDS_CHART_VERSION=$PROM_OPERATOR_CRDS_CHART_VERSION matches apps/prometheus-operator-crds.yaml"
  fi

  echo ""
  echo "=== Checking CHAOS_MESH_CHART_VERSION vs apps/chaos-mesh.yaml ==="
  CM_REV=$(grep -A1 'chart: chaos-mesh' apps/chaos-mesh.yaml | grep 'targetRevision' | sed 's/.*targetRevision:\s*//' | tr -d '"')
  if [[ "$CM_REV" != "$CHAOS_MESH_CHART_VERSION" ]]; then
    echo "FAIL: CHAOS_MESH_CHART_VERSION=$CHAOS_MESH_CHART_VERSION but apps/chaos-mesh.yaml targetRevision=$CM_REV" >&2
    FAIL=1
  else
    echo "OK: CHAOS_MESH_CHART_VERSION=$CHAOS_MESH_CHART_VERSION matches apps/chaos-mesh.yaml"
  fi

  echo ""
  echo "=== Checking CHAOS_MESH_IMAGE and CHAOS_DAEMON_IMAGE vs platform/chaos-mesh/chart-values.yaml ==="
  for pair in "chaos-mesh/chaos-mesh:CHAOS_MESH_IMAGE" "chaos-mesh/chaos-daemon:CHAOS_DAEMON_IMAGE"; do
    repo="${pair%%:*}"; var="${pair##*:}"
    tag=$(grep -A1 "repository: ${repo}\$" platform/chaos-mesh/chart-values.yaml | grep 'tag:' | sed 's/.*tag:\s*//')
    if [[ "ghcr.io/${repo}:${tag}" != "${!var}" ]]; then
      echo "FAIL: ${var}=${!var} but chart-values.yaml has ghcr.io/${repo}:${tag}" >&2
      FAIL=1
    else
      echo "OK: ${var} matches chart-values.yaml"
    fi
  done
  if [[ "${CHAOS_MESH_IMAGE}" != *":v${CHAOS_MESH_CHART_VERSION}@"* || "${CHAOS_DAEMON_IMAGE}" != *":v${CHAOS_MESH_CHART_VERSION}@"* ]]; then
    echo "FAIL: Chaos Mesh image tags must match chart version ${CHAOS_MESH_CHART_VERSION}" >&2
    FAIL=1
  fi

  echo ""
  echo "=== Checking HERMES_IMAGE vs platform/hermes/deployment.yaml ==="
  HERMES_DEPLOYED=$(grep 'nousresearch/hermes-agent' platform/hermes/deployment.yaml | sed 's/.*image:\s*//' | sort -u)
  if [[ "$HERMES_DEPLOYED" != "$HERMES_IMAGE" ]]; then
    echo "FAIL: HERMES_IMAGE=$HERMES_IMAGE but deployment.yaml image=$HERMES_DEPLOYED" >&2
    FAIL=1
  else
    echo "OK: HERMES_IMAGE=$HERMES_IMAGE matches deployment.yaml"
  fi

  echo ""
  echo "=== Checking GIT_SYNC_IMAGE vs platform/hermes/deployment.yaml ==="
  GIT_SYNC_DEPLOYED=$(grep 'registry.k8s.io/git-sync' platform/hermes/deployment.yaml | sed 's/.*image:\s*//')
  if [[ "$GIT_SYNC_DEPLOYED" != "$GIT_SYNC_IMAGE" ]]; then
    echo "FAIL: GIT_SYNC_IMAGE=$GIT_SYNC_IMAGE but deployment.yaml image=$GIT_SYNC_DEPLOYED" >&2
    FAIL=1
  else
    echo "OK: GIT_SYNC_IMAGE=$GIT_SYNC_IMAGE matches deployment.yaml"
  fi

  echo ""
  echo "=== Checking KUBECTL_VERSION vs platform/hermes/deployment.yaml ==="
  KUBECTL_DEPLOYED=$(grep 'KUBECTL_VERSION=' platform/hermes/deployment.yaml | sed 's/.*KUBECTL_VERSION=//' | tr -d ';')
  if [[ "$KUBECTL_DEPLOYED" != "$KUBECTL_VERSION" ]]; then
    echo "FAIL: KUBECTL_VERSION=$KUBECTL_VERSION but deployment.yaml version=$KUBECTL_DEPLOYED" >&2
    FAIL=1
  else
    echo "OK: KUBECTL_VERSION=$KUBECTL_VERSION matches deployment.yaml"
  fi

  echo ""
  echo "=== Checking POSTGRES_IMAGE vs platform/llm-gateway/postgres.yaml ==="
  POSTGRES_DEPLOYED=$(grep 'image:' platform/llm-gateway/postgres.yaml | sed 's/.*image:\s*//')
  if [[ "$POSTGRES_DEPLOYED" != "$POSTGRES_IMAGE" ]]; then
    echo "FAIL: POSTGRES_IMAGE=$POSTGRES_IMAGE but postgres.yaml image=$POSTGRES_DEPLOYED" >&2
    FAIL=1
  else
    echo "OK: POSTGRES_IMAGE=$POSTGRES_IMAGE matches postgres.yaml"
  fi

  echo ""
  echo "=== Checking SRE_CREWS_IMAGE vs platform/sre-crews/deployment.yaml ==="
  SRE_CREWS_DEPLOYED=$(grep 'ghcr.io/ssaav5-ai-labs/sre-crews' platform/sre-crews/deployment.yaml | sed 's/.*image:\s*//')
  if [[ "$SRE_CREWS_DEPLOYED" != "$SRE_CREWS_IMAGE" ]]; then
    echo "FAIL: SRE_CREWS_IMAGE=$SRE_CREWS_IMAGE but deployment.yaml image=$SRE_CREWS_DEPLOYED" >&2
    FAIL=1
  else
    echo "OK: SRE_CREWS_IMAGE=$SRE_CREWS_IMAGE matches deployment.yaml"
  fi

  echo ""
  echo "=== Checking SRE_CREWS_IMAGE vs lab-actions-deployment.yaml ==="
  SRE_CREWS_DEPLOYED_LAB=$(grep 'ghcr.io/ssaav5-ai-labs/sre-crews' platform/sre-crews/lab-actions-deployment.yaml | sed 's/.*image:\s*//')
  if [[ "$SRE_CREWS_DEPLOYED_LAB" != "$SRE_CREWS_IMAGE" ]]; then
    echo "FAIL: SRE_CREWS_IMAGE=$SRE_CREWS_IMAGE but lab-actions-deployment.yaml image=$SRE_CREWS_DEPLOYED_LAB" >&2
    FAIL=1
  else
    echo "OK: SRE_CREWS_IMAGE=$SRE_CREWS_IMAGE matches lab-actions-deployment.yaml"
  fi

  echo ""
  echo "=== Checking SRE_CREWS_IMAGE vs lab-remediate-deployment.yaml ==="
  SRE_CREWS_DEPLOYED_REM=$(grep 'ghcr.io/ssaav5-ai-labs/sre-crews' platform/sre-crews/lab-remediate-deployment.yaml | sed 's/.*image:\s*//')
  if [[ "$SRE_CREWS_DEPLOYED_REM" != "$SRE_CREWS_IMAGE" ]]; then
    echo "FAIL: SRE_CREWS_IMAGE=$SRE_CREWS_IMAGE but lab-remediate-deployment.yaml image=$SRE_CREWS_DEPLOYED_REM" >&2
    FAIL=1
  else
    echo "OK: SRE_CREWS_IMAGE=$SRE_CREWS_IMAGE matches lab-remediate-deployment.yaml"
  fi

  echo "=== Checking SRE_CREWS_IMAGE vs platform/chaos-mesh/runner-cronjob.yaml ==="
  SRE_CREWS_RUNNER=$(grep 'ghcr.io/ssaav5-ai-labs/sre-crews' platform/chaos-mesh/runner-cronjob.yaml | sed 's/.*image:\s*//')
  if [[ "$SRE_CREWS_RUNNER" != "$SRE_CREWS_IMAGE" ]]; then
    echo "FAIL: SRE_CREWS_IMAGE=$SRE_CREWS_IMAGE but runner-cronjob.yaml image=$SRE_CREWS_RUNNER" >&2
    FAIL=1
  else
    echo "OK: SRE_CREWS_IMAGE=$SRE_CREWS_IMAGE matches runner-cronjob.yaml"
  fi

  echo "=== Checking every other sre-crews pin under platform/ ==="
  while IFS= read -r hit; do
    PIN=$(echo "${hit#*:}" | sed 's/.*image:\s*//')
    if [[ "$PIN" != "$SRE_CREWS_IMAGE" ]]; then
      echo "FAIL: SRE_CREWS_IMAGE=$SRE_CREWS_IMAGE but ${hit%%:*} pins $PIN" >&2
      FAIL=1
    fi
  done < <(grep -rH 'image: ghcr.io/ssaav5-ai-labs/sre-crews' platform/ || true)

  echo ""
  echo "=== Checking ghcr.io image digests resolve ==="
  if command -v curl >/dev/null 2>&1; then
    mapfile -t GHCR_LINES < <(grep 'ghcr.io' bootstrap/versions.env 2>/dev/null || true)
    for line in "${GHCR_LINES[@]}"; do
      REPO="${line#*ghcr.io/}"
      REPO="${REPO%%:*}"
      DIGEST=$(echo "$line" | grep -oP 'sha256:[a-f0-9]{64}' | head -1)
      if [[ -n "$DIGEST" ]]; then
        TOKEN=$(curl -sf "https://ghcr.io/token?scope=repository:${REPO}:pull" | sed 's/.*"token":"//; s/".*//' 2>/dev/null) || true
        # A multi-arch image's digest is an OCI index or a Docker manifest list;
        # ghcr.io answers 404 for those unless the Accept header names them.
        HTTP_CODE=$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer ${TOKEN:-}" \
          -H "Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json" \
          "https://ghcr.io/v2/${REPO}/manifests/${DIGEST}" 2>/dev/null) || HTTP_CODE="000"
        if [[ "$HTTP_CODE" != "200" ]]; then
          echo "FAIL: ghcr.io/${REPO}@${DIGEST} returned HTTP $HTTP_CODE" >&2
          FAIL=1
        else
          echo "OK: ghcr.io/${REPO}@${DIGEST} resolves (HTTP 200)"
        fi
      fi
    done
  else
    echo "SKIP: curl not available, cannot check ghcr.io digest resolution"
  fi

  echo ""
  echo "=== Checking K8S_MCP_IMAGE vs platform/sre-crews/deployment.yaml ==="
  K8S_MCP_DEPLOYED=$(grep 'quay.io/containers/kubernetes_mcp_server' platform/sre-crews/deployment.yaml | sed 's/.*image:\s*//')
  if [[ "$K8S_MCP_DEPLOYED" != "$K8S_MCP_IMAGE" ]]; then
    echo "FAIL: K8S_MCP_IMAGE=$K8S_MCP_IMAGE but deployment.yaml image=$K8S_MCP_DEPLOYED" >&2
    FAIL=1
  else
    echo "OK: K8S_MCP_IMAGE=$K8S_MCP_IMAGE matches deployment.yaml"
  fi

  echo ""
  echo "=== Checking GRAFANA_MCP_IMAGE vs platform/sre-crews/deployment.yaml ==="
  GRAFANA_MCP_DEPLOYED=$(grep 'grafana/mcp-grafana' platform/sre-crews/deployment.yaml | sed 's/.*image:\s*//')
  if [[ "$GRAFANA_MCP_DEPLOYED" != "$GRAFANA_MCP_IMAGE" ]]; then
    echo "FAIL: GRAFANA_MCP_IMAGE=$GRAFANA_MCP_IMAGE but deployment.yaml image=$GRAFANA_MCP_DEPLOYED" >&2
    FAIL=1
  else
    echo "OK: GRAFANA_MCP_IMAGE=$GRAFANA_MCP_IMAGE matches deployment.yaml"
  fi

  echo ""
  echo "=== Checking PODINFO_IMAGE vs platform/chaos-lab/podinfo.yaml ==="
  PODINFO_DEPLOYED=$(grep 'ghcr.io/stefanprodan/podinfo' platform/chaos-lab/podinfo.yaml | sed 's/.*image:\s*//')
  if [[ "$PODINFO_DEPLOYED" != "$PODINFO_IMAGE" ]]; then
    echo "FAIL: PODINFO_IMAGE=$PODINFO_IMAGE but podinfo.yaml image=$PODINFO_DEPLOYED" >&2
    FAIL=1
  else
    echo "OK: PODINFO_IMAGE=$PODINFO_IMAGE matches podinfo.yaml"
  fi

  echo "=== Checking PODINFO_IMAGE vs platform/chaos-lab-b/podinfo.yaml ==="
  PODINFO_B=$(grep 'ghcr.io/stefanprodan/podinfo' platform/chaos-lab-b/podinfo.yaml | sed 's/.*image:\s*//')
  if [[ "$PODINFO_B" != "$PODINFO_IMAGE" ]]; then
    echo "FAIL: PODINFO_IMAGE=$PODINFO_IMAGE but chaos-lab-b/podinfo.yaml image=$PODINFO_B" >&2
    FAIL=1
  else
    echo "OK: PODINFO_IMAGE=$PODINFO_IMAGE matches chaos-lab-b/podinfo.yaml"
  fi

  echo ""
  echo "=== Checking LOADGEN_IMAGE vs platform/chaos-lab/loadgen.yaml ==="
  LOADGEN_DEPLOYED=$(grep 'image: busybox' platform/chaos-lab/loadgen.yaml | sed 's/.*image:\s*//')
  if [[ "$LOADGEN_DEPLOYED" != "$LOADGEN_IMAGE" ]]; then
    echo "FAIL: LOADGEN_IMAGE=$LOADGEN_IMAGE but loadgen.yaml image=$LOADGEN_DEPLOYED" >&2
    FAIL=1
  else
    echo "OK: LOADGEN_IMAGE=$LOADGEN_IMAGE matches loadgen.yaml"
  fi
else
  echo "apps/argocd.yaml does not exist yet (step 7); skipping version checks."
fi

# Gateway fallback graph: acyclic, depth 1, max_fallbacks 1. Here rather than as
# its own workflow step because a workflow edit needs a token with the
# `workflow` scope; it is a config-consistency check like the ones above.
echo "=== Checking LiteLLM gateway fallbacks ==="
if ! python3 scripts/check-gateway-fallbacks.py; then
  FAIL=1
fi

if (( FAIL )); then
  echo ""
  echo "Version check FAILED." >&2
  exit 1
fi
echo "Version check passed."