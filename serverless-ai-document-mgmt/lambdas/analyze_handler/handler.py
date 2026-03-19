"""
Lambda: analyze_handler
Trigger : S3 ObjectCreated event (automatic, event-driven)
Purpose : Call Amazon Textract (text extraction) + Amazon Rekognition (image AI),
          update DynamoDB with results, send SNS notification
"""
import json
import os
import logging
import urllib.parse
from decimal import Decimal

import boto3
from botocore.exceptions import ClientError

from utils import get_s3, get_table, now_iso, log_event, ALLOWED_CONTENT_TYPES

logger = logging.getLogger(__name__)
logger.setLevel(logging.INFO)

# ── AWS clients ───────────────────────────────────────────────
textract    = boto3.client("textract",    region_name=os.environ["AWS_REGION"])
rekognition = boto3.client("rekognition", region_name=os.environ["AWS_REGION"])
sns         = boto3.client("sns",         region_name=os.environ["AWS_REGION"])

SNS_TOPIC_ARN = os.environ.get("SNS_TOPIC_ARN", "")
MAX_LABELS    = int(os.environ.get("MAX_REKOGNITION_LABELS", "20"))
MIN_CONFIDENCE = float(os.environ.get("MIN_CONFIDENCE", "70.0"))


def lambda_handler(event: dict, context) -> dict:
    """
    Triggered by S3 ObjectCreated event.
    Processes one record at a time (standard S3 → Lambda integration).
    """
    log_event(event, context)

    for record in event.get("Records", []):
        bucket = record["s3"]["bucket"]["name"]
        # S3 keys can contain URL-encoded characters
        s3_key = urllib.parse.unquote_plus(record["s3"]["object"]["key"])
        file_size = record["s3"]["object"].get("size", 0)

        logger.info(f"Processing: s3://{bucket}/{s3_key} ({file_size} bytes)")

        # Extract document_id from key: uploads/YYYY/MM/{document_id}/{filename}
        try:
            parts = s3_key.split("/")
            document_id = parts[3]   # uploads / year / month / doc_xxx / filename
            filename    = parts[4]
        except IndexError:
            logger.error(f"Unexpected S3 key format: {s3_key}")
            continue

        # ── Mark as ANALYZING ─────────────────────────────────
        _update_status(document_id, "ANALYZING")

        # ── Determine file type ───────────────────────────────
        content_type = _get_content_type(bucket, s3_key)
        is_pdf   = content_type == "application/pdf"
        is_image = content_type in ("image/jpeg", "image/png", "image/webp", "image/tiff")

        ai_results = {}
        errors     = []

        # ── Textract: Extract text ────────────────────────────
        try:
            if is_pdf:
                ai_results["textract"] = _run_textract_pdf(bucket, s3_key)
            elif is_image:
                ai_results["textract"] = _run_textract_image(bucket, s3_key)
        except Exception as e:
            logger.error(f"Textract failed for {document_id}: {e}")
            errors.append(f"Textract: {str(e)}")

        # ── Rekognition: Image AI analysis ───────────────────
        try:
            if is_image:
                ai_results["rekognition"] = _run_rekognition(bucket, s3_key)
            else:
                ai_results["rekognition"] = {
                    "skipped": True,
                    "reason": "Rekognition only supports image files (JPEG, PNG, WEBP, TIFF)"
                }
        except Exception as e:
            logger.error(f"Rekognition failed for {document_id}: {e}")
            errors.append(f"Rekognition: {str(e)}")

        # ── Save results to DynamoDB ──────────────────────────
        final_status = "ANALYZED" if not errors else "ANALYZED_WITH_ERRORS"
        _save_results(document_id, ai_results, final_status, file_size, errors)

        # ── Send SNS notification ─────────────────────────────
        _send_notification(document_id, filename, final_status, ai_results)

        logger.info(f"Analysis complete: {document_id} → {final_status}")

    return {"statusCode": 200, "body": "Analysis complete"}


# ── Textract Functions ────────────────────────────────────────

