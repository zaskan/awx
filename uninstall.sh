#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NAMESPACE="${NAMESPACE:-awx}"
OVERLAY="${OVERLAY:-openshift}"
DELETE_PVC=false
DELETE_NAMESPACE=false
DELETE_CRDS=false
REMOVE_SCC=false
FORCE=false

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Remove AWX and the AWX Operator deployed from this repository.

Options:
  --openshift       Use the OpenShift overlay (default)
  --kubernetes      Use the vanilla Kubernetes overlay
  -n, --namespace   Target namespace (default: awx)
  --delete-pvc      Delete all PVCs in the namespace
  --delete-namespace
                    Delete the namespace after removing manifests
  --delete-crds     Delete AWX operator CRDs (cluster-wide)
  --remove-scc      Remove anyuid SCC from the awx service account (OpenShift)
  --all             Equivalent to --delete-pvc --delete-namespace --remove-scc
  --force           Skip confirmation prompt
  -h, --help        Show this help message

Environment:
  NAMESPACE         Target namespace (default: awx)
  OVERLAY           openshift or kubernetes (default: openshift)
EOF
}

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
    --delete-pvc)
      DELETE_PVC=true
      shift
      ;;
    --delete-namespace)
      DELETE_NAMESPACE=true
      shift
      ;;
    --delete-crds)
      DELETE_CRDS=true
      shift
      ;;
    --remove-scc)
      REMOVE_SCC=true
      shift
      ;;
    --all)
      DELETE_PVC=true
      DELETE_NAMESPACE=true
      REMOVE_SCC=true
      shift
      ;;
    --force)
      FORCE=true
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

echo "This will remove AWX resources from namespace '${NAMESPACE}'."
if [[ "$DELETE_PVC" == true ]]; then
  echo "  - PersistentVolumeClaims will be deleted"
fi
if [[ "$DELETE_NAMESPACE" == true ]]; then
  echo "  - Namespace '${NAMESPACE}' will be deleted"
fi
if [[ "$DELETE_CRDS" == true ]]; then
  echo "  - AWX operator CRDs will be deleted cluster-wide"
fi
if [[ "$REMOVE_SCC" == true ]]; then
  echo "  - anyuid SCC binding for service account 'awx' will be removed"
fi

if [[ "$FORCE" != true ]]; then
  read -r -p "Continue? [y/N] " reply
  if [[ ! "$reply" =~ ^[Yy]$ ]]; then
    echo "Aborted."
    exit 0
  fi
fi

echo "==> Deleting manifests from ${OVERLAY_PATH}"
$KUBECLI delete -k "$OVERLAY_PATH" --ignore-not-found=true

if [[ "$DELETE_PVC" == true ]]; then
  echo "==> Deleting PVCs in namespace ${NAMESPACE}"
  $KUBECLI delete pvc --all -n "$NAMESPACE" --ignore-not-found=true
fi

if [[ "$REMOVE_SCC" == true && "$OVERLAY" == "openshift" ]]; then
  echo "==> Removing anyuid SCC from service account awx"
  oc adm policy remove-scc-from-user anyuid -z awx -n "$NAMESPACE" || true
fi

if [[ "$DELETE_NAMESPACE" == true ]]; then
  echo "==> Deleting namespace ${NAMESPACE}"
  $KUBECLI delete namespace "$NAMESPACE" --ignore-not-found=true --wait=true
fi

if [[ "$DELETE_CRDS" == true ]]; then
  echo "==> Deleting AWX operator CRDs"
  $KUBECLI delete crd \
    awxs.awx.ansible.com \
    awxbackups.awx.ansible.com \
    awxrestores.awx.ansible.com \
    awxmeshingresses.awx.ansible.com \
    --ignore-not-found=true
fi

echo "==> Uninstall complete"
