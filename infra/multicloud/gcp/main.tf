# =============================================================================
# Stack Multi-Cloud Independiente — Google Cloud Platform (Cloud Run)
# Lee automáticamente la URL del ALB de AWS desde el estado local de infra/
# (o permite pasarla manualmente vía variable aws_api_url_override).
# =============================================================================

terraform {
  required_version = ">= 1.5.0"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
  }
}

provider "google" {
  project = var.gcp_project_id
  region  = var.gcp_region
}

variable "gcp_project_id" { type = string }
variable "gcp_region" {
  type    = string
  default = "us-central1"
}
variable "service_name" {
  type    = string
  default = "frontend-edge"
}
variable "container_image" {
  type    = string
  default = "us-docker.pkg.dev/cloudrun/container/hello"
}
variable "container_port" {
  type    = number
  default = 80
}
variable "aws_api_url_override" {
  description = "Opcional: URL del ALB en AWS si el estado de AWS no está local."
  type        = string
  default     = ""
}

data "terraform_remote_state" "aws_core" {
  count   = var.aws_api_url_override == "" ? 1 : 0
  backend = "local"
  config = {
    path = "${path.module}/../../terraform.tfstate"
  }
}

locals {
  resolved_aws_api_url = var.aws_api_url_override != "" ? var.aws_api_url_override : try(data.terraform_remote_state.aws_core[0].outputs.alb_url, "http://placeholder-aws-alb")
}

module "gcp_service" {
  source          = "../../modules/gcp"
  project_id      = var.gcp_project_id
  region          = var.gcp_region
  service_name    = var.service_name
  container_image = var.container_image
  container_port  = var.container_port
  aws_api_url     = local.resolved_aws_api_url
}

output "gcp_service_url" {
  value = module.gcp_service.gcp_service_url
}

output "gcp_artifact_registry_url" {
  value = module.gcp_service.gcp_artifact_registry_url
}

output "connected_aws_api_url" {
  value = local.resolved_aws_api_url
}
