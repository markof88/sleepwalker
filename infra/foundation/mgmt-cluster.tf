# Regional: control plane in three zones, one node per zone.
resource "google_service_account" "mgmt_nodes" {
  account_id   = "mgmt-nodes"
  display_name = "mgmt cluster nodes"
}

# Least privilege for node VMs: logs, metrics, image pulls. Pods use Workload Identity.
resource "google_project_iam_member" "mgmt_nodes" {
  for_each = toset([
    "roles/container.defaultNodeServiceAccount",
    "roles/artifactregistry.reader",
  ])
  project = var.project_id
  role    = each.value
  member  = google_service_account.mgmt_nodes.member
}

resource "google_container_cluster" "mgmt" {
  name           = "mgmt"
  location       = var.region
  node_locations = var.mgmt_zones

  # No default node pool: the mgmt node pool below is managed on its own.
  initial_node_count  = 0
  deletion_protection = false

  network         = google_compute_network.main.id
  subnetwork      = google_compute_subnetwork.mgmt.id
  networking_mode = "VPC_NATIVE"
  ip_allocation_policy {
    cluster_secondary_range_name  = "mgmt-pods"
    services_secondary_range_name = "mgmt-services"
  }

  datapath_provider = "ADVANCED_DATAPATH"

  release_channel {
    channel = "RAPID"
  }

  # Access only through the DNS endpoint, authorized by Google IAM. No IP endpoint,
  # so no allowlist of home IPs.
  control_plane_endpoints_config {
    dns_endpoint_config {
      allow_external_traffic = true
    }
    ip_endpoints_config {
      enabled = false
    }
  }

  private_cluster_config {
    enable_private_nodes = true
  }

  workload_identity_config {
    workload_pool = "${var.project_id}.svc.id.goog"
  }

  # GKE hardening guide: restrict anonymous access. LIMITED keeps only the health
  # endpoints open to unauthenticated requests.
  anonymous_authentication_config {
    mode = "LIMITED"
  }

  logging_config {
    enable_components = ["SYSTEM_COMPONENTS"]
  }
  monitoring_config {
    enable_components = ["SYSTEM_COMPONENTS"]
  }

  depends_on = [google_project_service.this]
}

resource "google_container_node_pool" "mgmt" {
  name       = "system"
  cluster    = google_container_cluster.mgmt.id
  node_count = 1 # per zone, so 3 nodes

  node_config {
    machine_type    = var.mgmt_machine_type
    disk_type       = "pd-balanced"
    disk_size_gb    = 50
    image_type      = "COS_CONTAINERD"
    service_account = google_service_account.mgmt_nodes.email
    oauth_scopes    = ["https://www.googleapis.com/auth/cloud-platform"]

    workload_metadata_config {
      mode = "GKE_METADATA"
    }
    shielded_instance_config {
      enable_secure_boot          = true
      enable_integrity_monitoring = true
    }
  }

  network_config {
    enable_private_nodes = true
  }

  management {
    auto_repair  = true
    auto_upgrade = true
  }
}
