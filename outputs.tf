output "service_url" {
  description = "The URL of the deployed Cloud Run service"
  value       = google_cloud_run_v2_service.mcp_service.uri
}

output "mcp_endpoint" {
  description = "The MCP server endpoint URL"
  value       = google_cloud_run_v2_service.mcp_service.uri
}

output "service_account_email" {
  description = "Email of the service account used by the MCP service"
  value       = google_service_account.mcp_service_account.email
}

output "artifact_registry_repo" {
  description = "The Artifact Registry repository URL"
  value       = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.mcp_repo.repository_id}"
}

output "bigquery_datasets" {
  description = "List of BigQuery datasets accessible by the MCP server"
  value       = var.bigquery_datasets
}

output "project_id" {
  description = "The GCP project ID where resources were created"
  value       = var.project_id
}

output "region" {
  description = "The GCP region where resources were created"
  value       = var.region
}

output "sample_dataset_created" {
  description = "Whether the sample dataset was created"
  value       = var.create_sample_data
}

output "sample_table_reference" {
  description = "Reference to the sample cars table (if created)"
  value       = var.create_sample_data ? "${var.project_id}.public.cars" : null
}