"""
Unit tests for the upload_handler Lambda.
Run locally: python -m pytest tests/ -v
"""
import json
import sys
import unittest
from unittest.mock import patch, MagicMock

# Mock AWS environment variables before importing handler
import os
os.environ["AWS_REGION"]      = "eu-west-1"
os.environ["S3_BUCKET"]       = "test-bucket"
os.environ["DYNAMODB_TABLE"]  = "test-table"
os.environ["SNS_TOPIC_ARN"]   = "arn:aws:sns:eu-west-1:123456789012:test"
os.environ["ENVIRONMENT"]     = "test"
os.environ["LOG_LEVEL"]       = "ERROR"

# Add Lambda layer to path (simulates /opt/python)
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "../layers/common/python"))

from lambdas.upload_handler.handler import lambda_handler


def _make_event(body: dict) -> dict:
    """Simulate an API Gateway proxy event."""
    return {
        "httpMethod": "POST",
        "path": "/documents",
        "headers": {"Content-Type": "application/json"},
        "body": json.dumps(body),
        "pathParameters": None,
        "queryStringParameters": None,
    }


def _make_context():
    ctx = MagicMock()
    ctx.function_name = "test-upload-handler"
    ctx.aws_request_id = "test-request-id-123"
    ctx.get_remaining_time_in_millis.return_value = 25000
    return ctx


class TestUploadHandler(unittest.TestCase):

    @patch("lambdas.upload_handler.handler.get_s3")
    @patch("lambdas.upload_handler.handler.get_table")
    def test_successful_upload_pdf(self, mock_table, mock_s3):
        """Valid PDF upload should return 201 with upload_url."""
        mock_s3.return_value.generate_presigned_url.return_value = "https://s3.amazonaws.com/presigned-url"
        mock_table.return_value.put_item.return_value = {}

        event = _make_event({"filename": "invoice.pdf", "content_type": "application/pdf"})
        result = lambda_handler(event, _make_context())

        self.assertEqual(result["statusCode"], 201)
        body = json.loads(result["body"])
        self.assertIn("document_id", body)
        self.assertIn("upload_url", body)
        self.assertTrue(body["document_id"].startswith("doc_"))
        self.assertEqual(body["upload_url"], "https://s3.amazonaws.com/presigned-url")
        self.assertEqual(body["expires_in"], 300)

    @patch("lambdas.upload_handler.handler.get_s3")
    @patch("lambdas.upload_handler.handler.get_table")
    def test_successful_upload_image(self, mock_table, mock_s3):
        """Valid JPEG upload should return 201."""
        mock_s3.return_value.generate_presigned_url.return_value = "https://s3.amazonaws.com/url"
        mock_table.return_value.put_item.return_value = {}

        event = _make_event({"filename": "photo.jpg", "content_type": "image/jpeg"})
        result = lambda_handler(event, _make_context())

        self.assertEqual(result["statusCode"], 201)

    def test_missing_filename(self):
        """Request without filename should return 400."""
        event = _make_event({"content_type": "application/pdf"})
        result = lambda_handler(event, _make_context())

        self.assertEqual(result["statusCode"], 400)
        body = json.loads(result["body"])
        self.assertIn("filename", body["message"])

    def test_missing_content_type(self):
        """Request without content_type should return 400."""
        event = _make_event({"filename": "file.pdf"})
        result = lambda_handler(event, _make_context())

        self.assertEqual(result["statusCode"], 400)

    def test_invalid_content_type(self):
        """Unsupported content_type should return 400."""
        event = _make_event({"filename": "virus.exe", "content_type": "application/exe"})
        result = lambda_handler(event, _make_context())

        self.assertEqual(result["statusCode"], 400)
        body = json.loads(result["body"])
        self.assertIn("content_type", body["message"])

    def test_invalid_json_body(self):
        """Malformed JSON body should return 400."""
        event = _make_event({})
        event["body"] = "not-valid-json{"
        result = lambda_handler(event, _make_context())

        self.assertEqual(result["statusCode"], 400)

    def test_empty_body(self):
        """Empty body should return 400."""
        event = _make_event({})
        event["body"] = None
        result = lambda_handler(event, _make_context())

        self.assertEqual(result["statusCode"], 400)

    def test_cors_headers_present(self):
        """Response must include CORS headers for browser compatibility."""
        event = _make_event({"filename": "x.pdf"})
        result = lambda_handler(event, _make_context())

        self.assertIn("Access-Control-Allow-Origin", result["headers"])
        self.assertEqual(result["headers"]["Access-Control-Allow-Origin"], "*")

    @patch("lambdas.upload_handler.handler.get_s3")
    @patch("lambdas.upload_handler.handler.get_table")
    def test_description_optional(self, mock_table, mock_s3):
        """Optional description field should be accepted."""
        mock_s3.return_value.generate_presigned_url.return_value = "https://url"
        mock_table.return_value.put_item.return_value = {}

        event = _make_event({
            "filename": "doc.pdf",
            "content_type": "application/pdf",
            "description": "Q3 financial report"
        })
        result = lambda_handler(event, _make_context())
        self.assertEqual(result["statusCode"], 201)

    @patch("lambdas.upload_handler.handler.get_s3")
    @patch("lambdas.upload_handler.handler.get_table")
    def test_s3_failure_returns_500(self, mock_table, mock_s3):
        """S3 presign failure should return 500."""
        from botocore.exceptions import ClientError
        mock_s3.return_value.generate_presigned_url.side_effect = ClientError(
            {"Error": {"Code": "AccessDenied", "Message": "Access Denied"}},
            "generate_presigned_url"
        )

        event = _make_event({"filename": "doc.pdf", "content_type": "application/pdf"})
        result = lambda_handler(event, _make_context())

        self.assertEqual(result["statusCode"], 500)

    @patch("lambdas.upload_handler.handler.get_s3")
    @patch("lambdas.upload_handler.handler.get_table")
    def test_unique_document_ids(self, mock_table, mock_s3):
        """Each upload should generate a unique document_id."""
        mock_s3.return_value.generate_presigned_url.return_value = "https://url"
        mock_table.return_value.put_item.return_value = {}

        ids = set()
        for _ in range(10):
            event = _make_event({"filename": "f.pdf", "content_type": "application/pdf"})
            result = lambda_handler(event, _make_context())
            body = json.loads(result["body"])
            ids.add(body["document_id"])

        self.assertEqual(len(ids), 10, "All document IDs should be unique")


if __name__ == "__main__":
    unittest.main(verbosity=2)
