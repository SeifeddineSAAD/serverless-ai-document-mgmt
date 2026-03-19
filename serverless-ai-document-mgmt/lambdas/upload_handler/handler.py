"""
Lambda: upload_handler
Trigger : POST /documents  (API Gateway)
Purpose : Validate request, generate a presigned S3 URL, save metadata in DynamoDB
"""
import json
import os
import uuid
import logging

import boto3
from botocore.exceptions import ClientError

# Import shared utilities from Lambda Layer
from utils import (
    ok, created, bad_request, server_error,
    validate_upload_request, build_s3_key, now_iso, log_event,
    get_s3, get_table, ALLOWED_CONTENT_TYPES, MAX_FILE_SIZE_MB
)

logger = logging.getLogger(__name__)
logger.setLevel(logging.INFO)

PRESIGNED_URL_EXPIRY = int(os.environ.get("PRESIGNED_URL_EXPIRY", "300"))  # 5 minutes
TTL_SECONDS = int(os.environ.get("TTL_SECONDS", "7776000"))  # 90 days


def lambda_handler(event: dict, context) -> dict:
    """
    POST /documents
    Body: { "filename": "invoice.pdf", "content_type": "application/pdf" }
    Returns: { "document_id": "...", "upload_url": "...", "expires_in": 300 }
    """
    log_event(event, context)

    # ── Parse request body ────────────────────────────────────
    try:
        body = json.loads(event.get("body") or "{}")
    except json.JSONDecodeError:
        return bad_request("Request body must be valid JSON")

    # ── Validate inputs ───────────────────────────────────────
    is_valid, error = validate_upload_request(body)
    if not is_valid:
        return bad_request(error)

    filename     = body["filename"].strip()
    content_type = body["content_type"].strip()
    description  = body.get("description", "")[:500]  # optional, max 500 chars

    # ── Generate document ID and S3 key ───────────────────────
    document_id = f"doc_{uuid.uuid4().hex[:12]}"
    s3_key      = build_s3_key(document_id, filename, content_type)
    bucket      = os.environ["S3_BUCKET"]

    # ── Generate presigned S3 upload URL ─────────────────────
    try:
        s3 = get_s3()
        upload_url = s3.generate_presigned_url(
            ClientMethod="put_object",
            Params={
                "Bucket":      bucket,
                "Key":         s3_key,
                "ContentType": content_type,
            },
            ExpiresIn=PRESIGNED_URL_EXPIRY,
        )
    except ClientError as e:
        logger.error(f"Failed to generate presigned URL: {e}")
        return server_error("Could not generate upload URL")

    # ── Save metadata in DynamoDB ─────────────────────────────
    import time
    item = {
        "document_id": document_id,
        "filename":    filename,
        "content_type": content_type,
        "description": description,
        "s3_key":      s3_key,
        "s3_bucket":   bucket,
        "status":      "PENDING",        # Will change to ANALYZING → ANALYZED
        "uploaded_at": now_iso(),
        "ttl":         int(time.time()) + TTL_SECONDS,
        "ai_results":  {},
    }

    try:
        table = get_table()
        table.put_item(Item=item)
    except ClientError as e:
        logger.error(f"Failed to save to DynamoDB: {e}")
        return server_error("Could not save document metadata")

    logger.info(f"Document created: {document_id} | file: {filename} | key: {s3_key}")

    return created({
        "document_id":  document_id,
        "upload_url":   upload_url,
        "expires_in":   PRESIGNED_URL_EXPIRY,
        "s3_key":       s3_key,
        "instructions": "PUT the file directly to upload_url with the correct Content-Type header",
    })
