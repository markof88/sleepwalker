# Sveltos logs in to workload clusters with GKE Workload Identity (no kubeconfig).
# Its GCP role is the custom role sveltosAddonManager (container.admin minus cluster
# lifecycle). The custom role sveltosAddonManager lives in infra/bootstrap (never destroyed),
# because GCP blocks a deleted role ID for up to 37 days.
removed {
  from = google_project_iam_custom_role.sveltos
  lifecycle {
    destroy = false
  }
}

locals {
  # Sveltos components that talk to managed clusters (Sveltos docs,
  # register/workload_identity.md), namespace projectsveltos.
  sveltos_ksas = [
    "access-manager",
    "addon-controller",
    "event-manager",
    "hc-manager",
    "sc-manager",
    "techsupport-controller",
    "mcp-server",
  ]
}

resource "google_service_account" "sveltos" {
  account_id   = "sveltos"
  display_name = "Sveltos on mgmt"
}

resource "google_project_iam_member" "sveltos" {
  project = var.project_id
  role    = "projects/${var.project_id}/roles/sveltosAddonManager"
  member  = google_service_account.sveltos.member
}

resource "google_service_account_iam_member" "sveltos_wi" {
  for_each           = toset(local.sveltos_ksas)
  service_account_id = google_service_account.sveltos.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "serviceAccount:${var.project_id}.svc.id.goog[projectsveltos/${each.value}]"
}

output "sveltos_gsa" {
  value = google_service_account.sveltos.email
}
