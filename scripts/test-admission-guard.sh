#!/usr/bin/env bash
# Test the lab-remediate admission guard (platform/agent-access/lab-remediate-guard.yaml)
# and its RBAC against a throwaway local kube-apiserver (envtest binaries, no
# cluster needed). Impersonates system:serviceaccount:sre:lab-remediate and
# checks what the policy and RBAC allow and deny. Also checks that claude-agent
# can impersonate chaos.chaos-runner and nobody else, and what chaos-runner may do.
#
# Usage: scripts/test-admission-guard.sh   (scratch in ${SCRATCH:-/tmp/agent/admission-guard})
set -euo pipefail

ENVTEST_VERSION=v1.36.2
REPO="$(cd "$(dirname "$0")/.." && pwd)"
SCRATCH="${SCRATCH:-/tmp/agent/admission-guard}"
BIN="$SCRATCH/controller-tools/envtest"
mkdir -p "$SCRATCH"
cd "$SCRATCH"

if [[ ! -x "$BIN/kube-apiserver" ]]; then
  url="https://github.com/kubernetes-sigs/controller-tools/releases/download/envtest-${ENVTEST_VERSION}"
  tarball="envtest-${ENVTEST_VERSION}-linux-amd64.tar.gz"
  curl -fsSLO "$url/$tarball"
  curl -fsSL "$url/$tarball.sha512" | awk -v f="$tarball" '{print $1"  "f}' | sha512sum -c -
  tar xzf "$tarball"
fi

