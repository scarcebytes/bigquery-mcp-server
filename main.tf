terraform {
  required_version = ">= 1.0"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
    google-beta = {
      source  = "hashicorp/google-beta"
      version = "~> 5.0"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

provider "google-beta" {
  project = var.project_id
  region  = var.region
}

# Enable required APIs
resource "google_project_service" "apis" {
  for_each = toset([
    "cloudbuild.googleapis.com",
    "run.googleapis.com",
    "bigquery.googleapis.com",
    "iam.googleapis.com",
    "artifactregistry.googleapis.com"
  ])
  
  service = each.value
  project = var.project_id
  
  disable_dependent_services = false
  disable_on_destroy        = false
}

# Create Artifact Registry repository for container images
resource "google_artifact_registry_repository" "mcp_repo" {
  location      = var.region
  repository_id = "${var.project_name}-mcp"
  description   = "Repository for MCP BigQuery server container images"
  format        = "DOCKER"

  depends_on = [google_project_service.apis]
}

# Service Account for Cloud Run service
resource "google_service_account" "mcp_service_account" {
  account_id   = "${var.project_name}-mcp-sa"
  display_name = "MCP BigQuery Server Service Account"
  description  = "Service account for the MCP BigQuery server running on Cloud Run"

  depends_on = [google_project_service.apis]
}

# IAM bindings for the service account
resource "google_project_iam_member" "bigquery_data_viewer" {
  project = var.project_id
  role    = "roles/bigquery.dataViewer"
  member  = "serviceAccount:${google_service_account.mcp_service_account.email}"
}

resource "google_project_iam_member" "bigquery_job_user" {
  project = var.project_id
  role    = "roles/bigquery.jobUser"
  member  = "serviceAccount:${google_service_account.mcp_service_account.email}"
}

# Additional BigQuery permissions for specific datasets if needed
resource "google_bigquery_dataset_iam_member" "dataset_viewer" {
  count = length(var.bigquery_datasets)
  
  dataset_id = var.bigquery_datasets[count.index]
  role       = "roles/bigquery.dataViewer"
  member     = "serviceAccount:${google_service_account.mcp_service_account.email}"
  project    = var.project_id
}

# Note: Cloud Build trigger removed to avoid GitHub dependency
# Container will be built and pushed manually

# Cloud Run service
resource "google_cloud_run_v2_service" "mcp_service" {
  name     = "${var.project_name}-mcp-service"
  location = var.region
  
  template {
    service_account = google_service_account.mcp_service_account.email
    
    scaling {
      min_instance_count = var.min_instances
      max_instance_count = var.max_instances
    }
    
    containers {
      image = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.mcp_repo.repository_id}/mcp-bigquery:latest"
      
      ports {
        container_port = 8000
      }
      
      env {
        name  = "BIGQUERY_PROJECT"
        value = var.project_id
      }
      
      env {
        name  = "BIGQUERY_LOCATION"
        value = var.bigquery_location
      }
      
      env {
        name  = "MCP_API_KEY"
        value = var.mcp_api_key
      }
      
      
      resources {
        limits = {
          cpu    = var.cpu_limit
          memory = var.memory_limit
        }
        
        cpu_idle = true
      }
      
    }
  }
  
  traffic {
    percent = 100
    type    = "TRAFFIC_TARGET_ALLOCATION_TYPE_LATEST"
  }

  depends_on = [
    google_project_service.apis,
    google_service_account.mcp_service_account,
    google_artifact_registry_repository.mcp_repo
  ]
}

# IAM policy for Cloud Run service (allow public access or restrict as needed)
resource "google_cloud_run_v2_service_iam_member" "invoker" {
  name     = google_cloud_run_v2_service.mcp_service.name
  location = google_cloud_run_v2_service.mcp_service.location
  role     = "roles/run.invoker"
  member   = var.allow_public_access ? "allUsers" : "serviceAccount:${google_service_account.mcp_service_account.email}"
}

# Note: Sample dataset and table creation disabled since they already exist
# The existing public.cars dataset will be used