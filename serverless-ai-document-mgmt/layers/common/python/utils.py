"""
Shared utilities for all Lambda functions.
Imported via Lambda Layer: /opt/python/utils.py
"""
import json
import os
import logging
from datetime import datetime, timezone
from decimal import Decimal

import boto3
from botocore.exceptions import ClientError

logger = logging.getLogger(__name__)
logger.setLevel(logging.INFO)

# ── AWS Clients (reused across warm invocations) ──────────────
_dynamodb = None
_s3 = None


def get_dynamodb():
    global _dynamodb
    if _dynamodb is None:
        _dynamodb = boto3.resource("dynamodb", region_name=os.environ["AWS_REGION"])
    return _dynamodb


def get_s3():
    global _s3
    if _s3 is None:
        _s3 = boto3.client("s3", region_name=os.environ["AWS_REGION"])
    return _s3


def get_table():
    return get_dynamodb().Table(os.environ["DYNAMODB_TABLE"])


# ── HTTP Response Helpers ─────────────────────────────────────

def response(status_code: int, body: dict, headers: dict = None) -> dict:
    """Standard API Gateway Lambda proxy response."""
    default_headers = {
        "Content-Type": "application/json",
        "Access-Control-Allow-Origin": "*",
        "Access-Control-Allow-Headers": "Content-Type,X-Api-Key",
        "Access-Control-Allow-Methods": "GET,POST,DELETE,OPTIONS",
    }
    if headers:
        default_headers.update(headers)

    return {
        "statusCode": status_code,
        "headers": default_headers,
        "body": json.dumps(body, default=decimal_serializer),
    }


def ok(body: dict) -> dict:
    return response(200, body)


def created(body: dict) -> dict:
    return response(201, body)


def bad_request(message: str) -> dict:
    return response(400, {"error": "Bad Request", "message": message})


def not_found(message: str = "Resource not found") -> dict:
    return response(404, {"error": "Not Found", "message": message})


def server_error(message: str = "Internal server error") -> dict:
    return response(500, {"error": "Internal Server Error", "message": message})


# ── Serialization ─────────────────────────────────────────────

def decimal_serializer(obj):
    """JSON serializer for DynamoDB Decimal types."""
    if isinstance(obj, Decimal):
        return float(obj)
    raise TypeError(f"Object of type {type(obj)} is not JSON serializable")


# ── Document Helpers ──────────────────────────────────────────

ALLOWED_CONTENT_TYPES = {
    "application/pdf":   "pdf",
    "image/jpeg":        "jpg",
    "image/png":         "png",
    "image/webp":        "webp",
    "image/tiff":        "tif",
}

MAX_FILE_SIZE_MB = 10


def validate_upload_request(body: dict) -> tuple[bool, str]:
    """Validate upload request payload. Returns (is_valid, error_message)."""
    if not body.get("filename"):
        return False, "filename is required"
    if not body.get("content_type"):
        return False, "content_type is required"
    if body["content_type"] not in ALLOWED_CONTENT_TYPES:
        allowed = ", ".join(ALLOWED_CONTENT_TYPES.keys())
        return False, f"content_type must be one of: {allowed}"
    return True, ""


def now_iso() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def build_s3_key(document_id: str, filename: str, content_type: str) -> str:
    today = datetime.now(timezone.utc)
    ext = ALLOWED_CONTENT_TYPES.get(content_type, "bin")
    return f"uploads/{today.year}/{today.month:02d}/{document_id}/{filename}"


def log_event(event: dict, context) -> None:
    """Structured logging of Lambda invocation."""
    logger.info(json.dumps({
        "function_name": context.function_name,
        "request_id": context.aws_request_id,
        "remaining_ms": context.get_remaining_time_in_millis(),
        "event_keys": list(event.keys()),
    }))
