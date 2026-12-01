#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Configure a persistent Q35 libvirt domain for hardware-emulation CI.

Enable QEMU IOAPIC and Intel virtual IOMMU support. Set the toswitch1
underlay NIC to igb and the toswitch2 NIC to multiqueue virtio. Attach
an emulated igb PF and six virtio VFs to a per-VM bridge. Two VFs trunk
VLANs 33 and 44, and the other four are split between those access VLANs.
"""

import sys
import xml.etree.ElementTree as ET


def configure_domain(domain, vf_bridge, mac_prefix):
    machine = domain.find("os/type").get("machine", "")
    if "q35" not in machine:
        raise ValueError(f"hardware emulation requires a Q35 domain, found {machine}")

    features = domain.find("features")
    ioapic = features.find("ioapic")
    if ioapic is None:
        ioapic = ET.SubElement(features, "ioapic")
    ioapic.set("driver", "qemu")

    devices = domain.find("devices")
    iommu = devices.find("iommu")
    if iommu is None:
        iommu = ET.SubElement(devices, "iommu", model="intel")
    if iommu.get("model") != "intel":
        raise ValueError("hardware emulation requires an Intel virtual IOMMU")
    driver = iommu.find("driver")
    if driver is None:
        driver = ET.SubElement(iommu, "driver")
    driver.attrib.update(intremap="on", caching_mode="on", iotlb="on")

    for network, model in (("toswitch1", "igb"), ("toswitch2", "virtio")):
        nic = devices.find(f"interface/source[@network='{network}']/..")
        if nic is None:
            raise ValueError(f"missing {network} interface")
        # Let libvirt allocate a PCIe slot when replacing a legacy CI NIC.
        old_model = nic.find("model")
        if old_model.get("type") != model:
            old_model.set("type", model)
            address = nic.find("address")
            if address is not None:
                nic.remove(address)
            old_driver = nic.find("driver")
            if old_driver is not None:
                nic.remove(old_driver)
        if model == "virtio":
            configure_virtio(nic, queues="4", rx_queue_size="1024")

    # One bridge per VM models the PF's embedded switch and isolates nodes
    # that run the same VF-to-VF workload. The PF uses the bridge's default VLAN.
    for slot, vlans in enumerate(((), (33, 44), (33, 44), (33,), (33,), (44,), (44,))):
        mac = f"{mac_prefix}:{slot:02x}"
        nic = devices.find(f"interface/mac[@address='{mac}']/..")
        if nic is not None:
            continue
        nic = ET.SubElement(devices, "interface", type="bridge")
        ET.SubElement(nic, "mac", address=mac)
        ET.SubElement(nic, "source", bridge=vf_bridge)
        ET.SubElement(nic, "model", type="virtio" if slot else "igb")
        if slot:
            configure_virtio(nic)
            vlan = ET.SubElement(nic, "vlan")
            if len(vlans) > 1:
                vlan.set("trunk", "yes")
            for tag in vlans:
                ET.SubElement(vlan, "tag", id=str(tag))


def configure_virtio(nic, **attributes):
    driver = nic.find("driver")
    if driver is None:
        driver = ET.SubElement(nic, "driver")
    driver.attrib.update(iommu="on", ats="on", **attributes)


if __name__ == "__main__":
    source, destination, bridge, prefix = sys.argv[1:]
    tree = ET.parse(source)
    configure_domain(tree.getroot(), bridge, prefix)
    tree.write(destination, encoding="unicode")
