output "azure_resource_group" {
  description = "Nombre del Resource Group en Azure."
  value       = azurerm_resource_group.main.name
}

output "azure_container_app_url" {
  description = "URL pública HTTPS del servicio en Azure Container Apps."
  value       = "https://${azurerm_container_app.app.ingress[0].fqdn}"
}
