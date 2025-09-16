variable "project_id" {
  description = "The GCP project ID where resources will be created"
  type        = string
}

variable "project_name" {
  description = "A short name for the project used in resource naming"
  type        = string
  default     = "mcp-bigquery"
}

variable "region" {
  description = "The GCP region where resources will be created"
  type        = string
  default     = "us-central1"
}

variable "bigquery_location" {
  description = "The BigQuery location/region for datasets and jobs"
  type        = string
  default     = "US"
}

variable "bigquery_datasets" {
  description = "List of BigQuery dataset IDs to grant access to"
  type        = list(string)
  default     = ["public"]
}

variable "github_repo_owner" {
  description = "GitHub repository owner (for Cloud Build trigger)"
  type        = string
  default     = ""
}

variable "github_repo_name" {
  description = "GitHub repository name (for Cloud Build trigger)"
  type        = string
  default     = ""
}

variable "github_branch" {
  description = "GitHub branch to trigger builds from"
  type        = string
  default     = "main"
}

variable "allow_public_access" {
  description = "Whether to allow public access to the MCP service"
  type        = bool
  default     = false
}

variable "create_sample_data" {
  description = "Whether to create sample BigQuery dataset and table"
  type        = bool
  default     = true
}

variable "min_instances" {
  description = "Minimum number of Cloud Run instances"
  type        = number
  default     = 0
}

variable "max_instances" {
  description = "Maximum number of Cloud Run instances"
  type        = number
  default     = 10
}

variable "cpu_limit" {
  description = "CPU limit for Cloud Run containers"
  type        = string
  default     = "1"
}

variable "memory_limit" {
  description = "Memory limit for Cloud Run containers"
  type        = string
  default     = "512Mi"
}

variable "mcp_api_key" {
  description = "API key for MCP server authentication (leave empty to disable auth)"
  type        = string
  default     = ""
  sensitive   = true
}