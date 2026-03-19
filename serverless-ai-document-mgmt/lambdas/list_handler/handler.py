"""
Lambda: list_handler
Trigger : GET /documents        → list all documents
          GET /documents/{id}   → get one document by ID
Purpose : Query DynamoDB and return document metadata + AI results
"""
import os
import logging

import boto3
from boto3.dynamodb.conditions import Key
from botocore.exceptions import ClientError

from utils import ok, not_found, server_error, log_event, get_table

logger = logging.getLogger(__name__)
logger.setLevel(logging.INFO)

S3_BUCKET = os.environ.get("S3_BUCKET", "")
PRESIGNED_DOWNLOAD_EXPIRY = 3600  # 1 hour


def lambda_handler(event: dict, context) -> dict:
    log_event(event, context)

    path_params = event.get("pathParameters") or {}
    document_id = path_params.get("id")

    if document_id:
        return _get_one(document_id)
    else:
        return _list_all(event)


def _get_one(document_id: str) -> dict:
    """GET /documents/{id} — fetch single document with full AI results."""
    try:
        table = get_table()
        result = table.get_item(Key={"document_id": document_id})
        item = result.get("Item")

        if not item:
            return not_found(f"Document '{document_id}' not found")

        # Generate presigned download URL
        item["download_url"] = _generate_download_url(item.get("s3_key", ""))
        item = _clean_item(item)

        return ok(item)

    except ClientError as e:
        logger.error(f"DynamoDB error for {document_id}: {e}")
        return server_error("Failed to retrieve document")


def _list_all(event: dict) -> dict:
    """GET /documents — list all documents, newest first."""
    query_params = event.get("queryStringParameters") or {}
    status_filter = query_params.get("status")   # optional: ?status=ANALYZED
    limit = min(int(query_params.get("limit", "50")), 100)

    try:
        table = get_table()

        if status_filter:
            # Use GSI (Global Secondary Index) to filter by status
            result = table.query(
                IndexName="status-index",
                KeyConditionExpression=Key("status").eq(status_filter),
                Limit=limit,
                ScanIndexForward=False,
            )
        else:
            result = table.scan(Limit=limit)

        items = result.get("Items", [])
        items = [_clean_item(i) for i in items]

        # Sort by uploaded_at descending
        items.sort(key=lambda x: x.get("uploaded_at", ""), reverse=True)

        return ok({
            "documents": items,
            "count":     len(items),
            "filters":   {"status": status_filter} if status_filter else {},
        })

    except ClientError as e:
        logger.error(f"DynamoDB scan/query error: {e}")
        return server_error("Failed to list documents")


def _generate_download_url(s3_key: str) -> str:
    """Generate a presigned URL to download the original file."""
    if not s3_key or not S3_BUCKET:
        return ""
    try:
        s3 = boto3.client("s3")
        return s3.generate_presigned_url(
            ClientMethod="get_object",
            Params={"Bucket": S3_BUCKET, "Key": s3_key},
            ExpiresIn=PRESIGNED_DOWNLOAD_EXPIRY,
        )
    except Exception as e:
        logger.warning(f"Could not generate download URL: {e}")
        return ""


def _clean_item(item: dict) -> dict:
    """Remove internal fields before returning to client."""
    item.pop("ttl",       None)
    item.pop("s3_bucket", None)
    return item
