#!/bin/bash
# Lets a real Kubernetes API server judge the rendered charts: it knows defaults,
# immutable fields and cross-field rules that a JSON schema does not.
#
# The server and its etcd run on this machine for a few seconds and have no
# nodes. Everything is sent with --dry-run=server, so nothing is stored in it.
#
#   ASSETS  directory with etcd, kube-apiserver and kubectl, from
#           https://github.com/kubernetes-sigs/controller-tools/releases (envtest)
set -euo pipefail

: "${ASSETS:?directory with etcd, kube-apiserver and kubectl}"
helm=${HELM:-helm}
port=${API_PORT:-18090} # and the two after it
cd "$(dirname "$0")/.."

tmp=$(mktemp -d)
pids=()
cleanup() {
  # The API server cannot shut down properly without etcd, so it goes first.
  for ((i = ${#pids[@]} - 1; i >= 0; i--)); do
    kill "${pids[i]}" 2>/dev/null || true
    wait "${pids[i]}" 2>/dev/null || true
  done
  rm -rf "$tmp"
}
trap cleanup EXIT

"$ASSETS/etcd" --data-dir "$tmp/etcd" --log-level error \
  --listen-client-urls "http://127.0.0.1:$((port + 1))" --advertise-client-urls "http://127.0.0.1:$((port + 1))" \
  --listen-peer-urls "http://127.0.0.1:$((port + 2))" --initial-advertise-peer-urls "http://127.0.0.1:$((port + 2))" \
  --initial-cluster "default=http://127.0.0.1:$((port + 2))" 2>"$tmp/etcd.log" &
pids+=($!)

openssl genrsa -out "$tmp/sa.key" 2048 2>/dev/null
token=$(openssl rand -hex 16)
echo "$token,admin,admin,system:masters" >"$tmp/tokens"
"$ASSETS/kube-apiserver" --etcd-servers "http://127.0.0.1:$((port + 1))" \
  --bind-address 127.0.0.1 --endpoint-reconciler-type none --secure-port "$port" --cert-dir "$tmp/certs" \
  --token-auth-file "$tmp/tokens" --authorization-mode RBAC \
  --service-account-issuer https://localhost --service-account-key-file "$tmp/sa.key" \
  --service-account-signing-key-file "$tmp/sa.key" --service-cluster-ip-range 10.0.0.0/24 \
  --disable-admission-plugins ServiceAccount 2>"$tmp/api.log" &
pids+=($!)

# An own, empty configuration: the clusters you normally use stay out of reach.
export KUBECONFIG=$tmp/kubeconfig
kubectl() { "$ASSETS/kubectl" --server "https://127.0.0.1:$port" --insecure-skip-tls-verify --token "$token" "$@"; }

for _ in $(seq 60); do
  kubectl get namespace default >/dev/null 2>&1 && break
  kill -0 "${pids[1]}" 2>/dev/null || break
  sleep 0.5
done
kubectl get namespace default >/dev/null || { tail -5 "$tmp/api.log"; exit 1; }
kubectl version | grep Server

check() {
  local chart=$1
  shift
  echo "== $chart $*"
  "$helm" template test "charts/$chart" "$@" | kubectl apply --dry-run=server --validate=strict -f -
}

image=(--set-string image.repository=registry.example.com/app,image.tag=1.0.0)
check php-fpm "${image[@]}"
check php-fpm -f examples/laravel-app-values.yaml
check go-microservice "${image[@]}"
check go-microservice -f examples/go-api-values.yaml
check laravel-worker "${image[@]}"
check laravel-worker -f examples/worker-values.yaml

# Proof that the server really looks: a port that does not exist must fail.
if "$helm" template test charts/go-microservice "${image[@]}" | sed 's/containerPort: 8080/containerPort: 80800/' |
  kubectl apply --dry-run=server -f - >"$tmp/out" 2>&1 || ! grep -q "between 1 and 65535" "$tmp/out"; then
  echo "the API server accepted containerPort 80800"
  cat "$tmp/out"
  exit 1
fi
echo "all accepted"
