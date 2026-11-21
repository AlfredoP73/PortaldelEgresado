output "gcp_service_url" {
  description = "URL pública HTTPS del servicio desplegado en Google Cloud Run."
  value       = google_cloud_run_v2_service.app.uri
}

output "gcp_artifact_registry_url" {
  description = "URL del repositorio Docker en GCP Artifact Registry."
  value       = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.main.repository_id}"
}
