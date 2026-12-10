output "mgmt_dns_endpoint" {
  value = google_container_cluster.mgmt.control_plane_endpoints_config[0].dns_endpoint_config[0].endpoint
}

output "mgmt_get_credentials" {
  value = "gcloud container clusters get-credentials mgmt --location ${var.region} --project ${var.project_id} --dns-endpoint"
}
