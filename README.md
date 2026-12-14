# cinder-csi-vkcloud

Helm chart that runs the upstream [OpenStack Cinder CSI driver](https://github.com/kubernetes/cloud-provider-openstack/tree/master/docs/cinder-csi-plugin) on **self-managed Kubernetes clusters on VK Cloud IaaS** (plain VMs, not VK Cloud Kubernetes).

> Community project, not affiliated with or supported by VK. VK Cloud does not officially guarantee Cinder CSI on IaaS VMs; everything below was verified on a real cluster, see [Compatibility](#compatibility).

The driver itself is unchanged. The chart wraps the upstream `openstack-cinder-csi` chart and adds what you otherwise find out by trial and error:

- `cloud.conf` rendered for VK Cloud service users (domain `service-users`, metadata service, rescan on resize) with safe password quoting;
- three ways to supply credentials: plain values, an existing Secret, or an [External Secrets Operator](https://external-secrets.io) `ExternalSecret`;
- StorageClasses for VK Cloud volume types and a VolumeSnapshotClass;
- node plugin on every non-control-plane node (tolerates all taints), small resource requests, no host CA mount;
- optional snapshot-controller with CRDs.

## Prerequisites

1. **Service user.** Create a service user (сервисная учётная запись) in the VK Cloud project with the role **Младший администратор ВМ / Junior VM administrator** (`mcs_admin_vm_junior`). It is the narrowest built-in role that can create, attach and snapshot volumes. VK Cloud has no granular volume-only role.
2. **openrc.sh** of that user (*Project settings → API access*). You need `OS_AUTH_URL`, `OS_REGION_NAME`, `OS_PROJECT_ID`, `OS_USER_DOMAIN_NAME` and the password. Service users authenticate in the `service-users` domain; their auth URL may differ from the one of personal accounts.
3. Nodes must reach the metadata service (`169.254.169.254`) and the Keystone, Nova (8774) and Cinder (8776) endpoints.
4. Kubernetes ≥ 1.30. Tested on 1.35.

## Install

```bash
helm install cinder-csi oci://ghcr.io/en1ksh/charts/cinder-csi-vkcloud \
  --version 0.2.0 \
  --namespace cinder-csi --create-namespace \
  -f my-values.yaml
```

Argo CD: `repoURL: ghcr.io/en1ksh/charts`, `chart: cinder-csi-vkcloud`, `targetRevision: 0.2.0`.

Minimal `my-values.yaml` (see [examples/](examples/)):

```yaml
openstack:
  authURL: https://kz.infra.mail.ru:35357/v3/
  region: kz
  projectID: <OS_PROJECT_ID>
cloudConfig:
  mode: create
  credentials:
    username: <service user name>
    password: <password>
storageClasses:
  - name: ceph-ssd
    type: ceph-ssd
    isDefault: true
```

Check:

```bash
kubectl get csinode -o custom-columns=NODE:.metadata.name,DRIVERS:.spec.drivers[*].name
kubectl get nodes -L topology.cinder.csi.openstack.org/zone
```

## Values

| Key | Default | Description |
|---|---|---|
| `openstack.authURL` | `""` | `OS_AUTH_URL`. Required unless `cloudConfig.mode=existingSecret`. |
| `openstack.region` | `""` | `OS_REGION_NAME`. Required. |
| `openstack.projectID` | `""` | `OS_PROJECT_ID`. Required. |
| `openstack.userDomainName` | `service-users` | `users` for personal accounts. |
| `openstack.caFile` | `""` | CA bundle path inside the containers, normally not needed. |
| `openstack.metadataSearchOrder` | `metadataService` | |
| `openstack.blockStorageExtra` | `[]` | Extra lines for `[BlockStorage]`. |
| `cloudConfig.mode` | `create` | `create`, `existingSecret` or `externalSecret`. |
| `cloudConfig.credentials.*` | `""` | Username and password for `create`. |
| `cloudConfig.externalSecret.*` | | Store reference and remote keys for `externalSecret`. `creationPolicy: Orphan` keeps the Secret if the backend disappears. |
| `storageClassDefaults.*` | Delete, WaitForFirstConsumer, expansion on | Defaults for every StorageClass. |
| `storageClasses` | `ceph-ssd`, `ceph-hdd` | `name`, `type`, `isDefault`, `availability`, `reclaimPolicy`, `fsType`, `parameters`, `annotations`, `labels`, `mountOptions`. |
| `volumeSnapshotClass.enabled` | `true` | Rendered only if the `snapshot.storage.k8s.io/v1` API exists. |
| `volumeSnapshotClass.forceCreate` | `false` | Needed to snapshot attached volumes, see limitations. |
| `extraObjects` | `[]` | Extra manifests, rendered with `tpl`. |
| `prometheusRule.enabled` | `false` | Basic alerts as a `PrometheusRule` (rendered only if the `monitoring.coreos.com/v1` API exists). |
| `prometheusRule.severity` | `warning` | Severity label of all alerts. |
| `prometheusRule.pvcPendingFor` | `30m` | How long a PVC of this chart's StorageClasses may stay `Pending`. |
| `prometheusRule.labels`, `prometheusRule.extraRules` | | Labels for rule selection, additional rules. |
| `snapshot-controller.enabled` | `false` | Install snapshot-controller and CRDs ([piraeus chart](https://github.com/piraeusdatastore/helm-charts)). |
| `openstack-cinder-csi.*` | | Passed to the [upstream chart](https://github.com/kubernetes/cloud-provider-openstack/tree/master/charts/cinder-csi-plugin). `secret.name` and `secret.filename` define the Secret this chart renders. |

Values are checked against `values.schema.json`: unknown keys and typos in this chart's own sections fail the install. The `openstack-cinder-csi` and `snapshot-controller` sections are passed through unchecked.

### VK Cloud volume types

| Type | Notes |
|---|---|
| `ceph-hdd` | 3 replicas on different storage servers. |
| `ceph-ssd` | 3 replicas on different storage servers. Good default. |
| `high-iops` | 2 replicas on **one** storage server, no availability guarantee, recovery up to ~11 h. Avoid for data you cannot lose. |
| `high-iops-ha` | 2 replicas on different servers, failover 30 s – 5 min. Not in every zone. |
| `ef-nvme` | Local NVMe, available on request. Not tested. |

Availability zones differ between regions (e.g. MS1, GZ1, ME1, PA2 in Moscow, KTP and QAZ in Kazakhstan). With `WaitForFirstConsumer` a volume is created in the zone of the node, read from the metadata service; set `availability` only to pin a class to one zone.

## Compatibility

Tested with this chart (0.3.0, driver v1.35.0) on Kubernetes 1.35, VK Cloud region **KZ**, service user with `mcs_admin_vm_junior`:

| Feature | Result |
|---|---|
| Dynamic provisioning, attach, mount | ✅ |
| Data survives pod recreation | ✅ |
| Moving a pod to another node | ✅ ~27 s, of which ~20 s detach/attach. A short `Multi-Attach error` event is expected. |
| Offline expansion | ✅ |
| **Online expansion** | ❌ VK Cloud Cinder exposes API microversion up to 3.37, the driver needs 3.42 for in-use volumes (HTTP 406). |
| Snapshot of a detached volume | ✅ ReadyToUse in ~30 s |
| Snapshot of an attached volume | ✅ with `volumeSnapshotClass.forceCreate: true`, restore verified. Without it Cinder returns 400 "status must be available". The snapshot is crash-consistent, see below. |
| Delete volume / snapshot | ✅ |
| Topology | ✅ `topology.cinder.csi.openstack.org/zone` set from the metadata service |
| Moscow region | ⚠️ not tested |

Reports from other regions and setups are welcome via issues.

## Limitations and operations

**Snapshots of attached volumes.** With `forceCreate` Cinder snapshots the volume while it is in use, without freezing the filesystem. Only data the application has already flushed to disk (fsync) is in the snapshot, the same as after a power loss. For databases prefer their own backup tools, or stop writes before taking the snapshot.

**Expanding a volume.** Online expansion does not work. Edit the PVC size, delete the pod (or scale the workload to zero), wait for the PVC condition `FileSystemResizePending`, start the pod again; the filesystem is grown on mount.

**Node failure.** If a node dies, its volumes stay attached until Kubernetes force-detaches them, which takes about 6 minutes. To speed this up once you are sure the VM is really stopped:

```bash
kubectl taint node <node> node.kubernetes.io/out-of-service=nodeshutdown:NoExecute
# after the node is back
kubectl taint node <node> node.kubernetes.io/out-of-service-
```

Never set the taint while the VM may still be running: the volume could end up attached to two VMs.

**Credentials in the node plugin.** The upstream chart mounts the same Secret into the controller and the node plugin, so every node holds the service user password. The node service only needs `[BlockStorage]` and `[Metadata]`; splitting the Secret is a possible future improvement.

**Secret backend on Cinder.** If the store that holds the credentials (e.g. Vault) itself runs on Cinder volumes, keep `creationPolicy: Orphan` and a copy of `cloud.conf` outside the cluster, otherwise a cold start is a chicken-and-egg problem.

## Monitoring

`prometheusRule.enabled: true` adds alerts based on kubelet metrics and kube-state-metrics:

| Alert | Fires when |
|---|---|
| `CinderCSIControllerDown` | The controller Deployment has no available replicas for 5 min. |
| `CinderCSINodePluginUnavailable` | The node plugin DaemonSet is unavailable on some node for 15 min. |
| `CinderCSIVolumeOperationsFailing` | kubelet reports failed attach, mount, unmount or resize of Cinder volumes. |
| `CinderCSIPVCPending` | A PVC of this chart's StorageClasses stays `Pending` longer than `pvcPendingFor`. With `WaitForFirstConsumer` an unused PVC is also `Pending`, so tune or drop it via `extraRules` if you pre-create PVCs. |

## Migrating from the upstream chart

The workloads this chart renders are identical to `openstack-cinder-csi` with the values in this chart's `values.yaml`, so you can switch an existing release in place. Keep `openstack-cinder-csi.secret.name` equal to your current Secret and use `cloudConfig.mode: existingSecret` first, then move to another mode if needed. Existing StorageClasses are immutable: give the new ones the same parameters or other names.

## License

Apache License 2.0. The upstream charts are Apache 2.0 as well.

## Development

```bash
helm dependency build charts/cinder-csi-vkcloud
helm unittest --with-subchart=false charts/cinder-csi-vkcloud
```

Tests live in `charts/cinder-csi-vkcloud/tests` ([helm-unittest](https://github.com/helm-unittest/helm-unittest)). CI also runs `ct lint` and validates the rendered manifests of every file in `ci/` and `examples/` with [kubeconform](https://github.com/yannh/kubeconform), with Helm 3 and Helm 4.

## Releasing

Bump `version` in `charts/cinder-csi-vkcloud/Chart.yaml`, merge to `main`, push a tag `v<version>`. The workflow packages the chart, pushes it to `oci://ghcr.io/en1ksh/charts` and creates a GitHub release with the `.tgz`.
