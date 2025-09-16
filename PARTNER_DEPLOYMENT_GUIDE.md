# BigQuery MCP Server - Partner Deployment Guide

## Overview

This document provides comprehensive instructions for deploying a BigQuery Model Context Protocol (MCP) server to your Google Cloud Platform environment. The MCP server provides secure, authenticated access to BigQuery data through standardized tools that can be used by AI systems like Claude.

## What is the BigQuery MCP Server?

The BigQuery MCP Server is a containerized application that:

- **Exposes BigQuery data** through a standardized Model Context Protocol (MCP) interface
- **Runs on Google Cloud Run** for serverless, scalable deployment
- **Provides secure authentication** using API keys and Google Cloud service accounts
- **Offers four main capabilities**:
  1. `bigquery_query` - Execute SQL queries against BigQuery datasets
  2. `list_datasets` - Browse available datasets in your project
  3. `list_tables` - Explore tables within specific datasets
  4. `describe_table` - Get schema and metadata for tables

## Architecture

```
┌─────────────────┐    ┌──────────────────┐    ┌─────────────────┐
│   MCP Client    │────│   Cloud Run      │────│   BigQuery      │
│  (Claude, etc.) │    │  (MCP Server)    │    │   (Your Data)   │
└─────────────────┘    └──────────────────┘    └─────────────────┘
                              │
                       ┌──────────────────┐
                       │ Service Account  │
                       │ (Authentication) │
                       └──────────────────┘
```

## Prerequisites & Requirements

### Required Software
- **Google Cloud CLI (`gcloud`)** - Version 400.0.0+
- **Terraform** - Version 1.0+
- **Docker** - Version 20.0+

### Google Cloud Requirements
- A GCP project with **billing enabled**
- **Project Owner or Editor** permissions for initial setup
- Access to the following APIs (will be enabled automatically):
  - Cloud Run API
  - BigQuery API
  - Artifact Registry API
  - Cloud Build API
  - Identity and Access Management (IAM) API

### Deployment Permissions (For Person Running Terraform)

If you cannot grant Owner/Editor permissions, the deploying user needs these specific permissions:

**Project-level permissions:**
- `resourcemanager.projects.get`
- `serviceusage.services.enable`
- `serviceusage.services.list`

**Service Account permissions:**
- `iam.serviceAccounts.create`
- `iam.serviceAccounts.get`
- `iam.serviceAccounts.list`
- `resourcemanager.projects.setIamPolicy` (to grant BigQuery permissions to service account)

**Cloud Run permissions:**
- `run.services.create`
- `run.services.update`
- `run.services.get`
- `run.services.list`
- `run.services.setIamPolicy`

**Artifact Registry permissions:**
- `artifactregistry.repositories.create`
- `artifactregistry.repositories.get`
- `artifactregistry.repositories.list`

**BigQuery permissions:**
- `bigquery.datasets.get`
- `bigquery.datasets.list`
- `bigquery.datasets.setIamPolicy` (to grant dataset access to service account)

### Runtime Permissions (What the App Gets)

The MCP server runs with a dedicated service account that receives **minimal permissions only**:

**BigQuery permissions granted to service account:**
- `roles/bigquery.dataViewer` - Read-only access to BigQuery data
- `roles/bigquery.jobUser` - Ability to run BigQuery queries  
- Dataset-specific `roles/bigquery.dataViewer` on specified datasets only

**What the app CANNOT do:**
- Modify or delete any data
- Create/drop tables or datasets
- Access datasets not explicitly granted
- Manage IAM or billing
- Access other GCP services

## Google Cloud Resources Created

The deployment will create the following resources in your GCP project:

### Core Infrastructure
1. **Cloud Run Service** (`{project_name}-mcp-service`)
   - Serverless container hosting the MCP server
   - Configured for auto-scaling (0-10 instances by default)
   - Uses 1 CPU and 512Mi memory per instance

2. **Service Account** (`{project_name}-mcp-sa`)
   - Dedicated identity for the MCP server
   - Granted minimal BigQuery permissions only

3. **Artifact Registry Repository** (`{project_name}-mcp`)
   - Stores container images for the MCP server
   - Region-specific Docker repository

### API Services Enabled
- Cloud Run API
- BigQuery API  
- Artifact Registry API
- Cloud Build API
- Identity and Access Management API

### IAM Permissions Granted
The service account receives these minimal permissions:
- `roles/bigquery.dataViewer` - Read access to BigQuery data
- `roles/bigquery.jobUser` - Ability to run BigQuery jobs
- Dataset-specific viewer permissions for specified datasets

