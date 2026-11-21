variable "location" {
  description = "Región de Microsoft Azure (ej. eastus)."
  type        = string
  default     = "eastus"
}

variable "project_name" {
  description = "Prefijo base de recursos."
  type        = string
  default     = "portal"
}

variable "environment" {
  description = "Entorno (dev, staging, prod)."
  type        = string
  default     = "prod"
}

variable "service_name" {
  description = "Nombre del microservicio o frontend que se desplegará en Azure Container Apps."
  type        = string
  default     = "edge-service"
}

variable "container_image" {
  description = "Imagen Docker a desplegar en Azure Container Apps."
  type        = string
  default     = "mcr.microsoft.com/azuredocs/containerapps-helloworld:latest"
}

variable "container_port" {
  description = "Puerto HTTP que expone el contenedor."
  type        = number
  default     = 8000
}

variable "aws_api_url" {
  description = "URL pública del ALB en AWS para comunicación Multi-Cloud (AWS <-> Azure)."
  type        = string
}

variable "extra_env" {
  description = "Variables de entorno adicionales."
  type        = map(string)
  default     = {}
}
