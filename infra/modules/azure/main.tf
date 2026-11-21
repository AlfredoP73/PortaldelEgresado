# =============================================================================
# Módulo Multi-Cloud — Microsoft Azure (Resource Group + Azure Container Apps)
# Equivalente serverless de contenedores a ECS Fargate, conectado al ALB de AWS.
# =============================================================================

resource "azurerm_resource_group" "main" {
  name     = "rg-${var.project_name}-${var.environment}"
  location = var.location

  tags = {
    Proyecto     = var.project_name
    Ambiente     = var.environment
    Gestionado   = "Terraform"
    Arquitectura = "Multi-Cloud-AWS-Azure"
  }
}

resource "azurerm_log_analytics_workspace" "main" {
  name                = "law-${var.project_name}-${var.environment}"
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name
  sku                 = "PerGB2018"
  retention_in_days   = 30
}

resource "azurerm_container_app_environment" "main" {
  name                       = "cae-${var.project_name}-${var.environment}"
  location                   = azurerm_resource_group.main.location
  resource_group_name        = azurerm_resource_group.main.name
  log_analytics_workspace_id = azurerm_log_analytics_workspace.main.id
}

resource "azurerm_container_app" "app" {
  name                         = "ca-${var.project_name}-${var.service_name}"
  container_app_environment_id = azurerm_container_app_environment.main.id
  resource_group_name          = azurerm_resource_group.main.name
  revision_mode                = "Single"

  ingress {
    external_enabled = true
    target_port      = var.container_port
    traffic_weight {
      percentage      = 100
      latest_revision = true
    }
  }

  template {
    min_replicas = 0
    max_replicas = 3

    container {
      name   = var.service_name
      image  = var.container_image
      cpu    = 0.25
      memory = "0.5Gi"

      env {
        name  = "AWS_API_BASE_URL"
        value = var.aws_api_url
      }

      env {
        name  = "AUTH_URL"
        value = var.aws_api_url
      }

      env {
        name  = "CLOUD_PROVIDER"
        value = "azure-container-apps"
      }

      dynamic "env" {
        for_each = var.extra_env
        content {
          name  = env.key
          value = env.value
        }
      }
    }
  }
}