## Security Model

### Authentication Layers
1. **API Key Authentication** - Protects the MCP endpoint
2. **Google Cloud IAM** - Controls BigQuery data access
3. **Network Security** - Cloud Run service can be private or public

### Data Access Control
- Service account has **read-only** access to BigQuery
- Access limited to **specified datasets only**
- No ability to modify or delete data
- All queries are logged and auditable

### Best Practices Implemented
- Non-root container execution
- Minimal service account permissions
- API key-based endpoint authentication
- Secure credential handling (no secrets in code)

## Deployment Steps

### Step 1: Prepare Your Environment

1. **Install required tools:**
   ```bash
   # Install Google Cloud CLI
   # Follow instructions at: https://cloud.google.com/sdk/docs/install
   
   # Install Terraform
   # Follow instructions at: https://learn.hashicorp.com/tutorials/terraform/install-cli
   
   # Install Docker
   # Follow instructions at: https://docs.docker.com/get-docker/
   ```

2. **Authenticate with Google Cloud:**
   ```bash
   gcloud auth login
   gcloud config set project YOUR_PROJECT_ID
   gcloud auth application-default login
   ```

### Step 2: Configure Deployment

1. **Clone/obtain the deployment files**
2. **Create `terraform.tfvars` file:**
   ```hcl
   project_id = "your-gcp-project-id"
   project_name = "mcp-bigquery"
   region = "us-central1"
   bigquery_location = "US"
   bigquery_datasets = ["public", "analytics", "warehouse"]  # Datasets to grant access to
   allow_public_access = false  # Set to true only for testing
   create_sample_data = false   # Set to true to create sample data
   mcp_api_key = "mcp_your-secure-api-key-here"  # Generate secure key
   ```

3. **Generate a secure API key:**
   ```bash
   python3 -c "import secrets; print('mcp_' + secrets.token_urlsafe(32))"
   ```

### Step 3: Automated Deployment

**Option A: One-command deployment**
```bash
./deploy.sh
```

**Option B: Step-by-step deployment**
```bash
./deploy.sh deps      # Check dependencies
./deploy.sh auth      # Set up authentication  
./deploy.sh infra     # Deploy infrastructure
./deploy.sh container # Build and deploy container
./deploy.sh test      # Test deployment
```

### Step 4: Manual Deployment (Alternative)

```bash
# 1. Deploy infrastructure
terraform init
terraform plan
terraform apply

# 2. Build and deploy container
REPO_URL=$(terraform output -raw artifact_registry_repo)
docker build -t $REPO_URL/mcp-bigquery:latest .
docker push $REPO_URL/mcp-bigquery:latest

# 3. Update Cloud Run service
gcloud run services update mcp-bigquery-mcp-service \
  --image=$REPO_URL/mcp-bigquery:latest \
  --region=us-central1
```

## Configuration Options

### Core Settings
| Variable | Description | Default | Required |
|----------|-------------|---------|----------|
| `project_id` | Your GCP project ID | - | ✅ |
| `project_name` | Short name for resources | `mcp-bigquery` | ❌ |
| `region` | GCP region for deployment | `us-central1` | ❌ |
| `bigquery_location` | BigQuery data location | `US` | ❌ |
| `bigquery_datasets` | Datasets to grant access to | `["public"]` | ✅ |
| `mcp_api_key` | API key for authentication | `""` (disabled) | ⚠️ Recommended |

### Security Settings
| Variable | Description | Default | Recommendation |
|----------|-------------|---------|----------------|
| `allow_public_access` | Allow public internet access | `false` | Keep `false` for production |
| `mcp_api_key` | Authentication key | `""` | Always set for production |

### Performance Settings
| Variable | Description | Default | Notes |
|----------|-------------|---------|-------|
| `min_instances` | Minimum running instances | `0` | Set to 1+ for low latency |
| `max_instances` | Maximum instances | `10` | Adjust based on usage |
| `cpu_limit` | CPU per container | `"1"` | 1 CPU should handle most workloads |
| `memory_limit` | Memory per container | `"512Mi"` | Increase for large queries |

## Post-Deployment Verification

### 1. Check Deployment Status
```bash
# View Terraform outputs
terraform output

# Check Cloud Run service
gcloud run services list --region=us-central1

# Test health endpoint
curl "$(terraform output -raw service_url)/health"
```

