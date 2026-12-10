# Grout L2Trunk SR-IOV test plan

[Epic CNF-28823](https://redhat.atlassian.net/browse/CNF-28823)

## Test environments

| Environment | Test platform | Coverage |
| --- | --- | --- |
| Upstream CI | QEMU VMs in containerlab | Run the emulated connectivity matrix as topology support becomes available. |
| Downstream PR gating | OpenShift on a virtualized cluster with access to the hypervisor | Gate PRs with the lower-cost VM suite. Use hypervisor access to configure the emulated NIC topology and capture traffic on virtual links. |
| Bare-metal validation | Physical OpenShift workers with real SR-IOV NICs connected to the containerlab fabric | Verify SR-IOV Network Operator integration, NIC embedded switching, and jumbo frames on the physical path. |

## Feature context

Verify SR-IOV workload connectivity for the [Grout L2Trunk enhancement](../../enhancements/grout-l2trunk.md).

On the grout data path, an `L2Trunk` with `spec.type: SRIOV` uses the VF
selected by `spec.sriov.pfName` and `spec.sriov.vfIndex` as a shared VLAN
trunk. Each `L2VNI` maps a VLAN to its VXLAN VNI through `spec.trunk.name`
and `spec.trunk.vlan.tag`. Pods attach through SR-IOV
`NetworkAttachmentDefinition` resources using VLAN-configured workload
VFs on the same PF as their local trunk VF. The NIC switches local
same-VLAN traffic between workload VFs, and grout handles traffic to remote
endpoints and the L2 gateway.

## Containerlab topology

Containerlab provides a fixed leaf–spine fabric. Test fixtures configure
its nodes for each scenario. The OpenShift topology includes tenant HTTP
servers on the external leaves. See the [topology definition](../e2e/ocp.clab.yml).

## Connectivity testing

Start an HTTP server on the destination endpoint and curl its test-network IP
from the source endpoint. Use the source pod's secondary IP explicitly, for
example with `curl --interface "$client_ip" --fail --max-time 10`. Each
connectivity matrix row defines the placement used to select the source and
destination IPs. Check the HTTP status and response body and capture the
traffic where the row specifies a forwarding path.

Fetch two known response bodies, one smaller than the workload MTU and
one larger. With agnhost netexec, send a repeated ASCII character to
`/echo?msg=…` and compare the response with the input. Use 512 bytes and
twice the configured workload MTU, for example. TCP segments the larger response, so use captures or a separate
MTU-sized probe to verify the packet size. For bare-metal MTU validation,
run at workload MTUs 1500 and 9000. Allow for VLAN and VXLAN overhead on
the relevant links and verify that the encapsulated traffic crosses the
underlay without fragmentation.

## VM testing

The [QEMU fixture](../../clab/qemu/ARCHITECTURE.md#emulated-sr-iov-vfs)
uses independent virtio NICs to represent VFs. Each NIC is backed by a TAP
on the hypervisor, inside the containerlab node in the upstream fixture.
The guest exposes these NICs as `toleafkind1v0` through `toleafkind1v5`.
The `config/grout-qemu` overlay sets the controller's test-only
`TEST_FLAG_DO_NOT_USE_EMULATED_SRIOV_VFS` variable. This makes
`L2Trunk.spec.sriov` resolve a VF to `<pfName>v<vfIndex>` in place of
looking up the hardware VF through sysfs. Workload pods attach through
macvlan on the guest virtio netdev. This lane exercises VLAN forwarding
and grout with virtio and a Linux bridge. Hardware VF discovery, NIC
switch behavior, and SR-IOV Network Operator integration are covered on
bare metal.

The hypervisor's VLAN-filtering bridge `toleafkind1_br` acts as PF A's
embedded switch. The TAPs for VF 0 and 1 carry tagged VLANs 33 and 44.
The TAPs for workload VFs 2 and 3 are untagged access ports in VLAN 33,
and VFs 4 and 5 are access ports in VLAN 44. The guest underlay NIC and
the containerlab-facing port use the bridge's default VLAN. To emulate
PF B, add a second VLAN-filtering bridge with its own trunk and workload
TAPs and corresponding guest NIC names. Connect only PF A's bridge to
the fabric so traffic from PF B reaches it through grout.

### VM-based testing matrix

Create the underlay and overlay CRs for each row. For trunk scenarios,
select the emulated trunk VF through its PF name and VF index and map the
VLAN to the L2VNI. Create a namespaced NAD per workload port and place
the pods on the nodes in the matrix. Run the HTTP and capture checks,
then delete the pods, NADs, scenario CRs, and test namespaces.

This example attaches the client to VF 2 on PF A in VLAN 33. For the
second workload port on the same PF and VLAN, use a separate NAD with
master `toleafkind1v3` and assign the server a distinct IP such as
`192.0.2.12/24`. Label the nodes before applying the pods.

```yaml
apiVersion: k8s.cni.cncf.io/v1
kind: NetworkAttachmentDefinition
metadata:
  name: pf-a-vf2
  namespace: l2trunk-test
spec:
  config: |
    {
      "cniVersion": "0.3.1",
      "name": "pf-a-vf2",
      "type": "macvlan",
      "master": "toleafkind1v2",
      "mode": "bridge",
      "ipam": {"type": "static", "addresses": [{"address": "192.0.2.11/24"}]}
    }
---
apiVersion: v1
kind: Pod
metadata:
  name: client
  namespace: l2trunk-test
  annotations:
    k8s.v1.cni.cncf.io/networks: pf-a-vf2
spec:
  nodeSelector:
    l2trunk-test-node: node-1
  containers:
    - name: client
      image: curlimages/curl:8.12.1
      command: ["sleep", "86400"]
```

#### Pod to pod traffic

| Test | Traffic | Emulated placement | Coverage |
| --- | --- | --- | --- |
| VM-01 | Pod to pod | Same node, separate workload ports on PF A | Run on the current fixture. Verify same-VLAN switching in the hypervisor bridge and confirm HTTP bypasses grout. |
| VM-03 | Pod to pod | Different nodes, PF A on both | Add a second node. Verify HTTP over VXLAN through both trunk ports once the fixture supports them. |
| VM-04 | Pod to pod | Different nodes, PF A and PF B | Add a second node and PF B. Verify the local trunk selection on each node and HTTP over VXLAN. |
| VM-06 | Pod to pod | Same node, PF A and PF B | Pending support for two local trunks on one VNI bridge. |
| VM-07 | Pod to pod, L2 → L3 → L2 | Different nodes, distinct L2VNIs sharing one L3VNI | Add a second node and working trunk attachments. Verify HTTP through the local gateways and capture the shared L3 VNI on the virtual underlay. |

#### Pod to external host traffic

Use the [external fabric endpoint](#external-fabric-traffic) as the HTTP server.

| Test | Traffic | Emulated placement | Coverage |
| --- | --- | --- | --- |
| VM-02 | Pod to external host | Workload port and underlay on PF A | Run once the trunk is wired into grout. Verify HTTP crosses the virtual trunk, grout gateway, and underlay. |
| VM-05 | Pod to external host | Workload port on PF B, underlay on PF A | Add PF B with its own trunk. Verify HTTP enters grout on PF B and leaves through PF A. |

## Bare-metal testing

Use two OpenShift workers, each with two SR-IOV PFs labeled A and B in
the matrix. PF A uplinks to the fabric on each worker. PF B has no
fabric link. Select the worker with a pod `nodeSelector` and the PF with
the NAD's VF resource pool. Use different workload VFs for endpoints on
the same node and PF.

### SR-IOV Network Operator setup

Provision VFs on each PF with a `SriovNetworkNodePolicy`. Reserve VF 0
for the trunk and select only workload VF indices in the policy's
`nicSelector.pfNames` range, for example `enp1s0#1-4` with five VFs
provisioned. Use a distinct resource name per PF and use `netdevice`
for workload VFs. Verify that the trunk VF exists, has no configured
VLAN, and is outside the advertised workload pool before applying the
`L2Trunk`. Verify same-PF VF switching on each NIC, including the
unconnected PF B.

Create a `SriovNetwork` per PF and tenant VLAN. The operator generates
the NAD in `spec.networkNamespace` and the SR-IOV CNI configures the
workload VF VLAN. Map that VLAN to the tenant VNI via
`L2VNI.spec.trunk.name` and `L2VNI.spec.trunk.vlan.tag`. Use static IPAM
and supply unique secondary addresses through the Multus network
selection. Give endpoints in the same L2VNI addresses in the same
subnet. For routed cases, use separate subnets and install a route to
the destination subnet via the source L2VNI gateway on the secondary
interface. Configure the return route on the server side as well.

### Bare-metal topology matrix

Apply the underlay, trunks, L2VNIs and any L3VNI needed by the row.
For rows that use different local trunks for a shared VNI, use
node-scoped L2VNI resources with the same VNI and disjoint node
selectors. Create the SriovNetworks and wait for their NADs and VF
pools before creating the pods. Confirm node placement, VF allocation,
and secondary IPs before running the HTTP checks. Delete the pods
before removing the SriovNetworks, scenario CRs and namespaces.
Remove any operator policies created solely for the test after the
trunk VFs have been released.

This example assumes the operator is installed in
`openshift-sriov-network-operator` and the PF A policy publishes
`pf_a_workloads`. Create a second network for PF B using its own
resource pool. Set the pod selector and IP for each matrix endpoint.

```yaml
apiVersion: sriovnetwork.openshift.io/v1
kind: SriovNetwork
metadata:
  name: pf-a-vlan33
  namespace: openshift-sriov-network-operator
spec:
  networkNamespace: l2trunk-test
  resourceName: pf_a_workloads
  vlan: 33
  ipam: |
    {"type": "static"}
---
apiVersion: v1
kind: Pod
metadata:
  name: server
  namespace: l2trunk-test
  annotations:
    k8s.v1.cni.cncf.io/networks: '[{"name":"pf-a-vlan33","ips":["192.0.2.12/24"]}]'
spec:
  nodeSelector:
    l2trunk-test-node: node-1
  containers:
    - name: server
      image: registry.k8s.io/e2e-test-images/agnhost:2.40
      args: ["netexec", "--http-port=8090"]
```

| Test | Client VF | Server VF | Expected forwarding |
| --- | --- | --- | --- |
| BM-01 | Node 1, PF A | Node 1, PF A, separate VF | HTTP succeeds through the NIC's embedded switch. Verify the HTTP flow bypasses grout. |
| BM-02 | Node 1, PF A | Node 1, PF B | Pending a design for attaching two local trunks to the same VNI bridge. The proposed L2VNI API references one trunk. Once supported, verify HTTP through both trunks and the local grout bridge. |
| BM-03 | Node 1, PF A | Node 2, PF A | HTTP succeeds through both local trunks and VXLAN. |
| BM-04 | Node 1, PF A | Node 2, PF B | HTTP succeeds through both local trunks and VXLAN. Configure the shared VNI with the appropriate local trunk on each node. |
| BM-07 | Node 1, PF A, source L2VNI | Node 2, PF A, destination L2VNI | HTTP succeeds across distinct subnets through the shared L3VNI. Verify the shared L3 VNI on the physical underlay. |

## External fabric traffic

Use a tenant endpoint such as `hostA_red` on `leafA`, which serves HTTP
on port 8090 in the OpenShift containerlab fixture. Configure the host's
routed subnet in the tenant VRF corresponding to the test L3VNI, and
verify the fabric has a return route to the pod subnet. The pod sends
traffic through its L2VNI gateway into the L3VNI. The physical path is
worker PF A → worker-facing leaf → spine → external leaf → host. The
VM suite uses the equivalent path from the emulated PF A uplink. Capture
on the workload trunk and fabric-facing path to confirm forwarding.

| Test | Client VF | Expected forwarding |
| --- | --- | --- |
| BM-05 | Node 1, PF A | HTTP succeeds through the PF A trunk, grout gateway, and underlay on PF A. |
| BM-06 | Node 1, PF B | HTTP succeeds through the PF B trunk, grout gateway, and underlay on PF A. |


## Two-server bare-metal fallback

- Use two OpenShift workers with one SR-IOV PF each and cable the PFs
  directly. Keep cluster management reachable separately.
- Reserve an untagged trunk VF on each PF for grout and provision the
  remaining workload VFs with the SR-IOV Network Operator as above.
- Carry the underlay over the direct link. Keep tenant VLANs off the
  wire so cross-node tenant traffic must use VXLAN.
- Configure VTEP reachability and BGP/EVPN peering between the workers.
  Run the connectivity tests at workload MTUs 1500 and 9000 with
  encapsulation headroom on the direct link.

### BM-F01 — Underlay and EVPN readiness

Use one node-scoped `Underlay` per worker, following the
[node-scoped underlay sample](../../config/samples/underlay-nodeselector-different-racks-per-node.yaml).
For example, configure the direct link with `198.51.100.0/31` on node 1
and `198.51.100.1/31` on node 2, unique VTEPs, and reciprocal BGP
neighbors. Probe each peer VTEP from the other worker's underlay routing
context, verify the configured link MTU, and confirm that the BGP EVPN
sessions are established before creating the workload pods.

### BM-F02 — Cross-node Layer 2

Use an `L2Trunk` named `workloads` on both nodes with the same local PF
name and `vfIndex: 0`, following the
[SR-IOV trunk example](../../enhancements/grout-l2trunk.md#examples).
Create an `L2VNI` with VNI 10100 and VLAN 33 on that trunk, and a
`SriovNetwork` for VLAN 33. Place one pod per worker with secondary IPs
`192.0.2.11/24` and `192.0.2.12/24`. Curl the remote pod over the
shared subnet and verify VXLAN VNI 10100 on the direct link.

### BM-F03 — Cross-node Layer 3

Reuse the trunk layout. Create two `L2VNI` resources on `workloads`
with VNI 10100 on VLAN 33 and VNI 10200 on VLAN 44. Set their `spec.gatewayIPs`
to `192.0.2.1/24` and `203.0.113.1/24`. For both set
`spec.routingDomain.type: L3VNI` and
`spec.routingDomain.l3vni.name: tenant-routing`. Create an `L3VNI`
named `tenant-routing` with VNI 10000, following the
[L3VNI sample](../../config/samples/l3vni.yaml). Create a SriovNetwork
for each VLAN and attach the node 1 client at `192.0.2.11/24` and
the node 2 server at `203.0.113.12/24`. Route each pod to the other's
subnet via its local gateway. Curl the remote pod, verify the remote
subnet route in the shared VRF, and capture VXLAN VNI 10000 on the
direct link.

The fallback covers underlay readiness and cross-node pod traffic.
The external traffic cases require a separate routed endpoint.
