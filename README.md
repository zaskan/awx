# AWX on OpenShift / Kubernetes

Deploy [AWX](https://github.com/ansible/awx) v24.6.1 using the official [AWX Operator](https://github.com/ansible/awx-operator) v2.19.1 in the `awx` namespace.

| Component | Version |
|-----------|---------|
| AWX Operator | 2.19.1 |
| AWX | 24.6.1 |
| Namespace | `awx` |
| Exposure (OpenShift) | Route with auto-generated hostname |
| Storage | 8Gi PVC via default StorageClass |

## Repository layout

```
.
├── base/
│   ├── kustomization.yaml    # Operator + AWX instance
│   └── awx-instance.yaml
└── overlays/
    ├── openshift/            # OpenShift Route (recommended for OCP)
    └── kubernetes/           # Ingress for vanilla Kubernetes
```

## Prerequisites

- `oc` (OpenShift) or `kubectl` (Kubernetes) CLI installed and authenticated
- Permissions to create CRDs, ClusterRoles, and a namespace (typically cluster-admin for first install)
- A default StorageClass available in the cluster
- Network egress to:
  - `github.com` (remote Kustomize resource for the operator)
  - `quay.io` (AWX Operator and AWX container images)

## Deploy on OpenShift

From this directory:

```bash
oc apply -k overlays/openshift
```

Grant the AWX service account the `anyuid` SCC. AWX pods use fixed UID/fsGroup values that are not allowed under OpenShift's default restricted policy:

```bash
oc adm policy add-scc-to-user anyuid -z awx -n awx
```

Watch the rollout:

```bash
oc get pods -n awx -w
```

Expected pods once healthy:

- `awx-operator-controller-manager-*` (operator)
- `awx-web-*`, `awx-task-*` (AWX application)
- `awx-postgres-0` (PostgreSQL)

## Access AWX

Get the Route hostname (auto-assigned by OpenShift):

```bash
oc get route awx -n awx -o jsonpath='{.spec.host}{"\n"}'
```

Retrieve the admin password:

```bash
oc get secret awx-admin-password -n awx -o jsonpath="{.data.password}" | base64 -d && echo
```

Default login:

- **Username:** `admin`
- **Password:** output of the command above

Open the URL in a browser. The Route uses TLS edge termination by default.

## Verify deployment

```bash
# Operator running
oc get deployment awx-operator-controller-manager -n awx

# AWX custom resource status
oc get awx awx -n awx

# PostgreSQL PVC bound
oc get pvc -n awx

# Route details
oc get route awx -n awx
```

Operator logs (useful during initial install):

```bash
oc logs -f deployment/awx-operator-controller-manager -n awx -c awx-manager
```

## Deploy on vanilla Kubernetes

Requires an Ingress controller (e.g. NGINX). Adjust `ingress_class_name` in `overlays/kubernetes/awx-ingress-patch.yaml` if your cluster uses a different class:

```bash
kubectl apply -k overlays/kubernetes
kubectl get pods -n awx -w
```

## Optional customization

Edit `base/awx-instance.yaml` or the overlay patches before applying.

### Custom Route hostname (OpenShift)

Add to `overlays/openshift/awx-route-patch.yaml`:

```yaml
spec:
  hostname: awx.example.com
```

### Storage

Change the PVC size or set an explicit StorageClass:

```yaml
spec:
  postgres_storage_class: "my-storage-class"
  postgres_storage_requirements:
    requests:
      storage: 20Gi
```

### Production secret key

Provide a stable secret key so sessions survive secret recreation:

```yaml
spec:
  secret_key_secret: awx-secret-key
```

Create the secret first:

```bash
oc create secret generic awx-secret-key -n awx \
  --from-literal=secret_key="$(openssl rand -base64 32)"
```

### Resource limits

```yaml
spec:
  web_resource_requirements:
    requests:
      cpu: 500m
      memory: 1Gi
  task_resource_requirements:
    requests:
      cpu: 500m
      memory: 1Gi
```

## Troubleshooting

### Storage class not bound

If PostgreSQL PVC events show `no storage class is set`, do **not** set `postgres_storage_class: ""` in the AWX CR. Omit the field entirely to use the cluster default StorageClass, or set an explicit class name:

```yaml
spec:
  postgres_storage_class: my-storage-class
```

### Operator kube-rbac-proxy ImagePullBackOff

AWX Operator 2.19.1 references `gcr.io/kubebuilder/kube-rbac-proxy:v0.15.0`, which was removed from GCR. This deployment retargets it to `quay.io/brancz/kube-rbac-proxy:v0.15.0` via `base/kustomization.yaml`.

### Pods forbidden by SCC

If pods fail with SCC validation errors after granting `anyuid`, check events:

```bash
oc get events -n awx --sort-by='.lastTimestamp'
```

For privileged job execution (only if required):

```yaml
spec:
  task_privileged: true
```

Then grant the privileged SCC:

```bash
oc adm policy add-scc-to-user privileged -z awx -n awx
```

### Image pull errors

Confirm the cluster can reach `quay.io` and that image pull secrets are configured if using a restricted registry.

### Remote Kustomize fetch fails

Ensure outbound HTTPS to `github.com` is allowed. As an alternative, clone the operator repo locally and point `base/kustomization.yaml` at the local path instead of the GitHub URL.

## Upgrade

1. Check [AWX Operator releases](https://github.com/ansible/awx-operator/releases) for a compatible operator/AWX version pair.
2. Update the tag in `base/kustomization.yaml` (`ref=` and `newTag`).
3. Update `image_version` in `base/awx-instance.yaml`.
4. Re-apply:

   ```bash
   oc apply -k overlays/openshift
   ```

5. For major version jumps, create an `AWXBackup` before upgrading. See the [operator upgrade docs](https://github.com/ansible/awx-operator/tree/devel/docs).

## Uninstall

Remove AWX and the operator (keeps the namespace and PVCs):

```bash
oc delete -k overlays/openshift
```

Remove persistent data:

```bash
oc delete pvc -n awx --all
```

Remove the namespace entirely:

```bash
oc delete namespace awx
```

## References

- [AWX Operator basic install](https://github.com/ansible/awx-operator/blob/devel/docs/installation/basic-install.md)
- [AWX Operator releases](https://github.com/ansible/awx-operator/releases)
- [AWX releases](https://github.com/ansible/awx/releases)