def _run_textract_image(bucket: str, s3_key: str) -> dict:
    """
    Textract synchronous call for images (JPEG, PNG).
    Extracts text blocks, lines, and words.
    """
    response = textract.detect_document_text(
        Document={"S3Object": {"Bucket": bucket, "Name": s3_key}}
    )

    blocks    = response.get("Blocks", [])
    lines     = [b["Text"] for b in blocks if b["BlockType"] == "LINE"]
    words     = [b["Text"] for b in blocks if b["BlockType"] == "WORD"]
    full_text = "\n".join(lines)

    avg_confidence = 0.0
    if words:
        confidences = [b.get("Confidence", 0) for b in blocks if b["BlockType"] == "WORD"]
        avg_confidence = round(sum(confidences) / len(confidences), 2) if confidences else 0.0

    return {
        "extracted_text": full_text[:5000],   # Truncate for DynamoDB item size limit
        "line_count":     len(lines),
        "word_count":     len(words),
        "page_count":     1,
        "confidence":     Decimal(str(avg_confidence)),
        "method":         "detect_document_text",
    }


def _run_textract_pdf(bucket: str, s3_key: str) -> dict:
    """
    Textract for PDFs — also detects forms (key-value pairs) and tables.
    Uses analyze_document for richer extraction.
    """
    response = textract.analyze_document(
        Document={"S3Object": {"Bucket": bucket, "Name": s3_key}},
        FeatureTypes=["FORMS", "TABLES"]
    )

    blocks = response.get("Blocks", [])
    lines  = [b["Text"] for b in blocks if b["BlockType"] == "LINE"]

    # Extract form key-value pairs
    key_blocks = {b["Id"]: b for b in blocks if b["BlockType"] == "KEY_VALUE_SET"}
    forms = []
    for block in blocks:
        if block["BlockType"] == "KEY_VALUE_SET" and "KEY" in block.get("EntityTypes", []):
            key_text = _get_text_from_block(block, blocks)
            if key_text:
                forms.append(key_text)

    full_text = "\n".join(lines)

    avg_confidence = 0.0
    word_blocks = [b for b in blocks if b["BlockType"] == "WORD"]
    if word_blocks:
        confidences = [b.get("Confidence", 0) for b in word_blocks]
        avg_confidence = round(sum(confidences) / len(confidences), 2)

    return {
        "extracted_text": full_text[:5000],
        "line_count":     len(lines),
        "word_count":     len(word_blocks),
        "page_count":     len(set(b.get("Page", 1) for b in blocks)),
        "forms_detected": forms[:20],         # Top 20 form fields
        "confidence":     Decimal(str(avg_confidence)),
        "method":         "analyze_document (FORMS + TABLES)",
    }


def _get_text_from_block(block: dict, all_blocks: list) -> str:
    """Helper: reconstruct text from a KEY block's relationships."""
    text_parts = []
    for rel in block.get("Relationships", []):
        if rel["Type"] == "CHILD":
            for block_id in rel["Ids"]:
                child = next((b for b in all_blocks if b["Id"] == block_id), None)
                if child and child["BlockType"] == "WORD":
                    text_parts.append(child.get("Text", ""))
    return " ".join(text_parts)


# ── Rekognition Functions ─────────────────────────────────────

