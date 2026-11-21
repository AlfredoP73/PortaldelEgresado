# =============================================================================
# Variables Globales y de Entorno — Portal del Egresado UPC (IaC Multi-Cloud)
# =============================================================================

variable "project_name" {
  description = "Prefijo base para nombrar todos los recursos de infraestructura."
  type        = string
  default     = "portal"
}

variable "environment" {
  description = "Nombre del entorno de despliegue (dev, staging, prod)."
  type        = string
  default     = "prod"
}

variable "aws_region" {
  description = "Región principal de AWS."
  type        = string
  default     = "us-east-1"
}

variable "azs" {
  description = "Zonas de disponibilidad de AWS (Multi-AZ)."
  type        = list(string)
  default     = ["us-east-1a", "us-east-1b"]
}

# --- Red VPC ---
variable "vpc_cidr" {
  description = "Bloque CIDR principal de la VPC."
  type        = string
  default     = "10.0.0.0/16"
}

variable "public_subnets" {
  description = "CIDRs de subredes públicas (ALB y NAT Gateway)."
  type        = list(string)
  default     = ["10.0.1.0/24", "10.0.2.0/24"]
}

variable "app_private_subnets" {
  description = "CIDRs de subredes privadas de aplicación (Tareas ECS Fargate)."
  type        = list(string)
  default     = ["10.0.3.0/24", "10.0.4.0/24"]
}

variable "data_private_subnets" {
  description = "CIDRs de subredes privadas aisladas de datos (RDS y EC2 portal_data)."
  type        = list(string)
  default     = ["10.0.5.0/24", "10.0.6.0/24"]
}

variable "enable_nat_gateway" {
  description = "Habilita NAT Gateway para salida segura a internet desde subredes privadas."
  type        = bool
  default     = true
}

# --- Roles IAM (AWS Academy vs Cuenta Propia) ---
variable "task_execution_role_arn" {
  description = "ARN del rol de ejecución ECS. En AWS Academy usa arn:aws:iam::<ACCOUNT_ID>:role/LabRole. Déjalo vacío en cuenta propia para que Terraform lo cree."
  type        = string
  default     = ""
}

variable "task_role_arn" {
  description = "ARN del rol de tarea ECS (acceso a S3/SSM). En AWS Academy usa el mismo LabRole. Déjalo vacío en cuenta propia."
  type        = string
  default     = ""
}

variable "ec2_instance_profile_name" {
  description = "Instance Profile de EC2 para portal_data (SSM + ECR + RDS). En AWS Academy usa LabInstanceProfile."
  type        = string
  default     = "LabInstanceProfile"
}

# --- Base de Datos RDS PostgreSQL ---
variable "db_engine_version" {
  description = "Versión de PostgreSQL en Amazon RDS."
  type        = string
  default     = "15"
}

variable "db_instance_class" {
  description = "Clase de instancia RDS."
  type        = string
  default     = "db.t3.micro"
}

variable "db_allocated_storage" {
  description = "Almacenamiento en GB para RDS."
  type        = number
  default     = 20
}

variable "db_multi_az" {
  description = "Habilita replicación síncrona Multi-AZ en RDS."
  type        = bool
  default     = true
}

variable "db_username" {
  description = "Usuario administrador de PostgreSQL."
  type        = string
  default     = "postgres"
}

variable "db_password" {
  description = "Contraseña de PostgreSQL en RDS (mínimo 8 caracteres, sin /, @, comillas ni espacios)."
  type        = string
  sensitive   = true
}

# --- ECS Fargate y Microservicios ---
variable "microservices" {
  description = "Lista de microservicios desplegados en Amazon ECS Fargate."
  type        = list(string)
  default     = ["auth", "companies", "graduates", "matchmaking", "dashboard"]
}

variable "ecs_task_cpu" {
  description = "CPU por tarea Fargate (256 = 0.25 vCPU)."
  type        = number
  default     = 256
}

variable "ecs_task_memory" {
  description = "Memoria RAM en MB por tarea Fargate."
  type        = number
  default     = 512
}

variable "ecs_desired_count" {
  description = "Número inicial de réplicas por microservicio ECS."
  type        = number
  default     = 1
}

variable "ecs_min_capacity" {
  description = "Mínimo de tareas para Application Auto Scaling."
  type        = number
  default     = 1
}

