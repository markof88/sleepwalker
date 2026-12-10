# Not secret. Access is controlled by IAM, not by hiding names.
variable "project_id" {
  type    = string
  default = "agent-stack-lab-qhkld"
}

variable "region" {
  type    = string
  default = "europe-west3"
}

variable "mgmt_zones" {
  description = "One mgmt node per zone."
  type        = list(string)
  default     = ["europe-west3-a", "europe-west3-b", "europe-west3-c"]
}

variable "mgmt_machine_type" {
  type    = string
  default = "e2-standard-2"
}
