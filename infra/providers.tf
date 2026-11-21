provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Proyecto    = var.project_name
      Ambiente    = var.environment
      Gestionado  = "Terraform"
      Metodologia = "IaC-GitOps"
      Institucion = "Universidad-Popular-del-Cesar"
    }
  }
}

# =============================================================================
# PROVEEDORES MULTI-CLOUD (Listos para activar cuando extiendas a otra nube)
# =============================================================================
# provider "google" {
#   project = var.gcp_project_id
#   region  = var.gcp_region
# }
#
# provider "azurerm" {
#   features {}
# }
