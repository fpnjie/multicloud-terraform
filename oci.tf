###############################################################################
# oci.tf — OCI: VCN, Internet Gateway, Route Table, Subnet, NSG, Reserved
#          Public IP, Ubuntu VM + Apache2
#
# Notes:
# - The route table is associated with the subnet inline (route_table_id on
#   the subnet resource) — there is no separate association resource.
# - The "security group" is a Network Security Group (NSG) attached to the
#   instance's VNIC. OCI allows traffic if EITHER the subnet's security list
#   OR the VNIC's NSG permits it, so the NSG rules below are sufficient.
# - Like GCP, the primary NIC (VNIC) is defined inside the instance via
#   create_vnic_details, with fixed private IP 10.3.1.50.
# - The reserved ("elastic") public IP attaches to the primary VNIC's private
#   IP after instance creation, via two data-source lookups.
###############################################################################

# Availability domains in the region (instance placement)
data "oci_identity_availability_domains" "ads" {
  compartment_id = var.oci_tenancy_ocid
}

# 1. Create VPC (Virtual Cloud Network in OCI)
resource "oci_core_vcn" "main" {
  compartment_id = var.oci_compartment_ocid
  cidr_blocks    = ["10.3.0.0/16"]
  display_name   = "main-vcn"
  dns_label      = "mainvcn"
}

# 2. Create Internet Gateway
resource "oci_core_internet_gateway" "gw" {
  compartment_id = var.oci_compartment_ocid
  vcn_id         = oci_core_vcn.main.id
  display_name   = "main-igw"
  enabled        = true
}

# 3. Create Custom Route Table
resource "oci_core_route_table" "public" {
  compartment_id = var.oci_compartment_ocid
  vcn_id         = oci_core_vcn.main.id
  display_name   = "public-rt"

  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_internet_gateway.gw.id
  }
}

# 4 + 5. Create a Subnet, associated with the Route Table inline
resource "oci_core_subnet" "public" {
  compartment_id = var.oci_compartment_ocid
  vcn_id         = oci_core_vcn.main.id
  cidr_block     = "10.3.1.0/24"
  display_name   = "public-subnet"
  dns_label      = "public"
  route_table_id = oci_core_route_table.public.id
}

# 6. Create Security Group (NSG) to allow ports 22, 80, 443
resource "oci_core_network_security_group" "allow_web" {
  compartment_id = var.oci_compartment_ocid
  vcn_id         = oci_core_vcn.main.id
  display_name   = "allow-web-nsg"
}

resource "oci_core_network_security_group_security_rule" "ssh" {
  network_security_group_id = oci_core_network_security_group.allow_web.id
  direction                 = "INGRESS"
  protocol                  = "6" # TCP
  source                    = var.allowed_cidr
  source_type               = "CIDR_BLOCK"

  tcp_options {
    destination_port_range {
      min = 22
      max = 22
    }
  }
}

resource "oci_core_network_security_group_security_rule" "http" {
  network_security_group_id = oci_core_network_security_group.allow_web.id
  direction                 = "INGRESS"
  protocol                  = "6"
  source                    = var.allowed_cidr
  source_type               = "CIDR_BLOCK"

  tcp_options {
    destination_port_range {
      min = 80
      max = 80
    }
  }
}

resource "oci_core_network_security_group_security_rule" "https" {
  network_security_group_id = oci_core_network_security_group.allow_web.id
  direction                 = "INGRESS"
  protocol                  = "6"
  source                    = var.allowed_cidr
  source_type               = "CIDR_BLOCK"

  tcp_options {
    destination_port_range {
      min = 443
      max = 443
    }
  }
}

resource "oci_core_network_security_group_security_rule" "egress_all" {
  network_security_group_id = oci_core_network_security_group.allow_web.id
  direction                 = "EGRESS"
  protocol                  = "all"
  destination               = "0.0.0.0/0"
  destination_type          = "CIDR_BLOCK"
}

# Latest Canonical Ubuntu 22.04 image compatible with the chosen shape
data "oci_core_images" "ubuntu" {
  compartment_id           = var.oci_compartment_ocid
  operating_system         = "Canonical Ubuntu"
  operating_system_version = "22.04"
  shape                    = var.oci_shape
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"
}

# 7 + 9. Instance with primary VNIC (fixed private IP 10.3.1.50, NSG attached)
#        Ubuntu 22.04 with Apache2 installed/enabled via cloud-init user_data.
resource "oci_core_instance" "web" {
  compartment_id      = var.oci_compartment_ocid
  availability_domain = data.oci_identity_availability_domains.ads.availability_domains[0].name
  display_name        = "web-server-oci"
  shape               = var.oci_shape

  # Only used by Flex shapes (e.g. VM.Standard.A1.Flex); ignored otherwise
  dynamic "shape_config" {
    for_each = length(regexall("Flex", var.oci_shape)) > 0 ? [1] : []
    content {
      ocpus         = var.oci_flex_ocpus
      memory_in_gbs = var.oci_flex_memory_gb
    }
  }

  source_details {
    source_type = "image"
    source_id   = data.oci_core_images.ubuntu.images[0].id
  }

  create_vnic_details {
    subnet_id        = oci_core_subnet.public.id
    private_ip       = "10.3.1.50"
    assign_public_ip = false # a reserved IP is attached below instead
    display_name     = "web-vnic"
    nsg_ids          = [oci_core_network_security_group.allow_web.id]
  }

  metadata = {
    ssh_authorized_keys = file(var.ssh_public_key_path)
    user_data           = base64encode(file("${path.module}/scripts/install_apache.sh"))
  }
}

# Look up the primary VNIC and its private IP so the reserved IP can attach
data "oci_core_vnic_attachments" "web" {
  compartment_id = var.oci_compartment_ocid
  instance_id    = oci_core_instance.web.id
}

data "oci_core_private_ips" "web" {
  vnic_id = data.oci_core_vnic_attachments.web.vnic_attachments[0].vnic_id
}

# 8. Assign a reserved ("elastic") public IP to the VNIC's private IP
resource "oci_core_public_ip" "web" {
  compartment_id = var.oci_compartment_ocid
  lifetime       = "RESERVED"
  display_name   = "web-reserved-ip"
  private_ip_id  = data.oci_core_private_ips.web.private_ips[0].id
}
