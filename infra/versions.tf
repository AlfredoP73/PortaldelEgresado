terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    # =========================================================================
    # MULTI-CLOUD READY: Descomenta el proveedor adicional cuando desees
    # gestionar AWS + GCP o AWS + Azure desde un mismo estado raíz.
    # (También puedes desplegarlos de forma independiente desde infra/multicloud/)
    # =========================================================================
    # google = {
    #   source  = "hashicorp/google"
    #   version = "~> 5.0"
    # }
    # azurerm = {
    #   source  = "hashicorp/azurerm"
    #   version = "~> 3.100"
    # }
  }

  # ===========================================================================
  # BACKEND REMOTO (Opcional / Recomendado para equipos y CI/CD con GitOps)
  # Descomenta tras crear el bucket S3 de estado en tu cuenta AWS:
  # ===========================================================================
  # backend "s3" {
  #   bucket       = "portal-egresado-tfstate-<ACCOUNT_ID>"
  #   key          = "prod/aws/terraform.tfstate"
  #   region       = "us-east-1"
  #   encrypt      = true
  #   use_lockfile = true
  # }
}
