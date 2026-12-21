# Deployment Runbook — kfhub-pdf-converter

> **Environments:** dev → qa1 → stg → prd  
> **Cluster:** ROSA on AWS (`*.int-kfone.com`)  
> **Namespace:** `kfone-pdf-doc-converter`

---

## Pre-Flight Checklist

Before running anything, confirm all of these:

- [ ] `App/Aspose.PDF.NET.lic` file is present locally (never committed to git)
- [ ] AWS CLI is configured: `aws sts get-caller-identity`
- [ ] `oc` CLI is installed: `oc version`
- [ ] OpenShift token obtained (see below)
- [ ] You are on the `develop` branch with latest code pulled

---

## How to Get the OpenShift Token

```bash
# Option A — Web Console (recommended)
# 1. Go to: https://console-openshift-console.apps.app01.dev-use1.int-kfone.com
# 2. Login with HayGroup SSO
# 3. Click your name (top-right) → "Copy login command" → "Display Token"
# 4. Copy the token value

# Option B — GitHub Org Secret (service account token, ask infra team)
# Secret name: DEV_USE1_OC_APP1_TOKEN  (in HayGroup org secrets)
```

---

## FLOW 1 — Manual Deploy (run scripts locally)

### Step 1 — AWS Setup (one-time per environment)
```bash
# Sets up: Secrets Manager secret, IAM policy, IAM role with OIDC trust
./scripts/aws-setup.sh

# After it runs, commit the patched ARNs:
git add openshift/serviceaccount.yaml openshift/configmap.yaml
git commit -m "chore: update IRSA ARNs for dev"
git push haygroup develop
```

### Step 2 — Deploy to OpenShift
```bash
export OC_TOKEN=<paste-token-here>
export OC_SERVER=https://api.app01.dev-use1.int-kfone.com:6443

./scripts/openshift-deploy.sh
# → Applies all manifests, builds image (~3-5 min), waits for rollout, prints URL
```

### Step 3 — Test the API
```bash
./scripts/test-conversion.sh
# → Tests /health and POST /convertPdf, prints the route URL
```

### Step 4 — Update kfone-architect tfvars
After getting the route URL from Step 2 or 3:
```
File: HayGroup/kfone-architect  →  iac/variables/us-east-1/dev.tfvars
Line: URL_PDF2DOC_CONVERTER_API_BASE = "https://<route-host>"
```
> Raise a PR in `kfone-architect` for this change — do NOT merge to main directly.

---

## FLOW 2 — GitHub Actions (automated)

Trigger the workflow manually:
```
GitHub → HayGroup/kfhub-pdf-converter
  → Actions → "Deploy kfhub-pdf-converter to OpenShift"
  → Run workflow → Select environment (dev / qa1 / stg / prd)
```

The workflow will:
1. Configure AWS credentials via IRSA
2. Login to the correct OpenShift cluster
3. Apply all manifests
4. Build the image in OpenShift
5. Wait for rollout
6. Run health check
7. **Print the route URL** → update kfone-architect tfvars

**GitHub Secrets required** (already in HayGroup org):
| Secret | Used For |
|--------|----------|
| `DEV_USE1_OC_APP1_TOKEN` | oc login (DEV) |
| `DEV_USE1_APP_RUNNER_IAM_ROLE` | AWS credentials (DEV) |
| `QA1_USE1_OC_APP1_TOKEN` | oc login (QA1) |
| `QA1_USE1_APP_RUNNER_IAM_ROLE` | AWS credentials (QA1) |
| `STG_USE1_OC_APP1_TOKEN` | oc login (STG) |
| `STG_USE1_APP_RUNNER_IAM_ROLE` | AWS credentials (STG) |
| `PRD_USE1_OC_APP1_TOKEN` | oc login (PRD) |
| `PRD_USE1_APP_RUNNER_IAM_ROLE` | AWS credentials (PRD) |

---

## Environment-Specific Values

| Env | OC API Server | AWS Region |
|-----|--------------|------------|
| dev | `https://api.app01.dev-use1.int-kfone.com:6443` | us-east-1 |
| qa1 | `https://api.app01.qa1-use1.int-kfone.com:6443` | us-east-1 |
| stg | `https://api.app01.stg-use1.int-kfone.com:6443` | us-east-1 |
| prd | `https://api.app01.prd-use1.int-kfone.com:6443` | us-east-1 |

---

## Post-Deployment: kfone-architect Update

The kfone apps read the PDF converter URL from AppConfig, which is populated via Terraform tfvars.

**Files to update in `HayGroup/kfone-architect`:**

| Env | File |
|-----|------|
| dev | `iac/variables/us-east-1/dev.tfvars` → line ~65 |
| qa1 | `iac/variables/us-east-1/qa1.tfvars` |
| stg | `iac/variables/us-east-1/stg.tfvars` |
| prd | `iac/variables/us-east-1/prd.tfvars` |

**Value to set:**
```hcl
URL_PDF2DOC_CONVERTER_API_BASE = "https://<kfhub-pdf-converter-route-host>"
```

> The route host is printed at the end of the deploy script / GitHub Actions workflow.  
> Pattern: `kfhub-pdf-converter-kfone-pdf-doc-converter.apps.app01.<env>-use1.int-kfone.com`

---

## Troubleshooting

```bash
# View pod logs
oc logs -l app=kfhub-pdf-converter -n kfone-pdf-doc-converter --tail=50

# Check pod status
oc get pods -n kfone-pdf-doc-converter

# Check if license was fetched from AWS SM
oc logs -l app=kfhub-pdf-converter -n kfone-pdf-doc-converter | grep "\[license\]"
# Expected:
# [license] Fetching Aspose license from AWS Secrets Manager...
# [license] License written to: /tmp/Aspose.PDF.NET.lic

# Check events (errors)
oc get events -n kfone-pdf-doc-converter --sort-by=.lastTimestamp | tail -20

# Re-trigger a rollout
oc rollout restart deployment/kfhub-pdf-converter -n kfone-pdf-doc-converter
```

| Symptom | Fix |
|---------|-----|
| `FATAL: could not fetch Aspose license` | IAM role/trust policy wrong — re-run `aws-setup.sh` |
| `CredentialsProviderError` | ServiceAccount annotation wrong — check `serviceaccount.yaml` |
| `AccessDeniedException` from AWS SM | IAM policy scope too narrow — check `iam-policy.json` |
| Pod stuck in `Pending` | Resource limits too high — reduce `requests.cpu/memory` in `deployment.yaml` |
| `/health` returns 503 | Pod not ready — check `oc logs` for startup errors |
| Build fails | Check `oc get builds -n kfone-pdf-doc-converter` for error |
