###############################################################################
# gcp.tf — GCP: VPC, Route, Subnet, Firewall, Static IP, Ubuntu VM + Apache2
#
# Notes:
# - GCP has an implicit internet gateway; the custom route references it via
#   next_hop_gateway = "default-internet-gateway".
# - Routes apply network-wide, so no separate subnet/route association exists.
# - GCP has no standalone NIC resource; the NIC (with a fixed internal IP in
#   the subnet) is defined inside the instance, with the static external IP
#   attached via access_config.
###############################################################################

# 1. Create VPC
resource "google_compute_network" "main" {
  name                    = "main-vpc"
  auto_create_subnetworks = false
}

# 2 + 3. Create Custom Route to the (implicit) Internet Gateway
resource "google_compute_route" "internet" {
  name             = "internet-route"
  network          = google_compute_network.main.name
  dest_range       = "0.0.0.0/0"
  next_hop_gateway = "default-internet-gateway"
  priority         = 100
}

# 4. Create a Subnet
resource "google_compute_subnetwork" "public" {
  name          = "public-subnet"
  ip_cidr_range = "10.2.1.0/24"
  region        = var.gcp_region
  network       = google_compute_network.main.id
}

# 6. Create Security Group (firewall rule) to allow ports 22, 80, 443
resource "google_compute_firewall" "allow_web" {
  name    = "allow-web-traffic"
  network = google_compute_network.main.name

  allow {
    protocol = "tcp"
    ports    = ["22", "80", "443"]
  }

  source_ranges = [var.allowed_cidr]
  target_tags   = ["web"]
}

# 8. Assign a static ("elastic") external IP
resource "google_compute_address" "web" {
  name   = "web-static-ip"
  region = var.gcp_region
}

# 7 + 9. Instance with NIC (fixed internal IP 10.2.1.50) + static external IP;
#        Ubuntu 22.04 with Apache2 installed and enabled via startup script.
resource "google_compute_instance" "web" {
  name         = "web-server-gcp"
  machine_type = var.gcp_machine_type
  zone         = var.gcp_zone
  tags         = ["web"]

  boot_disk {
    initialize_params {
      image = "ubuntu-os-cloud/ubuntu-2204-lts"
    }
  }

  network_interface {
    subnetwork = google_compute_subnetwork.public.id
    network_ip = "10.2.1.50"

    access_config {
      nat_ip = google_compute_address.web.address
    }
  }

  metadata = {
    ssh-keys = "ubuntu:${file(var.ssh_public_key_path)}"
  }

  metadata_startup_script = file("${path.module}/scripts/install_apache.sh")
}
