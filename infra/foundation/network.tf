resource "google_compute_network" "main" {
  name                    = "sleepwalker"
  auto_create_subnetworks = false
  depends_on              = [google_project_service.this]
}

# mgmt cluster subnet. Workload clusters get their own subnets from Crossplane.
resource "google_compute_subnetwork" "mgmt" {
  name                     = "mgmt"
  region                   = var.region
  network                  = google_compute_network.main.id
  ip_cidr_range            = "10.10.0.0/24"
  private_ip_google_access = true

  secondary_ip_range {
    range_name    = "mgmt-pods"
    ip_cidr_range = "10.11.0.0/17"
  }
  secondary_ip_range {
    range_name    = "mgmt-services"
    ip_cidr_range = "10.12.0.0/22"
  }
}

# Private nodes pull images and reach GitHub through Cloud NAT.
resource "google_compute_router" "main" {
  name    = "sleepwalker"
  region  = var.region
  network = google_compute_network.main.id
}

resource "google_compute_router_nat" "main" {
  name                               = "sleepwalker"
  router                             = google_compute_router.main.name
  region                             = var.region
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "ALL_SUBNETWORKS_ALL_IP_RANGES"

  log_config {
    enable = true
    filter = "ERRORS_ONLY"
  }
}
