# Reference configuration

## Structure

This directory contains four key components of the reference configuration:

- The `reference-crs` tree contains the baseline configuration CRs which make
  up the Core reference configuration. These are further separated into
  optional vs required configuration.
- The yaml files in this top level support application and ongoing management
  of the reference configuration using Advanced Cluster Management (ACM)
  Policy. These yaml serve as manifests which define how CRs from the
  reference-crs tree are grouped into policies and apply certain use case
  specific patches to the policy wrapped CRs.
- The `template-values` directory holds ConfigMaps which provide values used in
  the ACM Policies. See the "Templating" section below for more details.
- The `reference-crs-kube-compare` tree contains the template copy of the
  baseline configuration for use by the
  [cluster-compare tool](https://github.com/openshift/kube-compare).

## Reference CRs

### Policy generation CRs

The reference includes several PolicyGenerator CRs named "core-xxx.yaml" at this
top level. These CRs serve as manifests and customization of the reference
configuration CRs. The PolicyGenerator CR is turned into ACM Policy CRs which
can then be used to configure one or more clusters with the reference
configuration. When these PolicyGenerator CRs and the reference-crs that they
enumerate are stored in a Git repository the [PolicyGenerator
GitOps/ArgoCD](https://docs.redhat.com/en/documentation/red_hat_advanced_cluster_management_for_kubernetes/2.14/html/governance/policy-deployment#policy-generator)
plugin will automatically convert them when synchronizing to a hub cluster. The
telco-hub reference in this repository creates a hub cluster with GitOps
operator configuration which supports this methodology. Alternately you can
convert these CRs to Policy locally using the same binary. For example:
`PolicyGenerator core-baseline.yaml`

#### Policy Generators

There are six reference PolicyGenerator CRs.

* `core-baseline` contains fixed required content
* `core-overlay` contains content where updates/patches are expected. This
  reference also contains the optional components
* `core-upgrade` contains policies which can be used to upgrade a cluster from
  the prior release to the current release.
* `core-upgrade-finish` contains policies which release MachineConfigPool worker
  nodes for upgrade. Its generator and policy names are release-suffixed,
  and it binds with `upgrade-version-5-0: ""`.
* `core-upgrade-precache` contains optional image pre-caching policies.
* `core-finish` contains the customer specific MCP policies used during
  initial installation. Its unpause policy is bound only until the `ztp-done`
  label is applied to a cluster. The MCP-limit policy remains bound for
  ongoing configuration management. Upgrade restoration uses the separate
  `core-custom-mcp-restore-maxavailable-5-0` policy in `core-upgrade-finish`.

Other custom content can be added through additional PolicyGenerator CRs.

#### Templating

These PolicyGenerator CRs create Policies which include ACM hub side
templates. These templates will pull values from 3 configmaps:

`template-values/hw-types` -- Hardware dependent data.

- Current set of keys are fixed valued based on hardware profiles (mcp names)
  as defined in core-overlay.

`template-values/regional` -- Values which may depend on the region/zone where a
cluster is deployed.

- keyed by a "region" label on the ManagedCluster
- eg %s-log-url -- a cluster labeled 'region: abcd' would use abcd-log-url
   from regional configmap

`<clusterName>` -- Values which are cluster specific. One ConfigMap per cluster
is needed. The ConfigMap name is the cluster name eg cluster-1234

- Current set of keys are fixed values

### Upgrading
The `core-overlay-registry-5-0` policy in `core-overlay.yaml` defines the IDMS
and CatalogSource together, once for this release. It uses the normal
`version: "5.0"` placement and ZTP wave 2 for installation and configuration
management, and can be reused by an upgrade CGU. Upgrade-only policies in
`core-upgrade.yaml` have no ZTP wave annotation.

IDMS must roll out to all nodes before `core-upgrade-prep-5-0` pauses worker
MCPs, so control-plane pods and worker DaemonSets can pull images during the
upgrade. The registry policy waits for every non-paused MCP to finish
updating. Keep IDMS content identical across both hops, including all required
mirrors, because workers remain paused until the final worker-release stage.
Each hop uses its own release's CatalogSource. CatalogSource updates do not
trigger MCO node rollouts; IDMS changes may cordon and drain nodes in unpaused
MCPs. See the operation-specific conditions and exceptions in
[Machine Config Operator](https://docs.redhat.com/en/documentation/openshift_container_platform/5.0/html/machine_configuration/machine-config-index).

The `core-upgrade.yaml` PolicyGenerator generates policies which support an
automated upgrade of the Core cluster. These policies can be used in support of
a single release upgrade or for an EUS-EUS upgrade which involves a double
upgrade. In the case of a double upgrade the worker nodes remain paused while
the control plane is upgraded twice using the `core-upgrade.yaml` policies from
both releases. When both control plane upgrades are complete the worker nodes
are released to upgrade once. Regardless of single or double release upgrade the
sequence for each release upgrade are the same:
 * **Update registry**: Reuse `core-overlay-registry-5-0` first to apply this
   release's IDMS and CatalogSource before the OpenShift upgrade. The registry
   content is defined only in `core-overlay.yaml`, with its normal version
   placement and ZTP wave.
 * **Upgrade prep**: Prepare for the upgrade by pausing worker
   MachineConfigPools and any other pre-work. This is the `core-upgrade-prep-##`
   policy in `core-upgrade.yaml`
 * **Upgrade OpenShift**: Upgrade the OpenShift control plane to the desired target
   release. This must be a valid upgrade path and must comply with the k8s
   requirement that you move through y-stream releases sequentially. This is the
   `core-upgrade-ocp-##` policy in `core-upgrade.yaml`
 * **Upgrade OLM day-2**: Upgrade any day-2 OLM operators as needed. Confirm
   compatibility of the Operator version with underlying OpenShift version. This
   is the `core-upgrade-olm-##` policy in `core-upgrade.yaml`
 * **Validation/completion**: Validation checks to ensure upgrade has
   completed. This is the `core-upgrade-validate-##` policy in
   `core-upgrade.yaml`
 * **Release workers**: Allow worker nodes to update. This is only done at the end
   of the second upgrade in two-release upgrade scenarios. This is the
   `core-upgrade-workers-N-5-0` policies in `core-upgrade-finish.yaml`

#### Pre-caching (optional)
The `core-upgrade-precache.yaml` PolicyGenerator defines policies that pre-pull
images onto nodes ahead of the upgrade maintenance window using the
`PinnedImageSet` CR. This allows the network-intensive image pull phase to
complete before the upgrade begins, reducing the time spent in the maintenance
window.

Four `PinnedImageSet` CRs are created, one for each combination of node role and
image type:

* `controlplane-olm-pinned-images` — OLM operator images for control-plane nodes
* `controlplane-releases-pinned-images` — OpenShift release images for control-plane nodes
* `worker-olm-pinned-images` — OLM operator images for worker nodes
* `worker-releases-pinned-images` — OpenShift release images for worker nodes

The `pinnedImages` list in each `PinnedImageSet` must be patched with the actual
image digests for your target olm(s) and/or release(s) before the policies are enforced.

To activate pre-caching on a cluster, add the label `upgrade-precache: ""` to
its `ManagedCluster` resource. This label is independent of the version labels
used by the upgrade policies, allowing pre-caching to begin before the upgrade
maintenance window.

The `core-upgrade-precache-validator-22` policy checks that pre-caching has
completed on all nodes by verifying that `currentGeneration == desiredGeneration`
for each `PinnedImageSet`.

After the upgrade completes, the `core-upgrade-precache-cleanup-22` policy in
`core-upgrade-finish.yaml` removes the four `PinnedImageSet` CRs. This policy
uses `mustnothave` compliance so it is safe to include even when pre-caching was
not used — it is compliant when the objects do not exist.

#### Worker Node Upgrade
At the completion of control plane upgrade the completion policies are used to
unpause worker MachineConfigPools (MCP) allowing them to update. This typically
involves cordon/drain and reboot of the nodes. The reference policies here
presume that the cluster and workloads are structured to allow all nodes in an
MCP to be cordoned/drained and rebooted simultaneously. This significantly
accelerates upgrades but requires appropriate cluster and application design. In
specific:
* The worker nodes are partitioned into multiple MCPs in support of upgrades. eg
  10 MCPs each comprising ~10% of the nodes.
* The nodes in each MCP are labeled as a unique
  `topology.kubernetes.io/zone`. ie all nodes in the MCP have the same value for
  this label and nodes in two different MCPs have different values for this
  label. This helps ensure that pod replicas are scheduled to different zones
  (thus different MCPs). When scheduled this way the reboot of an MCP does not
  violate any PodDisruptionBudget for the replicaset -- assuming sufficient
  number of zones and cluster capacity.
* The upgrade policy for MCPs holding nodes which can't be updated
  simultaneously are updated to set maxUnavailable to an appropriate value. For
  example given a single MCP with unique configuration (ie it contains the only
  valid nodes for a class of workload pods) with only 3 nodes. The MCP is
  hosting pods with 3 replicas (one per node). The maxUnavailable for this MCP
  would be set to 1 instead of the 100% in the reference. This ensures nodes are
  updated serially and high availability of the pods in this MCP is maintained.

#### Orchestrating upgrade
With the registry, prep, ocp, olm and completion policies defined the upgrade can be
orchestrated by enforcing those policies in the correct order. This can be done
with the Topology Aware Lifecycle Manager operator. This operator works by
reconciling ClusterGroupUpgrade CRs in which the set of policies, and the order
in which to enforce them, is defined. For a double upgrade scenario which
updates the worker nodes after the second control-plane upgrade the set of CGU
CRs to use would look similar to these:

For a 4.22 → 5.0 → 5.1 double hop, render both releases' policy generators
using their maintained kustomizations. Their policies have release-suffixed
names, so both versions can coexist in `ztp-core-policies`. Each release
reuses its registry policy first in that hop's CGU, with its normal `version`
placement. IDMS and CatalogSource content is defined only in that release's
`core-overlay.yaml` generator; no placement override or locally created policy
is needed. The CGUs select each hop's policies and the final release's
worker-release policies.

All 5.0 upgrade policies, including finish, bind with
`upgrade-version-5-0: ""`. Versioned finish policies can be bound during a
hop without being enforced: they remain in `inform` unless named in a CGU.
For this double hop, omit 5.0 worker release from the first CGU and use the
5.1 finish policies only after the second control-plane upgrade.

Keep each release's upgrade label until its last selected stage completes.
For this double hop, remove `upgrade-version-5-0` after hop 1, and retain
`upgrade-version-5-1` until final MCP restore. For a standalone 5.0 upgrade,
retain `upgrade-version-5-0` through its worker release and restore instead.
Use separate CGUs for prep, worker release and restore because their MCP
settings conflict when enforced together. No separate finish label is needed.

The ManagedCluster `version` label is typically set through GitOps-managed
ClusterInstance `extraLabels`. TALM/CGU can change it during upgrades because
ClusterInstance reapplies the label only when its spec changes. In GitOps,
change `extraLabels.ManagedCluster.version` from `"5.0"` to `"5.1"` either
before applying the upgrade labels or after the upgrade completes. This prevents
later ClusterInstance spec changes from restoring the old version label.

Start with the first hop's target version and apply all stage labels:

```bash
oc label --overwrite managedcluster test-cluster \
  version=5.0 upgrade-version-5-0= upgrade-version-5-1=
```

Both CGUs can be created together. The first changes `version` to `5.1` on
completion, which binds the final release's configuration policies. The
second CGU is blocked on the first CGU. Workers remain paused across both
hops. The final release's reference CGUs provide the complete worker release
and restore sequence.

First control plane upgrade:

```yaml
---
apiVersion: ran.openshift.io/v1alpha1
kind: ClusterGroupUpgrade
metadata:
  name: core-upgrade-5-0
  namespace: default
spec:
  actions:
    afterCompletion:
      addClusterLabels:
        version: "5.1"
      removeClusterLabels:
        - upgrade-version-5-0
      deleteObjects: true
  clusters:
  - test-cluster
  enable: true
  managedPolicies:
    - core-overlay-registry-5-0
    - core-upgrade-prep-5-0
    - core-upgrade-ocp-5-0
    - core-upgrade-olm-5-0
    - core-upgrade-validate-5-0
  remediationStrategy:
    maxConcurrency: 1
    timeout: 480
```

Second control plane upgrade:

```yaml
---
apiVersion: ran.openshift.io/v1alpha1
kind: ClusterGroupUpgrade
metadata:
  name: core-upgrade-5-1
  namespace: default
spec:
  actions:
    afterCompletion:
      # Keep the upgrade label until final MCP restore completes.
      deleteObjects: true
  clusters:
  - test-cluster
  enable: true
  managedPolicies:
    - core-overlay-registry-5-1
    - core-upgrade-prep-5-1
    - core-upgrade-ocp-5-1
    - core-upgrade-olm-5-1
    - core-upgrade-validate-5-1
  remediationStrategy:
    maxConcurrency: 1
    timeout: 480
  blockingCRs:
  - name: core-upgrade-5-0
    namespace: default
```

Release worker nodes, clean up pre-cache objects, then restore MCP settings
with two chained CGUs from the final release:

```yaml
---
# Release the worker MachineConfigPools after the final control plane upgrade,
# and clean up the pre-caching PinnedImageSet CRs.
#
# Target clusters carry common=core and upgrade-version-5-1="". That label is
# applied before the upgrade and retained through the final MCP restore CGU.
#
# Each core-upgrade-workers-N-5-1 policy unpauses one worker MCP in turn, so the
# nodes in that pool cordon, drain and reboot while the other pools continue to
# carry workload. Policies are remediated in the order listed.
#
# Blocked on core-upgrade-5-1, the final control plane upgrade. That name is
# used by both the single hop and the last hop of the double hop, so this CGU
# works unchanged for either path. All of the CGUs can therefore be applied at
# the same time and TALM will sequence them.
apiVersion: ran.openshift.io/v1alpha1
kind: ClusterGroupUpgrade
metadata:
  name: core-upgrade-finish-5-1
  namespace: default
spec:
  clusterLabelSelectors:
    - matchLabels:
        common: "core"
        upgrade-version-5-1: ""
  enable: true
  managedPolicies:
    - core-upgrade-workers-1-5-1
    - core-upgrade-workers-2-5-1
    - core-upgrade-workers-3-5-1
    # Removes the PinnedImageSet CRs created by the pre-caching policies. These
    # manifests use complianceType mustnothave, so this policy is compliant --
    # and this step a no-op -- when pre-caching was not used.
    - core-upgrade-precache-cleanup-5-1
  actions:
    afterCompletion:
      deleteObjects: true
  remediationStrategy:
    maxConcurrency: 1
    timeout: 480
  blockingCRs:
    - name: core-upgrade-5-1
      namespace: default
---
# Restore the steady state maxUnavailable on the worker MachineConfigPools.
#
# core-custom-mcp-set-maxavailable-5-1 comes from core-finish.yaml, not from
# core-upgrade-mcps.yaml. Its placement is not conditioned on ztp-done, so
# it stays bound to the cluster after installation and can be enforced here.
#
# This is a separate CGU on purpose. core-upgrade-workers-N-5-1 enforces
# maxUnavailable: 100% and core-custom-mcp-set-maxavailable-5-1 enforces
# maxUnavailable: 1. TALM keeps every policy in a CGU enforced for the lifetime
# of that CGU, so placing both in one CGU leaves the two policies fighting over
# the same field. Chaining with blockingCRs lets the first CGU delete its
# enforced copies before this one begins.
apiVersion: ran.openshift.io/v1alpha1
kind: ClusterGroupUpgrade
metadata:
  name: core-upgrade-restore-mcp-5-1
  namespace: default
spec:
  clusterLabelSelectors:
    - matchLabels:
        common: "core"
        upgrade-version-5-1: ""
  enable: true
  managedPolicies:
    - core-custom-mcp-set-maxavailable-5-1
  actions:
    afterCompletion:
      removeClusterLabels:
        - upgrade-version-5-1
      deleteObjects: true
  remediationStrategy:
    maxConcurrency: 1
    timeout: 240
  blockingCRs:
    - name: core-upgrade-finish-5-1
      namespace: default
```

(Optional) In case you want to add pre-caching as a prestage step before the 
standard upgrade CGUs, a typical CGU sequence run in a previous maintenance window
would look similar to:

```
---
apiVersion: ran.openshift.io/v1alpha1
kind: ClusterGroupUpgrade
metadata:
  name: upgrade-precache
  namespace: default
spec:
  actions:
    afterCompletion:
      deleteObjects: true
  clusters:
  - test-cluster
  enable: true
  managedPolicies:
    - core-upgrade-precache-controlplane-5-0
    - core-upgrade-precache-worker-5-0
  remediationStrategy:
    maxConcurrency: 1
    timeout: 480
```


## Contributing

Given that the `reference-crs` and `reference-crs-kube-compare` versions of the
baseline configuration must be kept in sync, there is a github CI check than
enforces this.  Running `make check` in this directory locally is equivalent to
the CI.

If `make check` detects differences, you should take one of the following actions:

- Edit the `reference-crs` CRs or `reference-crs-kube-compare` templates so the
  templates match the corresponding CRs.
- For missing files, add the missing file to either the `reference-crs`
  directory, or the `reference-crs-kube-compare` directory and metadata.yaml

  - Alternatively, add the filename to the
    `reference-crs-kube-compare/compare_ignore`, but only if the CR in
    `reference-crs` should not be checked by the cluster-compare tool.
