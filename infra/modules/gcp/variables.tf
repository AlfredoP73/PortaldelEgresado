variable "project_id" {
  description = "ID del proyecto en Google Cloud Platform."
  type        = string
}

variable "region" {
  description = "Región de GCP (ej. us-central1)."
  type        = string
  default     = "us-central1"
}

variable "project_name" {
  description = "Prefijo de nombres de recursos."
  type        = string
  default     = "portal"
}

variable "environment" {
  description = "Entorno (dev, staging, prod)."
  type        = string
  default     = "prod"
}

variable "service_name" {
  description = "Nombre del microservicio o frontend que se desplegará en GCP Cloud Run."
  type        = string
  default     = "edge-service"
}

variable "container_image" {
  description = "Imagen Docker a desplegar en Cloud Run (Artifact Registry o pública)."
  type        = string
  default     = "us-docker.pkg.dev/cloudrun/container/hello"
}

variable "container_port" {
  description = "Puerto HTTP que expone el contenedor."
  type        = number
  default     = 8000
}

variable "aws_api_url" {
  description = "URL pública del ALB en AWS para comunicación Multi-Cloud (AWS <-> GCP)."
  type        = string
}

variable "extra_env" {
  description = "Variables de entorno adicionales para el contenedor en Cloud Run."
  type        = map(string)
  default     = {}
}