def _run_rekognition(bucket: str, s3_key: str) -> dict:
    """
    Run multiple Rekognition analyses:
    - Label detection (what's in the image)
    - Content moderation (safe/unsafe)
    - Text detection (text visible in image)
    """
    s3_obj = {"S3Object": {"Bucket": bucket, "Name": s3_key}}
    result = {}

    # Label detection
    try:
        label_response = rekognition.detect_labels(
            Image=s3_obj,
            MaxLabels=MAX_LABELS,
            MinConfidence=MIN_CONFIDENCE,
        )
        result["labels"] = [
            {
                "name":       label["Name"],
                "confidence": Decimal(str(round(label["Confidence"], 2))),
                "parents":    [p["Name"] for p in label.get("Parents", [])],
            }
            for label in label_response.get("Labels", [])
        ]
    except Exception as e:
        logger.warning(f"Label detection failed: {e}")
        result["labels"] = []

    # Content moderation
    try:
        mod_response = rekognition.detect_moderation_labels(
            Image=s3_obj,
            MinConfidence=MIN_CONFIDENCE,
        )
        mod_labels = mod_response.get("ModerationLabels", [])
        result["content_moderation"] = "SAFE" if not mod_labels else "FLAGGED"
        result["moderation_labels"]  = [
            {"name": m["Name"], "confidence": Decimal(str(round(m["Confidence"], 2)))}
            for m in mod_labels
        ]
    except Exception as e:
        logger.warning(f"Content moderation failed: {e}")
        result["content_moderation"] = "UNKNOWN"

    # Text detection in image
    try:
        text_response = rekognition.detect_text(Image=s3_obj)
        detected_text = [
            t["DetectedText"]
            for t in text_response.get("TextDetections", [])
            if t["Type"] == "LINE" and t.get("Confidence", 0) >= MIN_CONFIDENCE
        ]
        result["text_detected"]    = len(detected_text) > 0
        result["detected_text_lines"] = detected_text[:20]
    except Exception as e:
        logger.warning(f"Text detection failed: {e}")
        result["text_detected"] = False

    return result


# ── DynamoDB Helpers ──────────────────────────────────────────

def _update_status(document_id: str, status: str) -> None:
    table = get_table()
    table.update_item(
        Key={"document_id": document_id},
        UpdateExpression="SET #s = :s",
        ExpressionAttributeNames={"#s": "status"},
        ExpressionAttributeValues={":s": status},
    )


def _save_results(document_id: str, ai_results: dict, status: str, file_size: int, errors: list) -> None:
    table = get_table()
    table.update_item(
        Key={"document_id": document_id},
        UpdateExpression="""
            SET #s = :s,
                ai_results = :r,
                analyzed_at = :t,
                file_size_bytes = :f,
                analysis_errors = :e
        """,
        ExpressionAttributeNames={"#s": "status"},
        ExpressionAttributeValues={
            ":s": status,
            ":r": ai_results,
            ":t": now_iso(),
            ":f": file_size,
            ":e": errors,
        },
    )


# ── SNS Notification ──────────────────────────────────────────

def _send_notification(document_id: str, filename: str, status: str, ai_results: dict) -> None:
    if not SNS_TOPIC_ARN:
        return

    try:
        label_count = len(ai_results.get("rekognition", {}).get("labels", []))
        word_count  = ai_results.get("textract", {}).get("word_count", 0)
        moderation  = ai_results.get("rekognition", {}).get("content_moderation", "N/A")

        message = (
            f"Document Analysis Complete\n"
            f"{'='*40}\n"
            f"Document ID : {document_id}\n"
            f"Filename    : {filename}\n"
            f"Status      : {status}\n"
            f"Words found : {word_count}\n"
            f"AI labels   : {label_count}\n"
            f"Moderation  : {moderation}\n"
        )

        sns.publish(
            TopicArn=SNS_TOPIC_ARN,
            Subject=f"[AI Doc System] {filename} analyzed — {status}",
            Message=message,
        )
    except Exception as e:
        logger.warning(f"SNS notification failed (non-critical): {e}")


# ── S3 Helper ─────────────────────────────────────────────────

def _get_content_type(bucket: str, s3_key: str) -> str:
    try:
        s3 = get_s3()
        head = s3.head_object(Bucket=bucket, Key=s3_key)
        return head.get("ContentType", "application/octet-stream")
    except Exception:
        # Infer from extension as fallback
        ext_map = {".pdf": "application/pdf", ".jpg": "image/jpeg",
                   ".jpeg": "image/jpeg", ".png": "image/png",
                   ".webp": "image/webp", ".tif": "image/tiff"}
        ext = "." + s3_key.rsplit(".", 1)[-1].lower()
        return ext_map.get(ext, "application/octet-stream")
