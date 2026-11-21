# =============================================================================
# Instancia EC2 Privada Auxiliar — portal_data
# (RabbitMQ + Loki + Grafana vía SSM + DB Init + Agente GitOps Pull para ECS)
# =============================================================================

data "aws_ssm_parameter" "al2023_ami" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-6.1-x86_64"
}

resource "aws_instance" "portal_data" {
  ami                    = data.aws_ssm_parameter.al2023_ami.value
  instance_type          = var.data_instance_type
  subnet_id              = aws_subnet.data_private[0].id
  vpc_security_group_ids = [aws_security_group.data_ec2.id]
  iam_instance_profile   = var.ec2_instance_profile_name != "" ? var.ec2_instance_profile_name : null
  key_name               = var.ec2_key_name != "" ? var.ec2_key_name : null

  associate_public_ip_address = false

  root_block_device {
    volume_size = 30
    volume_type = "gp3"
    encrypted   = true
  }

  user_data = templatefile("${path.module}/templates/portal_data_user_data.sh.tftpl", {
    aws_region               = var.aws_region
    project_name             = var.project_name
    git_repo_url             = var.git_repo_url
    git_branch               = var.git_branch
    build_initial_images     = var.ec2_build_initial_images ? "true" : "false"
    enable_gitops_pull_agent = var.enable_gitops_pull_agent ? "true" : "false"
    rds_host                 = aws_db_instance.main.address
    db_username              = var.db_username
    db_password              = var.db_password
  })

  tags = {
    Name = "${var.project_name}_data"
    Role = "data-observability-gitops"
  }

  depends_on = [
    aws_nat_gateway.main,
    aws_db_instance.main,
    aws_ecr_repository.services
  ]
}
