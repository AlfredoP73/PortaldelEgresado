# =============================================================================
# Stack Multi-Cloud Independiente — Microsoft Azure (Container Apps)
# Lee automáticamente la URL del ALB de AWS desde el estado local de infra/
# (o permite pasarla manualmente vía variable aws_api_url_override).
# =============================================================================

terraform {
  required_version = ">= 1.5.0"
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 3.100"
    }
  }
}

provider "azurerm" {
  features {}
}

variable "azure_location" {
  type    = string
  default = "eastus"
}
variable "service_name" {
  type    = string
  default = "frontend-edge"
}
variable "container_image" {
  type    = string
  default = "mcr.microsoft.com/azuredocs/containerapps-helloworld:latest"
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

module "azure_service" {
  source          = "../../modules/azure"
  location        = var.azure_location
  service_name    = var.service_name
  container_image = var.container_image
  container_port  = var.container_port
  aws_api_url     = local.resolved_aws_api_url
}

output "azure_container_app_url" {
  value = module.azure_service.azure_container_app_url
}

output "connected_aws_api_url" {
  value = local.resolved_aws_api_url
}