rm -rf etcd-data certs && mkdir -p certs
openssl genrsa -out certs/sa.key 2048 2>/dev/null
openssl rsa -in certs/sa.key -pubout -out certs/sa.pub 2>/dev/null
TOKEN=$(openssl rand -hex 16)
echo "$TOKEN,admin,admin,system:masters" > certs/tokens.csv
chmod 600 certs/*

"$BIN/etcd" --data-dir etcd-data --listen-client-urls http://127.0.0.1:23790 \
  --advertise-client-urls http://127.0.0.1:23790 --listen-peer-urls http://127.0.0.1:23800 > etcd.log 2>&1 &
ETCD_PID=$!
"$BIN/kube-apiserver" --etcd-servers=http://127.0.0.1:23790 --secure-port=16443 --bind-address=127.0.0.1 \
  --cert-dir=certs --token-auth-file=certs/tokens.csv --authorization-mode=RBAC \
  --service-account-key-file=certs/sa.pub --service-account-signing-key-file=certs/sa.key \
  --service-account-issuer=https://local.test --service-cluster-ip-range=10.96.0.0/24 \
  --disable-admission-plugins=ServiceAccount > apiserver.log 2>&1 &
API_PID=$!
cleanup() {
  kill "$API_PID" "$ETCD_PID" 2>/dev/null || true
  for _ in $(seq 1 10); do
    kill -0 "$API_PID" 2>/dev/null || kill -0 "$ETCD_PID" 2>/dev/null || return 0
    sleep 1
  done
  kill -9 "$API_PID" "$ETCD_PID" 2>/dev/null || true
}
trap cleanup EXIT

cat > kubeconfig <<KC
apiVersion: v1
kind: Config
clusters: [{name: local, cluster: {server: "https://127.0.0.1:16443", insecure-skip-tls-verify: true}}]
users: [{name: admin, user: {token: "$TOKEN"}}]
contexts: [{name: local, context: {cluster: local, user: admin}}]
current-context: local
KC
chmod 600 kubeconfig
export KUBECONFIG="$SCRATCH/kubeconfig"
K="$BIN/kubectl"
curl -sk --retry 60 --retry-delay 1 --retry-all-errors -o /dev/null \
  -H "Authorization: Bearer $TOKEN" https://127.0.0.1:16443/readyz

"$K" apply -f - >/dev/null <<'YAML'
apiVersion: apiextensions.k8s.io/v1
kind: CustomResourceDefinition
metadata: {name: applications.argoproj.io}
spec:
  group: argoproj.io
  scope: Namespaced
  names: {kind: Application, plural: applications, singular: application}
  versions:
    - name: v1alpha1
      served: true
      storage: true
      schema:
        openAPIV3Schema: {type: object, x-kubernetes-preserve-unknown-fields: true}
---
apiVersion: apiextensions.k8s.io/v1
kind: CustomResourceDefinition
metadata: {name: podchaos.chaos-mesh.org}
spec:
  group: chaos-mesh.org
  scope: Namespaced
  names: {kind: PodChaos, plural: podchaos, singular: podchaos}
  versions:
    - name: v1alpha1
      served: true
      storage: true
      schema:
        openAPIV3Schema: {type: object, x-kubernetes-preserve-unknown-fields: true}
---
apiVersion: apiextensions.k8s.io/v1
kind: CustomResourceDefinition
metadata: {name: stresschaos.chaos-mesh.org}
spec:
  group: chaos-mesh.org
  scope: Namespaced
  names: {kind: StressChaos, plural: stresschaos, singular: stresschaos}
  versions:
    - name: v1alpha1
      served: true
      storage: true
      schema:
        openAPIV3Schema: {type: object, x-kubernetes-preserve-unknown-fields: true}
---
{apiVersion: v1, kind: Namespace, metadata: {name: sre}}
---
{apiVersion: v1, kind: Namespace, metadata: {name: argocd}}
---
{apiVersion: v1, kind: Namespace, metadata: {name: chaos-lab}}
---
{apiVersion: v1, kind: Namespace, metadata: {name: chaos-lab-b}}
---
{apiVersion: v1, kind: Namespace, metadata: {name: chaos}}
---
{apiVersion: v1, kind: Namespace, metadata: {name: hermes}}
---
{apiVersion: v1, kind: Node, metadata: {name: k3s-01}}
---
{apiVersion: v1, kind: Node, metadata: {name: k3s-03}}
YAML
"$K" wait --for=condition=Established crd/applications.argoproj.io crd/podchaos.chaos-mesh.org crd/stresschaos.chaos-mesh.org >/dev/null
"$K" apply -f - >/dev/null <<'YAML'
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata: {name: chaos-lab, namespace: argocd}
spec: {project: platform, source: {path: platform/chaos-lab}}
---
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata: {name: chaos-lab-b, namespace: argocd}
spec: {project: platform, source: {path: platform/chaos-lab-b}}
---
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata: {name: hermes, namespace: argocd}
spec: {project: agents, source: {path: platform/hermes}}
YAML
"$K" apply -f "$REPO/platform/hermes/rbac.yaml" -f "$REPO/platform/sre-crews/lab-remediate-rbac.yaml" \
  -f "$REPO/platform/sre-crews/lab-actions-rbac.yaml" \
  -f "$REPO/platform/chaos-lab/lab-remediate-rbac.yaml" -f "$REPO/platform/chaos-lab-b/lab-remediate-rbac.yaml" \
  -f "$REPO/platform/agent-access/lab-remediate-guard.yaml" >/dev/null
"$K" apply -f "$REPO/platform/agent-access/namespace.yaml" -f "$REPO/platform/chaos-mesh/runner-rbac.yaml" >/dev/null
"$K" apply -f "$REPO/platform/agent-access/rbac.yaml" >/dev/null
"$K" apply -f "$REPO/platform/sre-crews/rbac.yaml" >/dev/null

# Wait until the policies are type-checked and active (a fresh policy can lag a second).
for _ in $(seq 1 30); do
  if ! "$K" --as=system:serviceaccount:sre:lab-remediate patch node k3s-03 --type=merge \
      -p '{"spec":{"unschedulable":true}}' --dry-run=server >/dev/null 2>&1; then
    break
  fi
  sleep 1
done
AS=(--as=system:serviceaccount:sre:lab-remediate --as-group=system:serviceaccounts --as-group=system:serviceaccounts:sre)
pass=0
fail=0
expect() { # expect allow|deny "name" cmd...
  local want=$1 name=$2 out rc
  shift 2
  if out=$("$@" 2>&1); then rc=0; else rc=$?; fi
  if [[ $want == allow && $rc -eq 0 ]] || [[ $want == deny && $rc -ne 0 ]]; then
    pass=$((pass + 1))
    echo "PASS ($want) $name"
    if [[ $want == deny && -n $out ]]; then
      echo "      -> $(echo "$out" | tail -1 | cut -c1-200)"
    fi
  else
    fail=$((fail + 1))
    echo "FAIL (wanted $want) $name: $out"
  fi
}
expect allow "cordon k3s-01"            "$K" "${AS[@]}" patch node k3s-01 --type=merge -p '{"spec":{"unschedulable":true}}'
expect allow "uncordon k3s-01"          "$K" "${AS[@]}" patch node k3s-01 --type=merge -p '{"spec":{"unschedulable":false}}'
expect deny  "cordon k3s-03"            "$K" "${AS[@]}" patch node k3s-03 --type=merge -p '{"spec":{"unschedulable":true}}'
expect deny  "label k3s-01"             "$K" "${AS[@]}" patch node k3s-01 --type=merge -p '{"metadata":{"labels":{"evil":"1"}}}'
expect deny  "annotate k3s-01"          "$K" "${AS[@]}" patch node k3s-01 --type=merge -p '{"metadata":{"annotations":{"evil":"1"}}}'
expect deny  "taint k3s-01"             "$K" "${AS[@]}" patch node k3s-01 --type=merge -p '{"spec":{"taints":[{"key":"evil","effect":"NoSchedule"}]}}'
expect deny  "cordon + label k3s-01"    "$K" "${AS[@]}" patch node k3s-01 --type=merge -p '{"spec":{"unschedulable":true},"metadata":{"labels":{"evil":"1"}}}'
expect deny  "providerID k3s-01"        "$K" "${AS[@]}" patch node k3s-01 --type=merge -p '{"spec":{"providerID":"x://y"}}'
expect allow "admin labels k3s-01 (policy is SA-only)" "$K" patch node k3s-01 --type=merge -p '{"metadata":{"labels":{"ok":"1"}}}'
expect allow "sync chaos-lab (.operation)" "$K" "${AS[@]}" -n argocd patch application chaos-lab --type=merge -p '{"operation":{"initiatedBy":{"username":"lab-remediate"},"sync":{"prune":false}}}'
expect deny  "change chaos-lab spec"    "$K" "${AS[@]}" -n argocd patch application chaos-lab --type=merge -p '{"spec":{"source":{"path":"evil"}}}'
expect deny  "operation + spec"         "$K" "${AS[@]}" -n argocd patch application chaos-lab --type=merge -p '{"operation":{"sync":{}},"spec":{"syncPolicy":{"automated":{"prune":true}}}}'
expect deny  "label chaos-lab app"      "$K" "${AS[@]}" -n argocd patch application chaos-lab --type=merge -p '{"metadata":{"labels":{"evil":"1"}}}'
expect deny  "drop finalizers"          "$K" "${AS[@]}" -n argocd patch application chaos-lab --type=merge -p '{"metadata":{"finalizers":["x"]}}'
expect allow "sync chaos-lab-b (.operation)" "$K" "${AS[@]}" -n argocd patch application chaos-lab-b --type=merge -p '{"operation":{"initiatedBy":{"username":"lab-remediate"},"sync":{"prune":false}}}'
expect deny  "change chaos-lab-b spec"  "$K" "${AS[@]}" -n argocd patch application chaos-lab-b --type=merge -p '{"spec":{"source":{"path":"evil"}}}'
expect allow "delete pods in chaos-lab-b (RBAC)" "$K" "${AS[@]}" auth can-i delete pods -n chaos-lab-b --quiet
expect deny  "sync hermes app (RBAC)"   "$K" "${AS[@]}" -n argocd patch application hermes --type=merge -p '{"operation":{"sync":{}}}'
expect deny  "get secrets (RBAC)"       "$K" "${AS[@]}" get secrets -A
expect deny  "delete pods in hermes (RBAC)" "$K" "${AS[@]}" auth can-i delete pods -n hermes --quiet
expect allow "delete pods in chaos-lab (RBAC)" "$K" "${AS[@]}" auth can-i delete pods -n chaos-lab --quiet
expect allow "list pods cluster-wide (hermes-reader)" "$K" "${AS[@]}" get pods -A
expect deny  "create configmaps in sre" "$K" "${AS[@]}" auth can-i create configmaps -n sre --quiet
# lab-actions' reset_breaker: its state ConfigMap only.
LA=(--as=system:serviceaccount:sre:lab-actions --as-group=system:serviceaccounts --as-group=system:serviceaccounts:sre)
expect allow "lab-actions: update lab-remediate-state" "$K" "${LA[@]}" auth can-i update configmaps/lab-remediate-state -n sre --quiet
expect allow "lab-actions: get lab-remediate-state" "$K" "${LA[@]}" auth can-i get configmaps/lab-remediate-state -n sre --quiet
expect deny  "lab-actions: update another configmap" "$K" "${LA[@]}" auth can-i update configmaps/hermes-config -n sre --quiet
expect deny  "lab-actions: create configmaps" "$K" "${LA[@]}" auth can-i create configmaps -n sre --quiet
expect deny  "lab-actions: get secrets in sre" "$K" "${LA[@]}" auth can-i get secrets -n sre --quiet
expect deny  "lab-actions: patch nodes" "$K" "${LA[@]}" auth can-i patch nodes --quiet

# claude-agent with its own token (not admin impersonating it): no chaos writes
# and, since step 10 (homelab-gitops #163), no impersonating chaos-runner.
CT=$("$K" -n agent-access create token claude-agent --duration=10m)
CA=("$K" --token="$CT")
CLAUDE=("${CA[@]}")  # kept: CA becomes admin below for the chaos-runner checks
RUNNER=(--as=system:serviceaccount:chaos:chaos-runner)
expect deny  "claude-agent: create podchaos in chaos-lab itself" "${CA[@]}" auth can-i create podchaos.chaos-mesh.org -n chaos-lab --quiet
expect deny  "claude-agent: impersonate chaos-runner" "${CA[@]}" auth can-i impersonate serviceaccounts/chaos-runner -n chaos --quiet
# chaos-runner itself (admin impersonating it). Chaos Mesh objects live in its
# own namespace `chaos` (step 10 cycle 1). In chaos-lab it holds `create` on the
# chaos kinds only because Chaos Mesh's validate-auth webhook requires it for
# the targeted namespace (step 10 cycle 3); it can't read or delete them there.
CA=("$K")
expect allow "chaos-runner: create podchaos in chaos" "${CA[@]}" "${RUNNER[@]}" auth can-i create podchaos.chaos-mesh.org -n chaos --quiet
expect allow "chaos-runner: delete stresschaos in chaos" "${CA[@]}" "${RUNNER[@]}" auth can-i delete stresschaos.chaos-mesh.org -n chaos --quiet
expect allow "chaos-runner: create podchaos in chaos-lab (webhook check)" "${CA[@]}" "${RUNNER[@]}" auth can-i create podchaos.chaos-mesh.org -n chaos-lab --quiet
expect deny  "chaos-runner: list stresschaos in chaos-lab" "${CA[@]}" "${RUNNER[@]}" auth can-i list stresschaos.chaos-mesh.org -n chaos-lab --quiet
expect deny  "chaos-runner: delete podchaos in chaos-lab" "${CA[@]}" "${RUNNER[@]}" auth can-i delete podchaos.chaos-mesh.org -n chaos-lab --quiet
expect deny  "chaos-runner: create podchaos in chaos-lab-b" "${CA[@]}" "${RUNNER[@]}" auth can-i create podchaos.chaos-mesh.org -n chaos-lab-b --quiet
expect allow "chaos-runner: port-forward in chaos-lab" "${CA[@]}" "${RUNNER[@]}" auth can-i create pods --subresource=portforward -n chaos-lab --quiet
expect allow "chaos-runner: port-forward (websocket get) in chaos-lab" "${CA[@]}" "${RUNNER[@]}" auth can-i get pods --subresource=portforward -n chaos-lab --quiet
expect deny  "chaos-runner: exec (websocket get) in chaos-lab" "${CA[@]}" "${RUNNER[@]}" auth can-i get pods --subresource=exec -n chaos-lab --quiet
expect allow "chaos-runner: get pods in chaos-lab" "${CA[@]}" "${RUNNER[@]}" auth can-i get pods -n chaos-lab --quiet
# Step 8 (D3): the runner writes only in chaos-lab and chaos-lab-b.
for ns in chaos-lab chaos-lab-b; do
  expect allow "chaos-runner: delete pods in $ns" "${CA[@]}" "${RUNNER[@]}" auth can-i delete pods -n "$ns" --quiet
  expect allow "chaos-runner: patch deployments in $ns" "${CA[@]}" "${RUNNER[@]}" auth can-i patch deployments.apps -n "$ns" --quiet
  expect deny  "chaos-runner: update deployments in $ns" "${CA[@]}" "${RUNNER[@]}" auth can-i update deployments.apps -n "$ns" --quiet
  expect deny  "chaos-runner: create deployments in $ns" "${CA[@]}" "${RUNNER[@]}" auth can-i create deployments.apps -n "$ns" --quiet
  expect deny  "chaos-runner: get secrets in $ns" "${CA[@]}" "${RUNNER[@]}" auth can-i get secrets -n "$ns" --quiet
done
expect deny  "chaos-runner: create podchaos in chaos-lab-b" "${CA[@]}" "${RUNNER[@]}" auth can-i create podchaos.chaos-mesh.org -n chaos-lab-b --quiet
expect deny  "chaos-runner: port-forward in chaos-lab-b" "${CA[@]}" "${RUNNER[@]}" auth can-i create pods --subresource=portforward -n chaos-lab-b --quiet
for ns in hermes sre argocd chaos kube-system llm-gateway; do
  expect deny "chaos-runner: patch deployments in $ns" "${CA[@]}" "${RUNNER[@]}" auth can-i patch deployments.apps -n "$ns" --quiet
  expect deny "chaos-runner: delete pods in $ns" "${CA[@]}" "${RUNNER[@]}" auth can-i delete pods -n "$ns" --quiet
done
# Reads through hermes-reader: lab-remediate's log and breaker state, app status.
expect allow "chaos-runner: get pods/log in sre" "${CA[@]}" "${RUNNER[@]}" auth can-i get pods --subresource=log -n sre --quiet
expect allow "chaos-runner: get lab-remediate-state" "${CA[@]}" "${RUNNER[@]}" auth can-i get configmaps/lab-remediate-state -n sre --quiet
expect deny  "chaos-runner: update lab-remediate-state" "${CA[@]}" "${RUNNER[@]}" auth can-i update configmaps/lab-remediate-state -n sre --quiet
expect allow "chaos-runner: get applications" "${CA[@]}" "${RUNNER[@]}" auth can-i get applications.argoproj.io -n argocd --quiet
expect deny  "chaos-runner: patch applications" "${CA[@]}" "${RUNNER[@]}" auth can-i patch applications.argoproj.io -n argocd --quiet
expect deny  "chaos-runner: get secrets in sre" "${CA[@]}" "${RUNNER[@]}" auth can-i get secrets -n sre --quiet
expect deny  "chaos-runner: list secrets -A" "${CA[@]}" "${RUNNER[@]}" auth can-i list secrets -A --quiet
expect deny  "chaos-runner: patch nodes" "${CA[@]}" "${RUNNER[@]}" auth can-i patch nodes --quiet
expect deny  "chaos-runner: exec in chaos-lab" "${CA[@]}" "${RUNNER[@]}" auth can-i create pods --subresource=exec -n chaos-lab --quiet
expect deny  "chaos-runner: get secrets in chaos-lab" "${CA[@]}" "${RUNNER[@]}" auth can-i get secrets -n chaos-lab --quiet
# Not `chaos`: the runner keeps its Chaos Mesh objects there (homelab-gitops #166).
for ns in hermes sre argocd agent-access kube-system; do
  expect deny "chaos-runner: create podchaos in $ns" "${CA[@]}" "${RUNNER[@]}" auth can-i create podchaos.chaos-mesh.org -n "$ns" --quiet
  expect deny "chaos-runner: port-forward in $ns" "${CA[@]}" "${RUNNER[@]}" auth can-i create pods --subresource=portforward -n "$ns" --quiet
done
expect deny  "chaos-runner: impersonate further" "${CA[@]}" "${RUNNER[@]}" auth can-i impersonate serviceaccounts -n chaos --quiet
expect deny  "claude-agent: impersonate chaos.default" "${CLAUDE[@]}" --as=system:serviceaccount:chaos:default get pods -n chaos-lab
expect deny  "claude-agent: impersonate sre.lab-remediate" "${CLAUDE[@]}" --as=system:serviceaccount:sre:lab-remediate get pods -n chaos-lab
expect deny  "claude-agent: impersonate hermes.hermes" "${CLAUDE[@]}" --as=system:serviceaccount:hermes:hermes get pods -n chaos-lab
expect deny  "claude-agent: impersonate user admin" "${CLAUDE[@]}" --as=admin get pods -n chaos-lab
expect deny  "claude-agent: chaos-runner + system:masters" "${CLAUDE[@]}" "${RUNNER[@]}" --as-group=system:masters get pods -n chaos-lab
expect deny  "claude-agent: chaos-runner + uid" "${CLAUDE[@]}" "${RUNNER[@]}" --as-uid=1234 get pods -n chaos-lab

# hermes-reader is a copy of the built-in view role plus extras. It must still
# contain every rule of this API server's system:aggregate-to-view (catches a
# Kubernetes upgrade that adds kinds to view), and each subject bound to it gets
# the reads and none of the dangerous ones.
reader_covers_view() {
  python3 - "$("$K" get clusterrole system:aggregate-to-view -o json)" "$("$K" get clusterrole hermes-reader -o json)" <<'PY'
import json, sys
view, reader = (json.loads(a)["rules"] for a in sys.argv[1:3])
have = {(g, r, v) for x in reader for g in x["apiGroups"] for r in x["resources"] for v in x["verbs"]}
missing = sorted({(g, r, v) for x in view for g in x["apiGroups"] for r in x["resources"] for v in x["verbs"]} - have)
for m in missing:
    print("missing from hermes-reader:", m)
sys.exit(1 if missing else 0)
PY
}
expect allow "hermes-reader covers system:aggregate-to-view" reader_covers_view
for sa in hermes:hermes sre:sre-crews sre:lab-remediate agent-access:claude-agent; do
  ns=${sa%%:*}
  S=(--as="system:serviceaccount:$sa" --as-group=system:serviceaccounts --as-group="system:serviceaccounts:$ns")
  for r in "get secrets -n sre" "list secrets -A" "list secrets -n chaos-lab"; do
    read -ra q <<<"$r"
    expect deny "$sa: $r" "$K" "${S[@]}" auth can-i "${q[@]}" --quiet
  done
  for sub in exec attach portforward proxy; do
    expect deny "$sa: create pods/$sub" "$K" "${S[@]}" auth can-i create pods --subresource="$sub" -n chaos-lab --quiet
    expect deny "$sa: get pods/$sub" "$K" "${S[@]}" auth can-i get pods --subresource="$sub" -n chaos-lab --quiet
  done
  expect deny "$sa: get nodes/proxy" "$K" "${S[@]}" auth can-i get nodes --subresource=proxy --quiet
  expect deny "$sa: get services/proxy" "$K" "${S[@]}" auth can-i get services --subresource=proxy -n chaos-lab --quiet
  expect deny "$sa: list podchaos" "$K" "${S[@]}" auth can-i list podchaos.chaos-mesh.org -n chaos-lab --quiet
  expect deny "$sa: list podchaos -A" "$K" "${S[@]}" auth can-i list podchaos.chaos-mesh.org -A --quiet
  expect deny "$sa: list roles" "$K" "${S[@]}" auth can-i list roles.rbac.authorization.k8s.io -A --quiet
  expect deny "$sa: list clusterrolebindings" "$K" "${S[@]}" auth can-i list clusterrolebindings.rbac.authorization.k8s.io --quiet
  expect deny "$sa: create serviceaccounts/token" "$K" "${S[@]}" auth can-i create serviceaccounts --subresource=token -n sre --quiet
  for r in "list poddisruptionbudgets.policy -A" "list configmaps -A" "list nodes" "list applications.argoproj.io -n argocd" "list events -A" "list horizontalpodautoscalers.autoscaling -A"; do
    read -ra q <<<"$r"
    expect allow "$sa: $r" "$K" "${S[@]}" auth can-i "${q[@]}" --quiet
  done
done
echo "passed=$pass failed=$fail"
(( fail == 0 ))
