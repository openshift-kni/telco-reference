#!/bin/bash

MCPROLE=${MCPROLE:-master}

# MachineConfig to set NetworkManager no-auto-default=* so it stops auto-creating "Wired connection N"
# DHCP connections on unconfigured interfaces, each retrying DHCP every 45 seconds (OCPBUGS-140850).
# CAUTION: with no-auto-default=*, every interface that needs an IP address in the host
# or non-default link settings (such as MTU) MUST be declared in the ClusterInstance
# nodeNetwork configuration.

cat << EOF
apiVersion: machineconfiguration.openshift.io/v1
kind: MachineConfig
metadata:
  name: 99-nm-no-auto-default-${MCPROLE}
  labels:
    machineconfiguration.openshift.io/role: ${MCPROLE}
spec:
  config:
    ignition:
      version: 3.2.0
    storage:
      files:
        # [main]
        # no-auto-default=*
        - path: /etc/NetworkManager/conf.d/99-no-auto-default.conf
          mode: 420
          overwrite: true
          contents:
            source: data:text/plain,%5Bmain%5D%0Ano-auto-default%3D*%0A
EOF
