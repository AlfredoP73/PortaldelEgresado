# =============================================================================
# Orquestador Raíz Terraform — Portal del Egresado UPC
# Arquitectura Principal en AWS (ECS Fargate + ALB + S3 + RDS Multi-AZ + SSM)
# Preparado para extensión Multi-Cloud (GCP / Azure)
# =============================================================================

module "aws_core" {
  source = "./modules/aws"

  project_name              = var.project_name
  environment               = var.environment
  aws_region                = var.aws_region
  azs                       = var.azs
  vpc_cidr                  = var.vpc_cidr
  public_subnets            = var.public_subnets
  app_private_subnets       = var.app_private_subnets
  data_private_subnets      = var.data_private_subnets
  enable_nat_gateway        = var.enable_nat_gateway
  task_execution_role_arn   = var.task_execution_role_arn
  task_role_arn             = var.task_role_arn
  ec2_instance_profile_name = var.ec2_instance_profile_name

  db_engine_version    = var.db_engine_version
  db_instance_class    = var.db_instance_class
  db_allocated_storage = var.db_allocated_storage
  db_multi_az          = var.db_multi_az
  db_username          = var.db_username
  db_password          = var.db_password

  microservices        = var.microservices
  ecs_task_cpu         = var.ecs_task_cpu
  ecs_task_memory      = var.ecs_task_memory
  ecs_desired_count    = var.ecs_desired_count
  ecs_min_capacity     = var.ecs_min_capacity
  ecs_max_capacity     = var.ecs_max_capacity
  ecs_cpu_target_value = var.ecs_cpu_target_value
  image_tags           = var.image_tags

  data_instance_type       = var.data_instance_type
  git_repo_url             = var.git_repo_url
  git_branch               = var.git_branch
  ec2_build_initial_images = var.ec2_build_initial_images
  enable_gitops_pull_agent = var.enable_gitops_pull_agent
  ec2_key_name             = var.ec2_key_name

  jwt_secret_key     = var.jwt_secret_key
  internal_api_token = var.internal_api_token
  smtp_host          = var.smtp_host
  smtp_port          = var.smtp_port
  smtp_user          = var.smtp_user
  smtp_pass          = var.smtp_pass
  smtp_from_email    = var.smtp_from_email
  groq_api_key       = var.groq_api_key
  groq_model         = var.groq_model
  groq_fast_model    = var.groq_fast_model
  extra_cors_origins = var.extra_cors_origins
}

# =============================================================================
# EXTENSIÓN MULTI-CLOUD (Opcional: Descomentar junto con versions.tf y providers.tf)
# Permite desplegar un servicio (ej. Frontend, Analytics o Microservicio IA)
# en Google Cloud Platform o Microsoft Azure conectado al ALB de AWS.
# También se pueden ejecutar de forma 100% independiente desde infra/multicloud/
# =============================================================================
# module "gcp_extension" {
#   source          = "./modules/gcp"
#   project_id      = var.gcp_project_id
#   region          = var.gcp_region
#   project_name    = var.project_name
#   environment     = var.environment
#   aws_api_url     = module.aws_core.alb_url
#   container_image = "us-docker.pkg.dev/cloudrun/container/hello"
# }
#
# module "azure_extension" {
#   source          = "./modules/azure"
#   location        = var.azure_location
#   project_name    = var.project_name
#   environment     = var.environment
#   aws_api_url     = module.aws_core.alb_url
#   container_image = "mcr.microsoft.com/azuredocs/containerapps-helloworld:latest"
# }
