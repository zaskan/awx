#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NAMESPACE="${NAMESPACE:-awx}"
OVERLAY="${OVERLAY:-openshift}"
WAIT_TIMEOUT="${WAIT_TIMEOUT:-600}"

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Deploy AWX using Kustomize overlays from this repository.

Options:
  --openshift       Use the OpenShift overlay (default)
  --kubernetes      Use the vanilla Kubernetes overlay
  -n, --namespace   Target namespace (default: awx)
  --no-wait         Apply manifests and exit without waiting for pods
  -h, --help        Show this help message

Environment:
  NAMESPACE         Target namespace (default: awx)
  OVERLAY           openshift or kubernetes (default: openshift)
  WAIT_TIMEOUT      Seconds to wait for core pods (default: 600)
EOF
}

NO_WAIT=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --openshift)
      OVERLAY="openshift"
      shift
      ;;
    --kubernetes)
      OVERLAY="kubernetes"
      shift
      ;;
    -n|--namespace)
      NAMESPACE="$2"
      shift 2
      ;;
    --no-wait)
      NO_WAIT=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ "$OVERLAY" != "openshift" && "$OVERLAY" != "kubernetes" ]]; then
  echo "Invalid overlay: $OVERLAY (expected openshift or kubernetes)" >&2
  exit 1
fi

if command -v oc >/dev/null 2>&1; then
  KUBECLI="oc"
elif command -v kubectl >/dev/null 2>&1; then
  KUBECLI="kubectl"
else
  echo "Error: oc or kubectl is required but not found in PATH." >&2
  exit 1
fi

if [[ "$OVERLAY" == "openshift" && "$KUBECLI" != "oc" ]]; then
  echo "Error: OpenShift overlay requires the oc CLI." >&2
  exit 1
fi

OVERLAY_PATH="${SCRIPT_DIR}/overlays/${OVERLAY}"
if [[ ! -d "$OVERLAY_PATH" ]]; then
  echo "Error: overlay directory not found: $OVERLAY_PATH" >&2
  exit 1
fi

echo "==> Deploying AWX"
echo "    CLI:       $KUBECLI"
echo "    Overlay:   $OVERLAY"
echo "    Namespace: $NAMESPACE"

echo "==> Applying manifests from ${OVERLAY_PATH}"
$KUBECLI apply -k "$OVERLAY_PATH"

if [[ "$OVERLAY" == "openshift" ]]; then
  echo "==> Granting anyuid SCC to the awx service account"
  oc adm policy add-scc-to-user anyuid -z awx -n "$NAMESPACE" || true
fi

if [[ "$NO_WAIT" == true ]]; then
  echo "==> Skipping wait (--no-wait)"
  echo
  echo "Monitor rollout with:"
  echo "  $KUBECLI get pods -n $NAMESPACE -w"
  exit 0
fi

echo "==> Waiting for AWX operator deployment"
$KUBECLI wait --for=condition=Available \
  deployment/awx-operator-controller-manager \
  -n "$NAMESPACE" \
  --timeout="${WAIT_TIMEOUT}s"

echo "==> Waiting for AWX web deployment"
if $KUBECLI get deployment awx-web -n "$NAMESPACE" >/dev/null 2>&1; then
  $KUBECLI wait --for=condition=Available \
    deployment/awx-web \
    -n "$NAMESPACE" \
    --timeout="${WAIT_TIMEOUT}s"
else
  echo "    awx-web deployment not found yet; the operator may still be reconciling."
fi

echo
echo "==> Deployment applied successfully"
echo
$KUBECLI get pods -n "$NAMESPACE"

if [[ "$OVERLAY" == "openshift" ]]; then
  ROUTE_HOST="$($KUBECLI get route awx -n "$NAMESPACE" -o jsonpath='{.spec.host}' 2>/dev/null || true)"
  if [[ -n "$ROUTE_HOST" ]]; then
    echo
    echo "AWX URL: https://${ROUTE_HOST}"
  fi
fi

if $KUBECLI get secret awx-admin-password -n "$NAMESPACE" >/dev/null 2>&1; then
  ADMIN_PASSWORD="$($KUBECLI get secret awx-admin-password -n "$NAMESPACE" -o jsonpath='{.data.password}' | base64 -d)"
  echo "Username: admin"
  echo "Password: ${ADMIN_PASSWORD}"
else
  echo
  echo "Admin password secret not ready yet. Retrieve it later with:"
  echo "  $KUBECLI get secret awx-admin-password -n $NAMESPACE -o jsonpath='{.data.password}' | base64 -d && echo"
fi