variable "ecs_max_capacity" {
  description = "Máximo de tareas para Application Auto Scaling."
  type        = number
  default     = 3
}

variable "ecs_cpu_target_value" {
  description = "Umbral de utilización promedio de CPU (%) para escalado automático."
  type        = number
  default     = 70
}

variable "image_tags" {
  description = "Mapa de etiquetas de imagen Docker por microservicio (inmutables por SHA en GitOps)."
  type        = map(string)
  default = {
    auth        = "latest"
    companies   = "latest"
    graduates   = "latest"
    matchmaking = "latest"
    dashboard   = "latest"
  }
}

# --- EC2 Auxiliar (RabbitMQ, Loki, Grafana, DB Init y Agente GitOps Pull) ---
variable "data_instance_type" {
  description = "Tipo de instancia EC2 para portal_data."
  type        = string
  default     = "t3.small"
}

variable "git_repo_url" {
  description = "URL del repositorio Git que clonará portal_data y vigilará el agente GitOps."
  type        = string
  default     = "https://github.com/AlfredoP73/PortaldelEgresado.git"
}

variable "git_branch" {
  description = "Rama de Git vigilada para GitOps."
  type        = string
  default     = "main"
}

variable "ec2_build_initial_images" {
  description = "Si es true, portal_data compila y sube las 5 imágenes iniciales a ECR (útil si no tienes Docker local)."
  type        = bool
  default     = true
}

variable "enable_gitops_pull_agent" {
  description = "Si es true, instala en portal_data un agente systemd GitOps (modelo pull) que reconcilia ECS con gitops/environments/prod/desired-state.json cada 60s."
  type        = bool
  default     = true
}

variable "ec2_key_name" {
  description = "Nombre opcional de Key Pair EC2 (dejar vacío para operar solo con AWS SSM sin llaves SSH)."
  type        = string
  default     = ""
}

# --- Secretos de Aplicación (Inyectados por terraform.tfvars o GitHub Secrets) ---
variable "jwt_secret_key" {
  description = "Clave secreta para firmar tokens JWT (mínimo 32 caracteres)."
  type        = string
  sensitive   = true
}

variable "internal_api_token" {
  description = "Token compartido para comunicación interna entre microservicios."
  type        = string
  sensitive   = true
}

variable "smtp_host" {
  description = "Servidor SMTP para correos de recuperación/notificaciones."
  type        = string
  default     = "smtp.gmail.com"
}

variable "smtp_port" {
  description = "Puerto SMTP."
  type        = string
  default     = "587"
}

variable "smtp_user" {
  description = "Usuario SMTP."
  type        = string
  default     = ""
}

variable "smtp_pass" {
  description = "Contraseña o App Password de SMTP."
  type        = string
  sensitive   = true
  default     = ""
}

variable "smtp_from_email" {
  description = "Correo remitente SMTP."
  type        = string
  default     = ""
}

variable "groq_api_key" {
  description = "API Key de Groq para Copiloto IA, Reclutamiento a Ciegas e Insights (opcional; degrada a heurística local si está vacía)."
  type        = string
  sensitive   = true
  default     = ""
}

variable "groq_model" {
  description = "Modelo LLM principal en Groq."
  type        = string
  default     = "openai/gpt-oss-120b"
}

variable "groq_fast_model" {
  description = "Modelo LLM rápido en Groq."
  type        = string
  default     = "openai/gpt-oss-20b"
}

# --- Integración Multi-Cloud (CORS y Extensiones Opcionales) ---
variable "extra_cors_origins" {
  description = "Orígenes adicionales permitidos (ej. URL del frontend desplegado en GCP Cloud Storage o Azure Static Web Apps)."
  type        = list(string)
  default     = []
}

variable "gcp_project_id" {
  description = "(Multi-Cloud opcional) ID del proyecto en Google Cloud Platform."
  type        = string
  default     = ""
}

variable "gcp_region" {
  description = "(Multi-Cloud opcional) Región de despliegue en Google Cloud Platform."
  type        = string
  default     = "us-central1"
}

variable "azure_location" {
  description = "(Multi-Cloud opcional) Región de despliegue en Microsoft Azure."
  type        = string
  default     = "eastus"
}
