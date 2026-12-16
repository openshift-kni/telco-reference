
# Installation artifacts

This directory contains example CRs for installation of a Telco Core cluster
using [Multi Cluster
Engine (MCE)](https://github.com/stolostron/deploy/tree/master/multiclusterengine). The
CRs contained here are examples and must be tuned/configured to your particular
hardware and environment. However these represent the best-practices and the
general pattern shown here is recommended.

The installation artifacts live under `clusterinstance/`, aligning this
reference with the `install/clusterinstance/` layout used by telco-ran.
Backwards-compatibility symlinks are kept at the previous top-level paths
(`extra-manifests`, `custom-manifests`,
`example-standard-clusterinstance.yaml`) so existing consumers and the
extracted container payload continue to resolve the old locations unchanged.
These compatibility symlinks are transitional and will be removed in a future
release; consumers should migrate to the `clusterinstance/` paths.

The contents fall into 3 categories. Each of these are described in more
detail in the following sections:

- clusterinstance/example-standard-clusterinstance.yaml -- A SiteConfig CR which defines the cluster
- clusterinstance/extra-manifests -- Additional reference CRs to apply to the cluster during installation
- clusterinstance/custom-manifests -- Additional custom/user specific CRs to apply to the cluster during installation

## SiteConfig CRs

The clusterinstance/example-standard-clusterinstance.yaml file contains a SiteConfig CR which defines the
topology and specific attributes of a cluster. This CR may be rendered into MCE
installation CRs using the [SiteGen
utility](https://github.com/openshift-kni/cnf-features-deploy/tree/master/ztp/siteconfig-generator). The
SiteConfig defines:

- cluster identity -- name, FQDN, API/ingress VIPs, etc
- cluster topology -- number of control plane and nodes, node labels for allocation to Machine Config Pools, etc
- cludter networking -- per-node network interface details, cluster networking attributes, etc
- node attributes -- ignition config may be provided to partition disks per node

## extra-manifests

The CRs in extra-manifests are exact copies of some CRs from the
../configuration tree. These CRs will be applied during installation to
accelerate the time to cluster-ready.

### NetworkManager no-auto-default

NetworkManager [automatically creates](https://networkmanager.dev/docs/admins/)
an in-memory DHCP connection ("Wired connection N") on every Ethernet
interface that has no profile, and each one retries DHCP every 45 seconds
(OCPBUGS-140850). Prevent it in one of two ways:

| | Install | Day 2 |
|---|---|---|
| Set `no-auto-default=*` (reference fix) | `nm-no-auto-default-{master,worker}.yaml` in extra-manifests | Apply the same MachineConfigs, see `../configuration/reference-crs/required/networking/` (node reboot) |
| Declare every interface explicitly | ClusterInstance `nodeNetwork` (see `eno2` in `example-standard-clusterinstance.yaml`) | [NodeNetworkConfigurationPolicy](../configuration/reference-crs/optional/networking/nodeNetworkConfigurationPolicy.yaml) through the NMState operator (no node reboot) |

With `no-auto-default=*` there is no fallback auto-configuration, so every
interface that needs an IP address in the host or non-default link settings
(such as MTU) **must** be declared in `nodeNetwork`, otherwise the
installation fails or an installed node loses connectivity.
Ports that do not need an IP address or non-default link settings (such as
MTU), including unused ones, can be left out: NetworkManager still brings them
link-up, with no IP and no DHCP. Declaring them is optional; if you do, use
`state: up` with `ipv4` and `ipv6` both `enabled: false`.

In Telco Core, install time configuration is preferred, so declare these
interfaces in `nodeNetwork` as in the table above, and use a
NodeNetworkConfigurationPolicy only to change them on day 2. A policy applies
to the nodes matched by its `nodeSelector`; settings such as IP addresses
usually differ per node, so create one per node (or one per group of nodes with
identical settings).

## custom-manifests

These CRs are an additional set of CRs which you want to apply to the cluster
during installation. The CRs here are treated in the same way as the
extra-manifests directory but are separated to make it easier to update the set
of reference manifests when new versions are released.

The example manifests included here define two Machine Config Pools for the
cluster which bind nodes based on the node-role.kubernetes.io label. The
examples here also set the Machine Config Pools to `paused: true` and
`maxUnavailable: 100%`. This results in a significant improvement in install
times by allowing all worker nodes to update simultaneously (before any workload
is applied). The assumption is that post-installation the Machine Config Pools
will be set to `paused: false` and when nodes are ready the MCP set to a
reasonable `maxUnavailable: <value>` for your use case.

### Optional GPU video-module workaround

Uncomment the video MachineConfig entries for affected node roles in the
extra-manifests ConfigMap generator in `clusterinstance/kustomization.yaml`.
