# Crossplane's GCP identity. The provider Pods use it through Workload Identity,
# so there is no JSON key anywhere.
resource "google_service_account" "crossplane" {
  account_id   = "crossplane"
  display_name = "Crossplane providers on mgmt"
}

# Create and change workload clusters, their subnets and node pools.
resource "google_project_iam_member" "crossplane" {
  for_each = toset([
    "roles/container.admin",
    "roles/compute.networkAdmin",
  ])
  project = var.project_id
  role    = each.value
  member  = google_service_account.crossplane.member
}

# Workload clusters run their nodes as this service account, so Crossplane may only
# act as this one, not as any service account in the project.
resource "google_service_account" "workload_nodes" {
  account_id   = "workload-nodes"
  display_name = "Workload cluster nodes"
}

resource "google_project_iam_member" "workload_nodes" {
  for_each = toset([
    "roles/container.defaultNodeServiceAccount",
    "roles/artifactregistry.reader",
  ])
  project = var.project_id
  role    = each.value
  member  = google_service_account.workload_nodes.member
}

resource "google_service_account_iam_member" "crossplane_uses_workload_nodes" {
  service_account_id = google_service_account.workload_nodes.name
  role               = "roles/iam.serviceAccountUser"
  member             = google_service_account.crossplane.member
}

# Kubernetes ServiceAccounts of the GCP providers in crossplane-system.
resource "google_service_account_iam_member" "crossplane_wi" {
  for_each           = toset(["provider-gcp-container", "provider-gcp-compute"])
  service_account_id = google_service_account.crossplane.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "serviceAccount:${var.project_id}.svc.id.goog[crossplane-system/${each.value}]"

  # The pool <project>.svc.id.goog only exists after the first cluster with Workload
  # Identity. In a new project the binding fails before that (rebuild test 29.12.2026).
  depends_on = [google_container_cluster.mgmt]
}

output "crossplane_gsa" {
  value = google_service_account.crossplane.email
}
