# 🚀 Deployment Guide — Serverless AI Document System

---

## ⚠️ Before You Start — Checklist

- [ ] AWS CLI configured (`aws sts get-caller-identity` returns your account)
- [ ] Internet connectivity working (`curl https://sts.eu-west-2.amazonaws.com`)
- [ ] Terraform >= 1.7 installed (`terraform version`)
- [ ] Python 3.12 installed (for local Lambda testing)

---

## Step 1 — Bootstrap Remote State (run ONCE)

```bash
cd bootstrap/
terraform init      # local state only, no backend needed here
terraform apply
```

Note the outputs — you need them in Step 2:
```
bucket_name    = "ai-docs-tf-state-XXXXXXXX"
bucket_region  = "eu-west-2"
dynamodb_table = "terraform-state-lock"
```

---

## Step 2 — Update Backend Configuration

Open `terraform/main.tf` and replace the backend block:

```hcl
backend "s3" {
  bucket         = "ai-docs-tf-state-XXXXXXXX"   # ← from bootstrap output
  key            = "serverless-ai-docs/terraform.tfstate"
  region         = "eu-west-2"                    # ← MUST match bucket's actual region
  encrypt        = true
  dynamodb_table = "terraform-state-lock"
}
```

> 💡 **Common error:** HTTP 301 means region mismatch.
> Check your bucket's real region with:
> `aws s3api get-bucket-location --bucket YOUR-BUCKET-NAME`

---

## Step 3 — Update terraform.tfvars

```hcl
# terraform/terraform.tfvars
environment  = "dev"
project_name = "ai-docs"
aws_region   = "eu-west-2"               # ← same region as bucket
alarm_email  = "your.real@email.com"     # ← you'll receive SNS notifications here
```

---

## Step 4 — Deploy

```bash
cd terraform/
terraform init
terraform plan -out=tfplan
terraform apply tfplan
```

Expected output:
```
Apply complete! Resources: 28 added, 0 changed, 0 destroyed.

Outputs:
api_url      = "https://xxxxxxxxxx.execute-api.eu-west-2.amazonaws.com/dev"
api_key_id   = "abc123xyz"
s3_bucket    = "ai-docs-dev-documents-XXXX"
dynamodb_table = "ai-docs-dev-documents"
```

---

## Step 5 — Get Your API Key Value

```bash
# Get the API key value (the ID alone is not enough to call the API)
aws apigateway get-api-key \
  --api-key $(terraform output -raw api_key_id) \
  --include-value \
  --query value \
  --output text
```

---

## Step 6 — Test the API

```bash
export API_URL=$(terraform output -raw api_url)
export API_KEY="your-api-key-value-from-step-5"

# Upload a document
curl -X POST "$API_URL/documents" \
  -H "Content-Type: application/json" \
  -H "x-api-key: $API_KEY" \
  -d '{"filename":"test.jpg","content_type":"image/jpeg"}'

# You get back a presigned URL — upload to it directly:
curl -X PUT "PRESIGNED_URL_FROM_RESPONSE" \
  -H "Content-Type: image/jpeg" \
  --data-binary @/path/to/your/image.jpg

# Wait ~5 seconds for AI analysis, then list documents
curl "$API_URL/documents" -H "x-api-key: $API_KEY"
```

---

## Step 7 — Open the Demo UI

Open `frontend/index.html` in your browser, fill in the API URL and key, and test visually.

---

## Destroy (when done testing)

```bash
cd terraform/
terraform destroy
```

> ⚠️ This deletes all Lambda functions, the S3 bucket, DynamoDB table, and API.
> The bootstrap bucket is NOT destroyed (lifecycle prevent_destroy = true).

---

## Common Errors & Fixes

| Error | Cause | Fix |
|---|---|---|
| `no such host` | No internet / DNS issue | Check VPN, run `ping 8.8.8.8` |
| `HTTP 301 redirect` | Backend region ≠ bucket region | Match `region` in backend to bucket's actual region |
| `InvalidClientTokenId` | Wrong AWS credentials | Run `aws configure` again |
| `AccessDenied` on S3 | IAM missing S3 permissions | Attach `S3FullAccess` policy to your IAM user |
| `ResourceNotFoundException` on DynamoDB | Lock table not created | Re-run bootstrap first |
