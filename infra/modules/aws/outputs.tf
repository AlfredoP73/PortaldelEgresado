output "aws_account_id" {
  value = data.aws_caller_identity.current.account_id
}

output "vpc_id" {
  value = aws_vpc.main.id
}

output "alb_dns_name" {
  value = aws_lb.api.dns_name
}

output "alb_url" {
  value = "http://${aws_lb.api.dns_name}"
}

output "frontend_bucket_name" {
  value = terraform_data.frontend_bucket.output.bucket
}

output "frontend_website_url" {
  value = "http://${aws_s3_bucket_website_configuration.frontend.website_endpoint}"
}

output "s3_buckets" {
  value = {
    frontend     = terraform_data.frontend_bucket.output.bucket
    cvs          = local.bucket_cvs_name
    avatars      = local.bucket_avatars_name
    deliverables = local.bucket_deliver_name
  }
}

output "ecs_cluster_name" {
  value = aws_ecs_cluster.main.name
}

output "ecs_service_names" {
  value = { for k, v in aws_ecs_service.services : k => v.name }
}

output "ecr_repository_urls" {
  value = { for k, v in aws_ecr_repository.services : k => v.repository_url }
}

output "rds_endpoint" {
  value = aws_db_instance.main.address
}

output "portal_data_instance_id" {
  value = aws_instance.portal_data.id
}

output "portal_data_private_ip" {
  value = aws_instance.portal_data.private_ip
}
