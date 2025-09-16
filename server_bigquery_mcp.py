"""
Streamable HTTP MCP server exposing a BigQuery query tool.

Quickstart
----------
1) Python deps (uv or pip):
   uv add "mcp[cli]" google-cloud-bigquery python-dotenv
   # or
   pip install "mcp[cli]" google-cloud-bigquery python-dotenv

2) Auth:
   - Recommended: Application Default Credentials (ADC)
     gcloud auth application-default login
   - Or set service account:
     export GOOGLE_APPLICATION_CREDENTIALS=/path/to/sa.json

3) Run as a Streamable HTTP MCP server (standalone):
   uv run server server_bigquery_mcp.py streamable-http
   # or simply:
   uv run python server_bigquery_mcp.py

   # The server will listen with Streamable HTTP endpoints under "/mcp"
   # Example (mounted ASGI): see `app` below for Starlette/uvicorn usage.

4) Configure your MCP client (e.g., Claude Desktop / Inspector)
   to point at the Streamable HTTP endpoint this app exposes.

Notes
-----
- Uses FastMCP from the official MCP Python SDK.
- Exposes a single tool: `bigquery_query(sql, project=None, location=None, dry_run=False, max_results=1000)`.
- Returns: { "rows": [...], "total_rows": int, "schema": [{"name":..., "type":...}], "job_id": str, "bytes_processed": int }
"""

from __future__ import annotations

import os
import json
import datetime as dt
from typing import Any, Dict, List, Optional, AsyncIterator
from contextlib import asynccontextmanager

from google.cloud import bigquery
from google.cloud.bigquery import Client, QueryJobConfig

# MCP SDK
from mcp.server.fastmcp import FastMCP, Context
from mcp.server.session import ServerSession

# Optional: load .env if present
try:
    from dotenv import load_dotenv
    load_dotenv()
except Exception:
    pass


# ---------- Lifespan & App Context ----------

class AppCtx:
    """Holds initialized clients/resources for tools."""
    def __init__(self, bq: Client):
        self.bq = bq


@asynccontextmanager
async def lifespan(server: FastMCP) -> AsyncIterator[AppCtx]:
    """
    Initialize shared resources once per server lifecycle.
    Uses ADC or GOOGLE_APPLICATION_CREDENTIALS for BigQuery auth.
    """
    # Allow optional explicit project override via env
    default_project = os.getenv("BIGQUERY_PROJECT") or None
    # If you need a custom location default, set BIGQUERY_LOCATION
    default_location = os.getenv("BIGQUERY_LOCATION") or None

    # Initialize BigQuery client (ADC picks up creds automatically)
    bq_client = bigquery.Client(project=default_project, location=default_location)

    ctx = AppCtx(bq=bq_client)
    try:
        yield ctx
    finally:
        # BigQuery client is http-based; no special close required.
        pass


# ---------- MCP Server ----------

mcp = FastMCP(
    name="gcp-bigquery",
    lifespan=lifespan,
    # Streamable HTTP default mount path is "/mcp".
    # To mount at root, you can do: streamable_http_path="/"
)

def _to_jsonable(val: Any) -> Any:
    """Make BigQuery values JSON-serializable for MCP return."""
    if isinstance(val, (dt.datetime, dt.date, dt.time)):
        # Keep timezone/naive dt ISO format
        return val.isoformat()
    if isinstance(val, bytes):
        # Represent bytes safely as base64-ish str; here we use latin-1 fallback
        # (If you prefer base64: base64.b64encode(val).decode("ascii"))
        return val.decode("latin-1", errors="replace")
    # google.cloud.bigquery.Row supports dict(row)
    return val