### 2. Test MCP Functionality
```bash
# Test with API key
SERVICE_URL=$(terraform output -raw service_url)
curl -X POST "$SERVICE_URL/mcp" \
  -H "Authorization: Bearer YOUR_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"method": "tools/list"}'
```

### 3. Verify BigQuery Access
The server should have access only to the datasets specified in `bigquery_datasets`.

## Usage Examples

### Connect to Claude Desktop

Add to your Claude Desktop configuration:

```json
{
  "mcpServers": {
    "bigquery": {
      "command": "npx",
      "args": [
        "-y", "mcp-remote",
        "https://your-service-url/mcp",
        "--header", "Authorization: Bearer YOUR_API_KEY"
      ]
    }
  }
}
```

### Available MCP Tools

1. **Query BigQuery:**
   ```json
   {
     "method": "tools/call",
     "params": {
       "name": "bigquery_query",
       "arguments": {
         "sql": "SELECT * FROM `project.dataset.table` LIMIT 10"
       }
     }
   }
   ```

2. **List datasets:**
   ```json
   {
     "method": "tools/call",
     "params": {
       "name": "list_datasets"
     }
   }
   ```

3. **Describe table:**
   ```json
   {
     "method": "tools/call",
     "params": {
       "name": "describe_table",
       "arguments": {
         "dataset_id": "public",
         "table_id": "customers"
       }
     }
   }
   ```

## Monitoring & Maintenance

### View Logs
```bash
# Cloud Run logs
gcloud run services logs read mcp-bigquery-mcp-service --region=us-central1

# Real-time logs
gcloud run services logs tail mcp-bigquery-mcp-service --region=us-central1
```

### Monitor Usage
- **Cloud Run metrics** in Google Cloud Console
- **BigQuery job history** for query monitoring
- **Cloud Logging** for application logs

### Updates
To update the container:
```bash
# Build new image
docker build -t $REPO_URL/mcp-bigquery:latest .
docker push $REPO_URL/mcp-bigquery:latest

# Deploy automatically picks up latest image
# Or manually trigger update:
gcloud run services update mcp-bigquery-mcp-service \
  --image=$REPO_URL/mcp-bigquery:latest \
  --region=us-central1
```

## Troubleshooting

### Common Issues

**Authentication Errors:**
```bash
# Re-authenticate
gcloud auth application-default login
```

**Permission Denied:**
- Verify you have Owner/Editor permissions
- Check service account has correct BigQuery roles
- Ensure datasets exist and are in the correct project

**Container Build Failures:**
- Ensure Docker is running
- Check Artifact Registry permissions
- Verify region configuration

**MCP Connection Issues:**
- Verify API key is correct
- Check Cloud Run service is running
- Test health endpoint: `curl SERVICE_URL/health`

### Getting Help

1. **Check logs:**
   ```bash
   gcloud run services logs read mcp-bigquery-mcp-service --region=us-central1
   ```

2. **Verify configuration:**
   ```bash
   terraform output
   ```

3. **Test locally:**
   ```bash
   python server_bigquery_mcp.py
   curl http://localhost:8000/health
   ```

## Cost Considerations

### Estimated Monthly Costs (USD)
- **Cloud Run:** $0-50/month (depending on usage)
- **BigQuery:** Pay per query (existing pricing)
- **Artifact Registry:** ~$0.10/month for image storage
- **Total estimated:** $5-60/month for typical usage

### Cost Optimization Tips
- Set `min_instances = 0` for auto-scaling
- Use appropriate `cpu_limit` and `memory_limit`
- Consider BigQuery slot reservations for predictable workloads
- Enable BigQuery query caching

## Cleanup

To remove all resources:
```bash
terraform destroy
```

This removes:
- Cloud Run service
- Service account and IAM bindings
- Artifact Registry repository
- All associated resources

**Note:** BigQuery datasets are preserved unless explicitly created by Terraform.

## Security Recommendations

1. **Never disable API key authentication** in production
2. **Use strong API keys** (32+ character random strings)
3. **Limit BigQuery dataset access** to only required datasets
4. **Keep Cloud Run service private** (`allow_public_access = false`)
5. **Monitor access logs** regularly
6. **Rotate API keys** periodically
7. **Use least-privilege IAM** roles

## Support

For deployment issues:
1. Check this documentation
2. Review Terraform and Cloud Run logs
3. Verify prerequisites and permissions
4. Test components individually (auth, infrastructure, container)

The deployment creates a production-ready, secure BigQuery MCP server suitable for enterprise use.