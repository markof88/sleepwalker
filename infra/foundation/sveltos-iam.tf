# Sveltos logs in to workload clusters with GKE Workload Identity (no kubeconfig).
# It needs full Kubernetes API access there (add-ons bring ClusterRoles and CRDs),
# but it must never create, change or delete GKE clusters. So: a custom role made of
# roles/container.admin minus the cluster lifecycle permissions.
data "google_iam_role" "container_admin" {
  name = "roles/container.admin"
}

locals {
  sveltos_dropped = "^container\\.(clusters\\.(create|delete|update|createTagBinding|deleteTagBinding|impersonate)|hostServiceAgent\\.use|backendConfigs\\..*)$"
  sveltos_permissions = sort([
    for p in data.google_iam_role.container_admin.included_permissions : p
    if startswith(p, "container.") && !can(regex(local.sveltos_dropped, p))
  ])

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

resource "google_project_iam_custom_role" "sveltos" {
  role_id     = "sveltosAddonManager"
  title       = "Sveltos add-on manager"
  description = "Kubernetes API access in GKE clusters, no cluster lifecycle."
  permissions = local.sveltos_permissions
}

resource "google_service_account" "sveltos" {
  account_id   = "sveltos"
  display_name = "Sveltos on mgmt"
}

resource "google_project_iam_member" "sveltos" {
  project = var.project_id
  role    = google_project_iam_custom_role.sveltos.id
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

output "sveltos_permission_count" {
  value = length(local.sveltos_permissions)
}