@mcp.tool()
def bigquery_query(
    sql: str,
    project: Optional[str] = None,
    location: Optional[str] = None,
    dry_run: bool = False,
    max_results: int = 1000,
    ctx: Context[ServerSession, AppCtx] = None,
) -> Dict[str, Any]:
    """
    Run a BigQuery SQL query and return rows, schema, job info, and bytes processed.

    Args:
        sql: Standard SQL string to execute.
        project: Optional GCP project to bill/run the job in (overrides client default).
        location: Optional location/region (e.g., "US", "EU", "us-central1").
        dry_run: If True, validates and estimates the query without executing.
        max_results: Max rows to return (server-side page size safety).

    Returns:
        {
          "rows": [ {col: value, ...}, ... ],
          "total_rows": int,
          "schema": [ {"name": str, "type": str, "mode": str}, ... ],
          "job_id": str,
          "bytes_processed": int
        }
    """
    if not sql or not sql.strip():
        raise ValueError("Empty SQL provided.")

    app = ctx.request_context.lifespan_context  # type: ignore
    client: Client = app.bq

    job_config = QueryJobConfig(dry_run=dry_run, use_query_cache=True)
    if project:
        job_config.project = project
    # Note: location can be specified on query call below.

    # Submit job
    job = client.query(sql, job_config=job_config, location=location)

    if dry_run:
        # For dry_run=True, job is not executed; we can return stats only.
        bytes_proc = getattr(job, "total_bytes_processed", None)
        return {
            "rows": [],
            "total_rows": 0,
            "schema": [],
            "job_id": job.job_id,
            "bytes_processed": int(bytes_proc) if bytes_proc is not None else None,
        }

    # Fetch (page through to cap at max_results)
    result_iter = job.result(page_size=min(max_results, 10000))  # server safety
    rows: List[Dict[str, Any]] = []
    total_rows = 0

    for row in result_iter:
        # Convert Row to dict and make values JSON-serializable
        as_dict = dict(row)
        jsonable = {k: _to_jsonable(v) for k, v in as_dict.items()}
        rows.append(jsonable)
        total_rows += 1
        if total_rows >= max_results:
            break

    # Build schema
    schema = [
        {"name": f.name, "type": f.field_type, "mode": f.mode}
        for f in job.schema or []
    ]

    # Stats
    bytes_proc = getattr(job, "total_bytes_processed", None)

    return {
        "rows": rows,
        "total_rows": total_rows,
        "schema": schema,
        "job_id": job.job_id,
        "bytes_processed": int(bytes_proc) if bytes_proc is not None else None,
    }


@mcp.tool()
def list_datasets(
    project: Optional[str] = None,
    ctx: Context[ServerSession, AppCtx] = None,
) -> Dict[str, Any]:
    """
    List all BigQuery datasets in the project.

    Args:
        project: Optional GCP project to list datasets from (overrides client default).

    Returns:
        {
          "datasets": [ {"dataset_id": str, "description": str, "location": str}, ... ]
        }
    """
    app = ctx.request_context.lifespan_context  # type: ignore
    client: Client = app.bq

    datasets = []
    for dataset in client.list_datasets(project=project):
        datasets.append({
            "dataset_id": dataset.dataset_id,
            "description": getattr(dataset, "description", None) or "",
            "location": getattr(dataset, "location", None) or "",
        })

    return {"datasets": datasets}


@mcp.tool()
def list_tables(
    dataset_id: str,
    project: Optional[str] = None,
    ctx: Context[ServerSession, AppCtx] = None,
) -> Dict[str, Any]:
    """
    List all tables in a BigQuery dataset.

    Args:
        dataset_id: The dataset ID to list tables from.
        project: Optional GCP project (overrides client default).

    Returns:
        {
          "tables": [ {"table_id": str, "description": str, "type": str}, ... ]
        }
    """
    app = ctx.request_context.lifespan_context  # type: ignore
    client: Client = app.bq

    dataset_ref = client.dataset(dataset_id, project=project)
    tables = []
    
    for table in client.list_tables(dataset_ref):
        tables.append({
            "table_id": table.table_id,
            "description": getattr(table, "description", None) or "",
            "type": getattr(table, "table_type", None) or "TABLE",
        })

    return {"tables": tables}


@mcp.tool()
def describe_table(
    dataset_id: str,
    table_id: str,
    project: Optional[str] = None,
    ctx: Context[ServerSession, AppCtx] = None,
) -> Dict[str, Any]:
    """
    Get schema and metadata for a BigQuery table.

    Args:
        dataset_id: The dataset ID containing the table.
        table_id: The table ID to describe.
        project: Optional GCP project (overrides client default).

    Returns:
        {
          "schema": [ {"name": str, "type": str, "mode": str, "description": str}, ... ],
          "num_rows": int,
          "num_bytes": int,
          "created": str,
          "modified": str,
          "description": str
        }
    """
    app = ctx.request_context.lifespan_context  # type: ignore
    client: Client = app.bq

    table_ref = client.dataset(dataset_id, project=project).table(table_id)
    table = client.get_table(table_ref)

    schema = [
        {
            "name": field.name,
            "type": field.field_type,
            "mode": field.mode,
            "description": field.description or ""
        }
        for field in table.schema
    ]

    return {
        "schema": schema,
        "num_rows": table.num_rows or 0,
        "num_bytes": table.num_bytes or 0,
        "created": table.created.isoformat() if table.created else None,
        "modified": table.modified.isoformat() if table.modified else None,
        "description": table.description or ""
    }


