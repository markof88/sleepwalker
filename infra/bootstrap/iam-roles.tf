# Long-lived IAM definitions live here, next to the state bucket, because this layer is
# never destroyed. GCP soft-deletes custom roles: between 7 and 37 days after deletion
# the role ID cannot be reused (hashicorp/google docs, google_project_iam_custom_role).
# A teardown of the foundation layer would otherwise block the next rebuild.

resource "google_project_service" "iam" {
  service            = "iam.googleapis.com"
  disable_on_destroy = false
}

# Sveltos logs in to workload clusters with GKE Workload Identity (no kubeconfig).
# It needs full Kubernetes API access there (add-ons bring ClusterRoles and CRDs),
# but it must never create, change or delete GKE clusters. So: roles/container.admin
# minus the cluster lifecycle permissions.
data "google_iam_role" "container_admin" {
  name = "roles/container.admin"
}

locals {
  sveltos_dropped = "^container\\.(clusters\\.(create|delete|update|createTagBinding|deleteTagBinding|impersonate)|hostServiceAgent\\.use|backendConfigs\\..*)$"
  sveltos_permissions = sort([
    for p in data.google_iam_role.container_admin.included_permissions : p
    if startswith(p, "container.") && !can(regex(local.sveltos_dropped, p))
  ])
}

# Moved here from infra/foundation on 10.12.2026 (import, no recreate).
import {
  id = "projects/${var.project_id}/roles/sveltosAddonManager"
  to = google_project_iam_custom_role.sveltos
}

resource "google_project_iam_custom_role" "sveltos" {
  role_id     = "sveltosAddonManager"
  title       = "Sveltos add-on manager"
  description = "Kubernetes API access in GKE clusters, no cluster lifecycle."
  permissions = local.sveltos_permissions

  depends_on = [google_project_service.iam]
}

output "sveltos_role" {
  value = google_project_iam_custom_role.sveltos.name
}

output "sveltos_permission_count" {
  value = length(local.sveltos_permissions)
}
