#!/bin/bash

# MCP BigQuery Server Deployment Script
# This script deploys the MCP BigQuery server to GCP using Terraform

set -e  # Exit on any error

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Function to print colored output
print_status() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Check if required tools are installed
check_dependencies() {
    print_status "Checking dependencies..."
    
    if ! command -v terraform &> /dev/null; then
        print_error "Terraform is not installed. Please install it first."
        exit 1
    fi
    
    if ! command -v gcloud &> /dev/null; then
        print_error "Google Cloud CLI is not installed. Please install it first."
        exit 1
    fi
    
    if ! command -v docker &> /dev/null; then
        print_error "Docker is not installed. Please install it first."
        exit 1
    fi
    
    print_status "All dependencies are installed."
}

# Get project ID from user or environment
get_project_id() {
    if [ -z "$PROJECT_ID" ]; then
        read -p "Enter your GCP Project ID: " PROJECT_ID
        if [ -z "$PROJECT_ID" ]; then
            print_error "Project ID is required."
            exit 1
        fi
    fi
    export PROJECT_ID
    print_status "Using project: $PROJECT_ID"
}

# Set up authentication
setup_auth() {
    print_status "Setting up authentication..."
    
    # Check if user is already authenticated
    if ! gcloud auth list --filter=status:ACTIVE --format="value(account)" | grep -q .; then
        print_warning "No active authentication found. Please authenticate:"
        gcloud auth login
    fi
    
    # Set project
    gcloud config set project "$PROJECT_ID"
    
    # Set up application default credentials
    print_status "Setting up application default credentials..."
    gcloud auth application-default login
}

# Build and push container image
build_and_push_image() {
    print_status "Building and pushing container image..."
    
    # Get the current region
    REGION=$(gcloud config get-value compute/region 2>/dev/null || echo "us-central1")
    
    # Configure Docker for Artifact Registry
    gcloud auth configure-docker "${REGION}-docker.pkg.dev" --quiet
    
    # Build the image locally first to test
    print_status "Building image locally..."
    docker build -t mcp-bigquery:local .
    
    print_status "Container image built successfully."
}

# Initialize and apply Terraform
deploy_infrastructure() {
    print_status "Deploying infrastructure with Terraform..."
    
    # Initialize Terraform
    terraform init
    
    # Create terraform.tfvars if it doesn't exist
    if [ ! -f terraform.tfvars ]; then
        print_status "Creating terraform.tfvars file..."
        cat > terraform.tfvars <<EOF
project_id = "$PROJECT_ID"
project_name = "mcp-bigquery"
region = "us-central1"
bigquery_location = "US"
bigquery_datasets = ["public"]
allow_public_access = false
create_sample_data = true
min_instances = 0
max_instances = 10
cpu_limit = "1"
memory_limit = "512Mi"
EOF
        print_warning "terraform.tfvars created with default values. You may want to edit it before deployment."
    fi
    
    # Plan deployment
    print_status "Planning Terraform deployment..."
    terraform plan
    
    # Ask for confirmation
    read -p "Do you want to apply these changes? (y/N): " confirm
    if [[ $confirm =~ ^[Yy]$ ]]; then
        print_status "Applying Terraform configuration..."
        terraform apply -auto-approve
        
        # Show outputs
        print_status "Deployment completed! Here are the important details:"
        terraform output
    else
        print_warning "Deployment cancelled."
        exit 0
    fi
}

# Build and deploy container manually (alternative to Cloud Build)
manual_container_deployment() {
    print_status "Building and deploying container manually..."
    
    # Get values from Terraform
    REGION=$(terraform output -raw region 2>/dev/null || echo "us-central1")
    REPO_URL=$(terraform output -raw artifact_registry_repo 2>/dev/null)
    
    if [ -z "$REPO_URL" ]; then
        print_error "Could not get repository URL from Terraform. Make sure infrastructure is deployed first."
        exit 1
    fi
    
    IMAGE_TAG="$REPO_URL/mcp-bigquery:latest"
    
    # Build and tag image
    print_status "Building image with tag: $IMAGE_TAG"
    docker build -t "$IMAGE_TAG" .
    
    # Push image
    print_status "Pushing image to Artifact Registry..."
    docker push "$IMAGE_TAG"
    
    # Update Cloud Run service
    print_status "Updating Cloud Run service..."
    gcloud run services update mcp-bigquery-mcp-service \
        --image="$IMAGE_TAG" \
        --region="$REGION" \
        --project="$PROJECT_ID"
    
    print_status "Container deployed successfully!"
}

# Test the deployment
test_deployment() {
    print_status "Testing deployment..."
    
    SERVICE_URL=$(terraform output -raw service_url 2>/dev/null)
    if [ -z "$SERVICE_URL" ]; then
        print_warning "Could not get service URL from Terraform outputs."
        return
    fi
    
    # Test health endpoint
    print_status "Testing health endpoint..."
    if curl -f "$SERVICE_URL/health" >/dev/null 2>&1; then
        print_status "Health check passed!"
    else
        print_warning "Health check failed. The service might still be starting up."
    fi
    
    # Show MCP endpoint
    MCP_ENDPOINT=$(terraform output -raw mcp_endpoint 2>/dev/null)
    if [ -n "$MCP_ENDPOINT" ]; then
        print_status "MCP endpoint available at: $MCP_ENDPOINT"
    fi
}

# Main execution
main() {
    print_status "Starting MCP BigQuery Server Deployment"
    
    # Parse command line arguments
    case "${1:-all}" in
        "deps")
            check_dependencies
            ;;
        "auth")
            get_project_id
            setup_auth
            ;;
        "infra")
            get_project_id
            deploy_infrastructure
            ;;
        "container")
            get_project_id
            manual_container_deployment
            ;;
        "test")
            test_deployment
            ;;
        "all")
            check_dependencies
            get_project_id
            setup_auth
            build_and_push_image
            deploy_infrastructure
            test_deployment
            ;;
        *)
            echo "Usage: $0 [deps|auth|infra|container|test|all]"
            echo "  deps      - Check dependencies"
            echo "  auth      - Set up authentication"
            echo "  infra     - Deploy infrastructure only"
            echo "  container - Build and deploy container only"
            echo "  test      - Test the deployment"
            echo "  all       - Full deployment (default)"
            exit 1
            ;;
    esac
    
    print_status "Deployment script completed!"
}

# Run main function with all arguments
main "$@"