# ---------- Optional: expose a Resource for simple health/info ----------

@mcp.resource("bq://info")
def bigquery_info(ctx: Context[ServerSession, AppCtx]) -> str:
    """
    Basic info for debugging: current project & location defaults.
    """
    client: Client = ctx.request_context.lifespan_context.bq  # type: ignore
    info = {
        "project": client.project,
        "location": getattr(client, "location", None),
        "auth_via": os.getenv("GOOGLE_APPLICATION_CREDENTIALS") and "service_account_file" or "ADC_or_env",
    }
    return json.dumps(info, indent=2)


# Health check endpoint
@mcp.resource("health")
def health_check(ctx: Context[ServerSession, AppCtx]) -> str:
    """Simple health check endpoint."""
    return json.dumps({"status": "healthy", "service": "mcp-bigquery"})


# ---------- Running modes ----------

# ---------- ASGI integration (optional) ----------
# If you prefer to deploy within an existing ASGI server, you can mount this:
#   uvicorn server_bigquery_mcp:app --host 0.0.0.0 --port 8000
#
# By default, the MCP server is mounted at path "/mcp".
# You can change the path by passing streamable_http_path="/" to FastMCP(...) above.

from starlette.responses import JSONResponse, Response
from starlette.requests import Request
import secrets

class AuthenticatedMCPApp:
    """Custom ASGI app that adds authentication to MCP server and health endpoint"""
    
    def __init__(self, mcp_app, api_key: str = None):
        self.mcp_app = mcp_app
        self.api_key = api_key
        
    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            return await self.mcp_app(scope, receive, send)
            
        path = scope["path"]
        
        # Handle health endpoint without authentication
        if path == "/health":
            return await self._health_endpoint(scope, receive, send)
            
        # Handle MCP endpoints (mounted at /mcp) - apply auth then forward
        if path.startswith("/mcp"):
            # Apply authentication for MCP endpoints
            if self.api_key:
                auth_failed = await self._check_auth(scope, receive, send)
                if auth_failed:
                    return  # Response already sent by _check_auth
            # Forward to MCP app
            return await self.mcp_app(scope, receive, send)
            
        # For any other path, return 404
        from starlette.responses import Response
        response = Response("Not Found", status_code=404)
        await response(scope, receive, send)
        
    async def _health_endpoint(self, scope, receive, send):
        response = JSONResponse({"status": "healthy", "service": "mcp-bigquery"})
        await response(scope, receive, send)
        
    async def _check_auth(self, scope, receive, send):
        # Get headers from scope
        headers = dict(scope.get("headers", []))
        auth_header = headers.get(b"authorization", b"").decode("utf-8")
        
        # Support multiple auth formats
        if auth_header.startswith("Bearer "):
            provided_key = auth_header[7:]
        elif auth_header.startswith("ApiKey "):
            provided_key = auth_header[7:]
        else:
            provided_key = auth_header
            
        # Constant-time comparison to prevent timing attacks
        if not provided_key or not secrets.compare_digest(provided_key, self.api_key):
            response = Response(
                content='{"error": "Invalid or missing API key"}',
                status_code=401,
                headers={"Content-Type": "application/json"}
            )
            await response(scope, receive, send)
            return True  # Auth failed, response sent
            
        return False  # Auth passed, continue

# Get API key from environment
API_KEY = os.getenv("MCP_API_KEY")

# Create the MCP app
mcp_app = mcp.streamable_http_app()

# Wrap with authentication
app = AuthenticatedMCPApp(mcp_app, API_KEY)

if API_KEY:
    print(f"API key authentication enabled (key length: {len(API_KEY)} characters)")
else:
    print("WARNING: No API key configured - server is running without authentication!")

def main():
    """
    If invoked directly, run as a Streamable HTTP MCP server.
    """
    import uvicorn
    
    # Get port from environment variable (Cloud Run sets PORT)
    port = int(os.getenv("PORT", 8000))
    
    # Use the app with authentication middleware
    uvicorn.run(app, host="0.0.0.0", port=port)


if __name__ == "__main__":
    main()