"""
Lambda: delete_handler
Trigger : DELETE /documents/{id}
Purpose : Delete document from S3 and DynamoDB
"""
import logging
from botocore.exceptions import ClientError
import boto3

from utils import ok, not_found, server_error, log_event, get_table, get_s3

logger = logging.getLogger(__name__)
logger.setLevel(logging.INFO)


def lambda_handler(event: dict, context) -> dict:
    log_event(event, context)

    path_params = event.get("pathParameters") or {}
    document_id = path_params.get("id")

    if not document_id:
        from utils import bad_request
        return bad_request("document id is required in path")

    try:
        table = get_table()

        # Fetch document to get S3 key
        result = table.get_item(Key={"document_id": document_id})
        item = result.get("Item")

        if not item:
            return not_found(f"Document '{document_id}' not found")

        s3_key    = item.get("s3_key", "")
        s3_bucket = item.get("s3_bucket", "")
        filename  = item.get("filename", "unknown")

        # Delete from S3
        if s3_key and s3_bucket:
            try:
                s3 = get_s3()
                s3.delete_object(Bucket=s3_bucket, Key=s3_key)
                logger.info(f"Deleted S3 object: s3://{s3_bucket}/{s3_key}")
            except ClientError as e:
                logger.warning(f"S3 delete failed (continuing): {e}")

        # Delete from DynamoDB
        table.delete_item(Key={"document_id": document_id})
        logger.info(f"Deleted document from DynamoDB: {document_id}")

        return ok({
            "message":     f"Document '{filename}' deleted successfully",
            "document_id": document_id,
        })

    except ClientError as e:
        logger.error(f"Error deleting document {document_id}: {e}")
        return server_error("Failed to delete document")
