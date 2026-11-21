# =============================================================================
# Buckets Amazon S3 (Frontend Static Website + CVs + Avatares + Entregables)
# Nota AWS Academy Learner Lab:
# La SCP del laboratorio bloquea explicitamente 's3:GetBucketObjectLockConfiguration',
# llamada que el recurso aws_s3_bucket de provider v5 ejecuta en cada read/apply.
# Por ello creamos/eliminamos los buckets con terraform_data (AWS CLI idempotente)
# y gestionamos Website, Public Access Block y Bucket Policy con recursos nativos.
# =============================================================================

locals {
  account_id = data.aws_caller_identity.current.account_id

  bucket_front_name   = "${var.project_name}-front-${local.account_id}"
  bucket_cvs_name     = "${var.project_name}-cvs-${local.account_id}"
  bucket_avatars_name = "${var.project_name}-avatars-${local.account_id}"
  bucket_deliver_name = "${var.project_name}-deliverables-${local.account_id}"

  app_buckets = {
    cvs          = local.bucket_cvs_name
    avatars      = local.bucket_avatars_name
    deliverables = local.bucket_deliver_name
  }
}

# --- Bucket Público del Frontend Web (React SPA) ---
resource "terraform_data" "frontend_bucket" {
  input = {
    bucket = local.bucket_front_name
    region = var.aws_region
  }

  provisioner "local-exec" {
    interpreter = ["python", "-c"]
    command     = <<-EOT
      import subprocess, sys
      b, r = "${self.input.bucket}", "${self.input.region}"
      if subprocess.run(["aws", "s3api", "head-bucket", "--bucket", b], capture_output=True).returncode != 0:
          args = ["aws", "s3api", "create-bucket", "--bucket", b, "--region", r]
          if r != "us-east-1":
              args += ["--create-bucket-configuration", f"LocationConstraint={r}"]
          res = subprocess.run(args, capture_output=True, text=True)
          if res.returncode != 0:
              sys.exit(res.stderr or res.stdout)
    EOT
  }

  provisioner "local-exec" {
    when        = destroy
    interpreter = ["python", "-c"]
    command     = <<-EOT
      import subprocess
      subprocess.run(["aws", "s3", "rb", "s3://${self.input.bucket}", "--force", "--region", "${self.input.region}"], check=False)
    EOT
  }
}

resource "aws_s3_bucket_public_access_block" "frontend" {
  bucket = terraform_data.frontend_bucket.output.bucket

  block_public_acls       = false
  ignore_public_acls      = false
  block_public_policy     = false
  restrict_public_buckets = false
}

resource "aws_s3_bucket_website_configuration" "frontend" {
  bucket = terraform_data.frontend_bucket.output.bucket

  index_document {
    suffix = "index.html"
  }

  error_document {
    key = "index.html"
  }
}

resource "aws_s3_bucket_policy" "frontend_public_read" {
  bucket = terraform_data.frontend_bucket.output.bucket

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "PublicReadForWebsite"
        Effect    = "Allow"
        Principal = "*"
        Action    = "s3:GetObject"
        Resource  = "arn:aws:s3:::${terraform_data.frontend_bucket.output.bucket}/*"
      }
    ]
  })

  depends_on = [aws_s3_bucket_public_access_block.frontend]
}

# --- Buckets Privados de Archivos de Aplicación ---
resource "terraform_data" "app_storage" {
  for_each = local.app_buckets

  input = {
    bucket = each.value
    region = var.aws_region
  }

  provisioner "local-exec" {
    interpreter = ["python", "-c"]
    command     = <<-EOT
      import subprocess, sys
      b, r = "${self.input.bucket}", "${self.input.region}"
      if subprocess.run(["aws", "s3api", "head-bucket", "--bucket", b], capture_output=True).returncode != 0:
          args = ["aws", "s3api", "create-bucket", "--bucket", b, "--region", r]
          if r != "us-east-1":
              args += ["--create-bucket-configuration", f"LocationConstraint={r}"]
          res = subprocess.run(args, capture_output=True, text=True)
          if res.returncode != 0:
              sys.exit(res.stderr or res.stdout)
    EOT
  }

  provisioner "local-exec" {
    when        = destroy
    interpreter = ["python", "-c"]
    command     = <<-EOT
      import subprocess
      subprocess.run(["aws", "s3", "rb", "s3://${self.input.bucket}", "--force", "--region", "${self.input.region}"], check=False)
    EOT
  }
}

resource "aws_s3_bucket_public_access_block" "app_storage" {
  for_each = terraform_data.app_storage

  bucket                  = each.value.output.bucket
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true
}
