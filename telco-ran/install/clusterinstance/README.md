# Structure

This directory contains example `ClusterInstance` CRs for installation of a Telco RAN cluster using [siteconfig operator](https://github.com/stolostron/siteconfig) and [Multi Cluster Engine (MCE)](https://github.com/stolostron/deploy/tree/master/multiclusterengine). The CRs contained here are examples and must be tuned/configured to your particular hardware and environment. However these represent the best-practices and the general pattern shown here is recommended.

## extra-manifests

The `extra-manifests/` directory contains reference CRs that are applied to the cluster during installation. `kustomization.yaml` packages them into the `sno-extra-manifest-configmap` ConfigMap, which the example ClusterInstances reference through `extraManifestsRefs`.

### NetworkManager no-auto-default

NetworkManager [automatically creates](https://networkmanager.dev/docs/admins/) an in-memory DHCP connection ("Wired connection N") on every Ethernet interface that has no profile, and each one retries DHCP every 45 seconds (OCPBUGS-140850). Prevent it in one of two ways:

| | Install | Day 2 (node reboot) |
|---|---|---|
| Set `no-auto-default=*` (reference fix) | `99-nm-no-auto-default-{master,worker}` in `extra-manifests/`, referenced by the ClusterInstance `extraManifestsRefs` ConfigMap | Apply the same MachineConfigs |
| Declare every interface explicitly | ClusterInstance `nodeNetwork` (see `eno2` in `example-sno.yaml`) | MachineConfig that adds a NetworkManager `.nmconnection` file for the interface under `/etc/NetworkManager/system-connections` |

With `no-auto-default=*` there is no fallback auto-configuration, so every interface that needs an IP address in the host or non-default link settings (such as MTU) **must** be declared in `nodeNetwork`, otherwise the installation fails or an installed node loses connectivity. Ports that do not need an IP address or non-default link settings (such as MTU), including unused ones, can be left out: NetworkManager still brings them link-up, with no IP and no DHCP. Declaring them is optional; if you do, use `state: up` with `ipv4` and `ipv6` both `enabled: false`.

The NMState operator is not part of the RAN reference, so day-2 interface changes need a MachineConfig and therefore a node reboot (plan a maintenance window).
