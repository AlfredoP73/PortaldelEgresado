# =============================================================================
# Módulo Multi-Cloud — Google Cloud Platform (Artifact Registry + Cloud Run v2)
# Ideal para desplegar el Frontend, un microservicio desacoplado o servicio IA
# conectado al núcleo de microservicios y RDS en AWS.
# =============================================================================

resource "google_artifact_registry_repository" "main" {
  location      = var.region
  repository_id = "${var.project_name}-${var.environment}-repo"
  description   = "Registro Docker Multi-Cloud en GCP para ${var.project_name}"
  format        = "DOCKER"
}

resource "google_cloud_run_v2_service" "app" {
  name     = "${var.project_name}-${var.service_name}-${var.environment}"
  location = var.region
  ingress  = "INGRESS_TRAFFIC_ALL"

  template {
    scaling {
      min_instance_count = 0
      max_instance_count = 3
    }

    containers {
      image = var.container_image

      ports {
        container_port = var.container_port
      }

      env {
        name  = "AWS_API_BASE_URL"
        value = var.aws_api_url
      }

      env {
        name  = "AUTH_URL"
        value = var.aws_api_url
      }

      env {
        name  = "COMPANIES_URL"
        value = var.aws_api_url
      }

      env {
        name  = "GRADUATES_URL"
        value = var.aws_api_url
      }

      env {
        name  = "CLOUD_PROVIDER"
        value = "gcp-cloud-run"
      }

      dynamic "env" {
        for_each = var.extra_env
        content {
          name  = env.key
          value = env.value
        }
      }
    }
  }
}

resource "google_cloud_run_v2_service_iam_member" "public_invoker" {
  project  = var.project_id
  location = google_cloud_run_v2_service.app.location
  name     = google_cloud_run_v2_service.app.name
  role     = "roles/run.invoker"
  member   = "allUsers"
}
