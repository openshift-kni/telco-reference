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
- The `kube-compare-reference` tree contains the template copy of the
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
* `core-upgrade-policies` contains the release specific policies which upgrade
  a cluster from the prior release to the current release. Include the copy
  from each release the cluster is upgrading through.
* `core-upgrade-precache` contains optional policies which pre-pull the release
  and OLM images onto the nodes ahead of the upgrade maintenance window.
* `core-upgrade-mcps` contains policies which release MachineConfigPool worker
  nodes for upgrade, one MCP at a time. Policy names and placement labels
  carry the release version so multiple releases can be rendered together.
* `core-finish` contains the customer specific MCP policies used during
  initial installation. Its unpause policy is bound only until the `ztp-done`
  label is applied to a cluster. The MCP-limit policy remains bound and is
  reused to restore `maxUnavailable` after upgrades.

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
The `core-upgrade-policies.yaml` PolicyGenerator generates policies which support an
automated upgrade of the Core cluster. These policies can be used in support of
a single release upgrade or for an EUS/ELC upgrade which involves a double
upgrade. In the case of a double upgrade the worker nodes remain paused while
the control plane is upgraded twice using the `core-upgrade-policies.yaml` policies from
both releases. When both control plane upgrades are complete the worker nodes
are released to upgrade once. Regardless of single or double release upgrade the
sequence for each release upgrade are the same:
 * **Update registry**: Run `core-overlay-registry-##` in `core-overlay.yaml`
   first at each hop to select that release's CatalogSource. IDMS must roll
   out to all nodes before the first `core-upgrade-prep-*` pauses worker MCPs,
   so control-plane pods and worker DaemonSets can pull images during the
   upgrade. The registry policy waits for every non-paused MCP to finish
   updating. Keep IDMS content identical across hops, because workers remain
   paused until the final worker-release stage. CatalogSource updates do not
   trigger MCO node rollouts; IDMS changes can cordon and drain nodes in
   unpaused MCPs. See the documented conditions and policy binding instructions
   in [examples/README.md](examples/README.md#double-hop).
 * **Upgrade prep**: Prepare for the upgrade by pausing worker
   MachineConfigPools and any other pre-work. This is the `core-upgrade-prep-##`
   policy in `core-upgrade-policies.yaml`
 * **Upgrade OpenShift**: Upgrade the OpenShift control plane to the desired target
   release. This must be a valid upgrade path and must comply with the k8s
   requirement that you move through y-stream releases sequentially. This is the
   `core-upgrade-ocp-##` policy in `core-upgrade-policies.yaml`
 * **Upgrade OLM day-2**: Upgrade any day-2 OLM operators as needed. Confirm
   compatibility of the Operator version with underlying OpenShift version. This
   is the `core-upgrade-olm-##` policy in `core-upgrade-policies.yaml`
 * **Validation/completion**: Validation checks to ensure upgrade has
   completed. This is the `core-upgrade-validate-##` policy in
   `core-upgrade-policies.yaml`
 * **Release workers**: Allow worker nodes to update. This is only done at the end
   of the second upgrade in two-release upgrade scenarios. This is the
   `core-upgrade-workers-N-5-1` policies in `core-upgrade-mcps.yaml`

The following overview applies to both single and double hops. `R` is the
policy suffix for the current hop's target release (`5-0` or `5-1`). TALM
runs policies in order within each CGU; `blockingCRs` sequences the CGUs.

```mermaid
flowchart TD
    precache["Optional pre-caching CGU<br/><code>core-upgrade-precache-*</code><br/>Pre-pull images and verify readiness"]

    subgraph hop["Upgrade CGU — one per release hop"]
        registry["<code>core-overlay-registry-R</code><br/>Select this hop's catalog and apply IDMS<br/>Wait for non-paused MCPs to finish updating"]
        prep["<code>core-upgrade-prep-R</code><br/>Pause worker MCPs"]
        ocp["<code>core-upgrade-ocp-R</code><br/>Upgrade the control plane"]
        olm["<code>core-upgrade-olm-R</code><br/>Upgrade day-2 operators"]
        validate["<code>core-upgrade-validate-R</code><br/>Validate this hop"]
        registry --> prep --> ocp --> olm --> validate
    end

    nextHop{"Another release hop?"}

    subgraph finish["Finish CGU — after the final hop only"]
        workers["<code>core-upgrade-workers-N-5-1</code><br/>Unpause and update worker MCPs in sequence"]
        cleanup["<code>core-upgrade-precache-cleanup-5-1</code><br/>Remove pre-caching resources"]
        workers --> cleanup
    end

    restore["Separate MCP restore CGU<br/><code>core-custom-mcp-set-maxavailable-5-1</code><br/>Restore steady-state worker disruption limits"]

    precache -.-> registry
    validate --> nextHop
    nextHop -->|"Yes: switch version label; keep workers paused"| registry
    nextHop -->|No| workers
    cleanup --> restore
```

Before the first worker pause, IDMS must reach all nodes, including workers.
For a double hop, keep IDMS identical between releases; the second registry
step changes the catalog while workers remain paused. Workers update only
once, after the final hop. MCP limit restoration uses a separate CGU so its
settings do not conflict with the worker-release policies.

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

The `core-upgrade-precache-validator-5-1` policy checks that pre-caching has
completed on all nodes by verifying that `currentGeneration == desiredGeneration`
for each `PinnedImageSet`.

After the upgrade completes, the `core-upgrade-precache-cleanup-5-1` policy in
`core-upgrade-policies.yaml` removes the four `PinnedImageSet` CRs. This policy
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
With the prep, ocp, olm and completion policies defined the upgrade can be
orchestrated by enforcing those policies in the correct order. This is done with
the Topology Aware Lifecycle Manager (TALM) operator, which reconciles
ClusterGroupUpgrade (CGU) CRs defining the set of policies and the order in
which to enforce them.

Reference CGU CRs covering the single hop, double hop, optional pre-caching
prestage and worker release are provided in [examples/](examples/), which
describes each file and the labels it needs.

The ManagedCluster `version` label is typically set through GitOps-managed
ClusterInstance `extraLabels`. TALM/CGU can change it during upgrades because
ClusterInstance reapplies the label only when its spec changes. In GitOps,
change `extraLabels.ManagedCluster.version` from `"5.0"` to `"5.1"` either
before applying the upgrade labels or after the upgrade completes. This prevents
later ClusterInstance spec changes from restoring the old version label.

Each CGU selects its target clusters by upgrade label. Keep that label until
all selected stages for that release complete. The `version` label selects the configuration
policies for the current hop's target release. For a single hop to 5.1:

```bash
oc label --overwrite managedcluster <cluster> \
  version=5.1 upgrade-version-5-1=
oc apply -f examples/cgu-upgrade.yaml
oc apply -f examples/cgu-upgrade-finish.yaml
```

For a 4.22 → 5.0 → 5.1 double hop, start with `version=5.0` and both upgrade
labels. The first CGU sets `version=5.1` in `afterCompletion`, binding the next
release's configuration policies. Both CGUs and the finish CGUs can be
created together; `blockingCRs` sequences them. The registry policy keeps its
normal version placement and is reused first by each hop's CGU. This ensures
IDMS and CatalogSource content is defined only in that release's
`core-overlay.yaml` generator.

Finish policies use the same `upgrade-version-*` placement as the rest of
their release's upgrade policies. They remain in `inform` until a CGU names
them. Hop 1 removes its label on completion; the final hop retains its label
through worker release and MCP restore. The final restore CGU removes it.

See [examples/README.md](examples/README.md) for complete commands and
release-5.0 policy setup.


## Contributing

Given that the `reference-crs` and `kube-compare-reference` versions of the
baseline configuration must be kept in sync, there is a github CI check than
enforces this.  Running `make check` in this directory locally is equivalent to
the CI.

If `make check` detects differences, you should take one of the following actions:

- Edit the `reference-crs` CRs or `kube-compare-reference` templates so the
  templates match the corresponding CRs.
- For missing files, add the missing file to either the `reference-crs`
  directory, or the `kube-compare-reference` directory and metadata.yaml

  - Alternatively, add the filename to the
    `kube-compare-reference/compare_ignore`, but only if the CR in
    `reference-crs` should not be checked by the cluster-compare tool.
