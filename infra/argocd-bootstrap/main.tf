# GitOps Bridge: install Argo CD once. After that Argo CD manages itself from
# platform/apps/argocd.yaml, so OpenTofu ignores every later change.

terraform {
  required_version = "~> 1.13.0"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 8.12"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.3"
    }
  }
  backend "gcs" {
    bucket = "agent-stack-lab-qhkld-tfstate"
    prefix = "argocd-bootstrap"
  }
}

variable "project_id" {
  type    = string
  default = "agent-stack-lab-qhkld"
}

variable "region" {
  type    = string
  default = "europe-west3"
}

provider "google" {
  project = var.project_id
  region  = var.region
}

data "google_client_config" "current" {}

data "google_container_cluster" "mgmt" {
  name     = "mgmt"
  location = var.region
}

# The DNS endpoint has a publicly trusted certificate, so no cluster CA is needed.
provider "helm" {
  kubernetes = {
    host  = "https://${data.google_container_cluster.mgmt.control_plane_endpoints_config[0].dns_endpoint_config[0].endpoint}"
    token = data.google_client_config.current.access_token
  }
}

resource "helm_release" "argocd" {
  name             = "argocd"
  namespace        = "argocd"
  create_namespace = true
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = "10.20.7"
  values           = [file("${path.module}/../../platform/argocd/values.yaml")]
  wait             = true
  timeout          = 600

  lifecycle {
    ignore_changes = all
  }
}

# The root Application needs the CRDs from the release above, so it comes in a second
# release. After the first sync platform/apps/root.yaml manages it from git.
resource "helm_release" "root" {
  name       = "argocd-root"
  namespace  = "argocd"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  version    = "2.0.9"
  values     = [file("${path.module}/root-app.values.yaml")]

  depends_on = [helm_release.argocd]

  lifecycle {
    ignore_changes = all
  }
}
