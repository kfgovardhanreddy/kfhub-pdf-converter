# KFHub PDF→DOCX Converter – Windows to OpenShift Migration

## What this service does
An Express.js REST API that accepts a PDF S3 URL, downloads the file, converts it to `.docx`
using the **Aspose.PDF**-based .NET Core 3.1 CLI binary, and returns the DOCX as a base64 response.

---

## Windows → OpenShift: What Changed

| Old (Windows)                                           | New (OpenShift / Linux)                                        |
|---------------------------------------------------------|----------------------------------------------------------------|
| `C:/node/.../Converter.exe`                             | `/app/pdf-converter/HayGroup.KfHub.Export.Converter` (linux-x64) |
| Hard-coded `C:\...` paths in `index.js`                 | `CONVERTER_BIN` / `CONVERTER_LIC` env vars from ConfigMap      |
| Aspose license copied locally on Windows box            | Fetched at startup from **AWS Secrets Manager** (no creds in image) |
| PM2 on bare Windows Server                              | OpenShift Deployment + Service + Route                         |
| Windows `.exe` binary                                   | Multi-stage Dockerfile compiles `linux-x64` binary            |
| No TLS on route                                         | OpenShift Route with TLS edge termination                      |

---

## Project Structure

```
kfarchitect-openshift/
├── Dockerfile                        ← multi-stage: .NET build + Node.js 18 runtime
├── .dockerignore                     ← excludes license file, node_modules, .git
├── App/
│   ├── Program.cs                    ← C# .NET Core 3.1 CLI (PDF→DOCX via Aspose)
│   ├── HayGroup.KfHub.Export.Converter.csproj
│   └── Aspose.PDF.NET.lic            ← NOT in git, NOT in Docker image (fetched from AWS SM)
├── converter/
│   ├── index.js                      ← Node.js Express API, fetches license from AWS SM at startup
│   └── package.json                  ← deps: express, axios, uuid, @aws-sdk/client-secrets-manager
├── openshift/
│   ├── imagestream.yaml
│   ├── buildconfig.yaml
│   ├── serviceaccount.yaml           ← IRSA: annotated with IAM role ARN
│   ├── configmap.yaml                ← env vars incl. AWS_REGION + ASPOSE_LICENSE_SECRET_ARN
│   ├── deployment.yaml               ← uses ServiceAccount, loads ConfigMap
│   ├── service.yaml
│   ├── route.yaml                    ← TLS edge termination
│   └── aws/
│       ├── iam-policy.json           ← IAM permissions policy (read-only on the secret)
│       └── iam-trust-policy.json     ← IAM trust policy (OIDC → ServiceAccount binding)
└── .pm2/
    └── ecosystem.config.js           ← bare-metal Linux PM2 config (not for container use)
```

---

## Security: How the Aspose License is Protected

```
┌─────────────────────────────────────────────────────────────────┐
│  AWS Secrets Manager                                            │
│  Secret: kfhub/aspose-license                                   │
│  (license XML content, no expiry rotation needed)              │
└──────────────────────┬──────────────────────────────────────────┘
                       │  GetSecretValue
                       │  (authenticated via IRSA – no access keys)
┌──────────────────────▼──────────────────────────────────────────┐
│  OpenShift Pod                                                  │
│  ServiceAccount: kfhub-pdf-converter                           │
│    annotation: eks.amazonaws.com/role-arn = <IAM_ROLE_ARN>     │
│                                                                 │
│  At startup: fetchLicenseFromAWS()                             │
│    → writes license to /tmp/Aspose.PDF.NET.lic                 │
│    → server starts only after license is ready                 │
└─────────────────────────────────────────────────────────────────┘
```

**Nothing sensitive is in:**
- ❌ Docker image
- ❌ Git repository
- ❌ ConfigMap (only the ARN, not the secret value)
- ❌ Environment variables (only the ARN)

---

## Step-by-Step Deployment Guide

### Prerequisites
- `oc` CLI installed and logged in to your OpenShift cluster
- `aws` CLI installed and configured
- OpenShift project created: `oc new-project <YOUR_PROJECT>` (e.g. `kfhub`)
- OpenShift cluster has OIDC configured on AWS (ROSA has this by default)

---

### STEP 1 – Store the Aspose License in AWS Secrets Manager

```bash
# Store the license file content as a secret
aws secretsmanager create-secret \
  --name kfhub/aspose-license \
  --description "Aspose.PDF.NET license for KFHub PDF converter" \
  --secret-string file://App/Aspose.PDF.NET.lic \
  --region <AWS_REGION>

# Note the ARN from the output – you will need it in Step 4.
# It looks like: arn:aws:secretsmanager:us-east-1:123456789012:secret:kfhub/aspose-license-AbCdEf
```

---

### STEP 2 – Create the IAM Permissions Policy

```bash
# Fill in your REGION and ACCOUNT_ID in openshift/aws/iam-policy.json first, then:
aws iam create-policy \
  --policy-name kfhub-pdf-converter-policy \
  --policy-document file://openshift/aws/iam-policy.json

# Note the policy ARN from the output.
```

---

### STEP 3 – Get Your OpenShift OIDC Provider URL

