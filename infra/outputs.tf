# =============================================================================
# Salidas Principales y Contrato Multi-Cloud
# =============================================================================

output "aws_region" {
  description = "Región de AWS donde se desplegó la infraestructura."
  value       = var.aws_region
}

output "aws_account_id" {
  description = "ID de la cuenta AWS."
  value       = module.aws_core.aws_account_id
}

output "vpc_id" {
  description = "ID de la VPC creada."
  value       = module.aws_core.vpc_id
}

output "alb_dns_name" {
  description = "DNS público del Application Load Balancer (puerta de entrada API)."
  value       = module.aws_core.alb_dns_name
}

output "alb_url" {
  description = "URL HTTP completa del Application Load Balancer."
  value       = module.aws_core.alb_url
}

output "frontend_bucket_name" {
  description = "Nombre del bucket S3 del Frontend Web."
  value       = module.aws_core.frontend_bucket_name
}

output "frontend_website_url" {
  description = "URL pública del sitio estático en S3."
  value       = module.aws_core.frontend_website_url
}

output "ecs_cluster_name" {
  description = "Nombre del clúster Amazon ECS Fargate."
  value       = module.aws_core.ecs_cluster_name
}

output "ecs_service_names" {
  description = "Mapa de nombres de servicios ECS por microservicio."
  value       = module.aws_core.ecs_service_names
}

output "ecr_repository_urls" {
  description = "Mapa de URLs de repositorios Amazon ECR por microservicio."
  value       = module.aws_core.ecr_repository_urls
}

output "rds_endpoint" {
  description = "Endpoint privado de Amazon RDS PostgreSQL."
  value       = module.aws_core.rds_endpoint
}

output "portal_data_instance_id" {
  description = "ID de la instancia EC2 privada portal_data (RabbitMQ, Loki, Grafana, GitOps Pull Agent)."
  value       = module.aws_core.portal_data_instance_id
}

output "portal_data_private_ip" {
  description = "IP privada de la instancia portal_data."
  value       = module.aws_core.portal_data_private_ip
}

output "ssm_grafana_tunnel_command" {
  description = "Comando AWS CLI para abrir túnel cifrado SSM hacia Grafana (sin IP pública)."
  value       = "aws ssm start-session --target ${module.aws_core.portal_data_instance_id} --document-name AWS-StartPortForwardingSession --parameters \"portNumber=[3000],localPortNumber=[3000]\""
}

# Contrato unificado para consumir desde otros stacks Multi-Cloud (GCP / Azure)
output "multicloud_contract" {
  description = "Contrato de endpoints e identificadores para conectar servicios desplegados en GCP o Azure contra el core en AWS."
  value = {
    primary_cloud    = "aws"
    aws_region       = var.aws_region
    api_base_url     = module.aws_core.alb_url
    frontend_s3_url  = module.aws_core.frontend_website_url
    ecs_cluster_name = module.aws_core.ecs_cluster_name
    s3_buckets       = module.aws_core.s3_buckets
    ecr_repositories = module.aws_core.ecr_repository_urls
  }
}
