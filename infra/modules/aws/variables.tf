variable "project_name" { type = string }
variable "environment" { type = string }
variable "aws_region" { type = string }
variable "azs" { type = list(string) }

variable "vpc_cidr" { type = string }
variable "public_subnets" { type = list(string) }
variable "app_private_subnets" { type = list(string) }
variable "data_private_subnets" { type = list(string) }
variable "enable_nat_gateway" { type = bool }

variable "task_execution_role_arn" { type = string }
variable "task_role_arn" { type = string }
variable "ec2_instance_profile_name" { type = string }

variable "db_engine_version" { type = string }
variable "db_instance_class" { type = string }
variable "db_allocated_storage" { type = number }
variable "db_multi_az" { type = bool }
variable "db_username" { type = string }
variable "db_password" {
  type      = string
  sensitive = true
}

variable "microservices" { type = list(string) }
variable "ecs_task_cpu" { type = number }
variable "ecs_task_memory" { type = number }
variable "ecs_desired_count" { type = number }
variable "ecs_min_capacity" { type = number }
variable "ecs_max_capacity" { type = number }
variable "ecs_cpu_target_value" { type = number }
variable "image_tags" { type = map(string) }

variable "data_instance_type" { type = string }
variable "git_repo_url" { type = string }
variable "git_branch" { type = string }
variable "ec2_build_initial_images" { type = bool }
variable "enable_gitops_pull_agent" { type = bool }
variable "ec2_key_name" { type = string }

variable "jwt_secret_key" {
  type      = string
  sensitive = true
}
variable "internal_api_token" {
  type      = string
  sensitive = true
}
variable "smtp_host" { type = string }
variable "smtp_port" { type = string }
variable "smtp_user" { type = string }
variable "smtp_pass" {
  type      = string
  sensitive = true
}
variable "smtp_from_email" { type = string }
variable "groq_api_key" {
  type      = string
  sensitive = true
}
variable "groq_model" { type = string }
variable "groq_fast_model" { type = string }
variable "extra_cors_origins" { type = list(string) }