```bash
# For ROSA:
rosa describe cluster <CLUSTER_NAME> | grep "OIDC"

# Or via AWS:
aws eks describe-cluster --name <CLUSTER_NAME> \
  --query "cluster.identity.oidc.issuer" --output text

# The OIDC_PROVIDER is the URL without the https:// prefix.
# Example: oidc.eks.us-east-1.amazonaws.com/id/EXAMPLED539D4633E53DE1B71EXAMPLE
```

---

### STEP 4 – Create the IAM Role with Trust Policy

```bash
# Fill in ACCOUNT_ID, OIDC_PROVIDER, and NAMESPACE in openshift/aws/iam-trust-policy.json, then:
aws iam create-role \
  --role-name kfhub-pdf-converter-role \
  --assume-role-policy-document file://openshift/aws/iam-trust-policy.json

# Attach the permissions policy to the role
aws iam attach-role-policy \
  --role-name kfhub-pdf-converter-role \
  --policy-arn arn:aws:iam::<ACCOUNT_ID>:policy/kfhub-pdf-converter-policy

# Note the role ARN: arn:aws:iam::<ACCOUNT_ID>:role/kfhub-pdf-converter-role
```

---

### STEP 5 – Update ConfigMap and ServiceAccount with Your Values

In `openshift/configmap.yaml`, replace the placeholders:
```yaml
AWS_REGION: "us-east-1"                          # ← your AWS region
ASPOSE_LICENSE_SECRET_ARN: "arn:aws:secretsmanager:us-east-1:123456789012:secret:kfhub/aspose-license-AbCdEf"
```

In `openshift/serviceaccount.yaml`, replace the placeholder:
```yaml
eks.amazonaws.com/role-arn: "arn:aws:iam::123456789012:role/kfhub-pdf-converter-role"
```

In `openshift/deployment.yaml`, replace `<YOUR_PROJECT>` with your OpenShift project name:
```yaml
image: image-registry.openshift-image-registry.svc:5000/kfhub/kfhub-pdf-converter:latest
```

---

### STEP 6 – Apply All OpenShift Manifests

```bash
oc project <YOUR_PROJECT>

oc apply -f openshift/serviceaccount.yaml
oc apply -f openshift/configmap.yaml
oc apply -f openshift/imagestream.yaml
oc apply -f openshift/buildconfig.yaml
```

---

### STEP 7 – Build the Image

```bash
# Upload local source, build the Docker image inside OpenShift
oc start-build kfhub-pdf-converter --from-dir=. --follow
```

---

### STEP 8 – Deploy

```bash
oc apply -f openshift/service.yaml
oc apply -f openshift/deployment.yaml
oc apply -f openshift/route.yaml
```

---

### STEP 9 – Verify

```bash
# Check pod is running
oc get pods -l app=kfhub-pdf-converter

# Watch startup logs – you should see the AWS SM license fetch
oc logs -l app=kfhub-pdf-converter --follow

# Expected log lines:
# [license] Fetching Aspose license from AWS Secrets Manager (arn:aws:...) ...
# [license] License written to /tmp/Aspose.PDF.NET.lic
# [server] KFHub PDF Converter listening on port 3000

# Get the public route URL
ROUTE=$(oc get route kfhub-pdf-converter -o jsonpath='{.spec.host}')
echo "Service URL: https://$ROUTE"

# Health check
curl -k https://$ROUTE/health
# Expected: {"status":"ok"}
```

---

### STEP 10 – Test a Conversion

```bash
ROUTE=$(oc get route kfhub-pdf-converter -o jsonpath='{.spec.host}')

curl -k -X POST https://$ROUTE/convertPdf \
     -H "Content-Type: application/json" \
     -d '{"pdfS3Url":"https://your-s3-bucket.s3.amazonaws.com/sample.pdf"}'
```

Expected response:
```json
{
  "pdf": "https://your-s3-bucket.s3.amazonaws.com/sample.pdf",
  "data": "<base64-encoded-docx-content>"
}
```

---

## Troubleshooting

| Symptom | Likely Cause | Fix |
|---|---|---|
| `[startup] FATAL – could not fetch Aspose license` | IAM role or trust policy misconfigured | Re-check OIDC provider URL and namespace in trust policy |
| `CredentialsProviderError` in logs | ServiceAccount annotation missing or wrong role ARN | Check `serviceaccount.yaml` annotation and re-apply |
| `Permission denied` on binary | `chmod +x` missing | Confirm Dockerfile has `RUN chmod +x ...` |
| Fonts missing / garbled DOCX | MS Core Fonts not installed | Confirm `ttf-mscorefonts-installer` in Docker image |
| `ENOENT` on temp file | `/tmp` not writable | Confirm `emptyDir` volume mounted at `/tmp` in deployment |
| Pod CrashLoopBackOff | License not found, missing lib | `oc logs <pod>` – check `[license]` lines |
| `AccessDeniedException` from AWS SM | IAM policy scope too narrow | Ensure secret ARN suffix wildcard `*` is in policy |

---

## API Reference

### `GET /health`
Returns `{"status":"ok"}` — used by liveness and readiness probes.

### `POST /convertPdf`
| Field | Type | Description |
|---|---|---|
| `pdfS3Url` | `string` | Pre-signed or public S3 URL of the PDF to convert |

**Response:**
```json
{
  "pdf": "<original-url>",
  "data": "<base64-encoded-docx>"
}
```
