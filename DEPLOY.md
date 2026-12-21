# Deployment Runbook — kfhub-pdf-converter

> **Environments:** dev → qa1 → stg → prd  
> **Cluster:** ROSA on AWS (`*.int-kfone.com`)  
> **Namespace:** `kfone-pdf-doc-converter`

---

## TL;DR — Click-to-Deploy Flow

```
One-time setup (admin, done ONCE per env):
  Step 1 → Run: ./scripts/add-license-to-github.sh
  Step 2 → GitHub Actions: "One-time AWS IAM Setup" → select env

Every deployment after that:
  GitHub Actions → "Deploy kfhub-pdf-converter to OpenShift"
                 → Run workflow → Select environment (dev/qa1/stg/prd)
                 → Done! (~5 min)
```

**No tokens. No manual steps. Zero credential handling.**

---

## One-Time Setup (admin only, done once per environment)

### Step 1 — Store License in GitHub Secrets
```bash
# Put App/Aspose.PDF.NET.lic in the folder first, then:
./scripts/add-license-to-github.sh

# This adds ASPOSE_LICENSE_B64 to HayGroup org secrets.
# GitHub UI: HayGroup → Settings → Secrets → Actions
```

### Step 2 — Create AWS IAM Role (GitHub Actions)
```
GitHub → HayGroup/kfhub-pdf-converter
  → Actions → "One-time AWS IAM Setup"
  → Run workflow → Select environment (e.g. dev)
  → Runs aws-setup.sh using INFRA_RUNNER_IAM_ROLE (admin)
  → Auto-commits patched ARNs back to develop branch
```

> You only run Steps 1 & 2 **once per environment**.  
> After that, the deploy workflow handles everything automatically.

---

## Every Deployment — Click the Button

```
GitHub → HayGroup/kfhub-pdf-converter
  → Actions → "Deploy kfhub-pdf-converter to OpenShift"
  → Run workflow → Select environment
```

**What happens automatically (no manual work):**

| Step | What it does | How it's automated |
|------|-------------|-------------------|
| 1 | Resolve cluster URL | Hardcoded per env in workflow |
| 2 | AWS login | `{ENV}_APP_RUNNER_IAM_ROLE` org secret |
| 3 | Ensure SM secret exists | Auto-creates from `ASPOSE_LICENSE_B64` org secret |
| 4 | OpenShift login | `{ENV}_OC_APP1_TOKEN` org secret |
| 5 | Apply all manifests | `oc apply -f openshift/` |
| 6 | Build image | `oc start-build --from-dir=.` |
| 7 | Deploy + rollout | `oc apply` + `oc rollout status` |
| 8 | Health check | `curl /health` |
| 9 | Print route URL | Printed in workflow output |

---

## After Deployment — Update kfone-architect

The workflow prints the route URL at the end. Use it to update tfvars in `kfone-architect`:

| Env | File |
|-----|------|
| dev | `iac/variables/us-east-1/dev.tfvars` → line ~65 |
| qa1 | `iac/variables/us-east-1/qa1.tfvars` |
| stg | `iac/variables/us-east-1/stg.tfvars` |
| prd | `iac/variables/us-east-1/prd.tfvars` |

```hcl
URL_PDF2DOC_CONVERTER_API_BASE = "https://<route-printed-by-workflow>"
```

> Raise a PR in `kfone-architect` for this change — do NOT merge to main directly.

---

## GitHub Org Secrets Required

All secrets live in **HayGroup org → Settings → Secrets → Actions**.

| Secret | Used by | Notes |
|--------|---------|-------|
| `ASPOSE_LICENSE_B64` | kfhub-pdf-converter-deploy.yml | Base64 of `Aspose.PDF.NET.lic` — add via `add-license-to-github.sh` |
| `DEV_USE1_OC_APP1_TOKEN` | kfhub-pdf-converter-deploy.yml | ✅ Already exists |
| `DEV_USE1_APP_RUNNER_IAM_ROLE` | kfhub-pdf-converter-deploy.yml | ✅ Already exists |
| `DEV_USE1_INFRA_RUNNER_IAM_ROLE` | kfhub-pdf-converter-iam-setup.yml | ✅ Already exists |
| `QA1_USE1_OC_APP1_TOKEN` | kfhub-pdf-converter-deploy.yml | Add when deploying to qa1 |
| `QA1_USE1_APP_RUNNER_IAM_ROLE` | kfhub-pdf-converter-deploy.yml | Add when deploying to qa1 |
| `STG_USE1_OC_APP1_TOKEN` | kfhub-pdf-converter-deploy.yml | Add when deploying to stg |
| `PRD_USE1_OC_APP1_TOKEN` | kfhub-pdf-converter-deploy.yml | Add when deploying to prd |

---

## Troubleshooting

```bash
# View pod logs
oc logs -l app=kfhub-pdf-converter -n kfone-pdf-doc-converter --tail=50

# Check license fetch
oc logs -l app=kfhub-pdf-converter -n kfone-pdf-doc-converter | grep "\[license\]"
# Expected lines:
# [license] Fetching Aspose license from AWS Secrets Manager...
# [license] License written to: /tmp/Aspose.PDF.NET.lic
# [server]  listening on port 3000

# Check pod/events
oc get pods -n kfone-pdf-doc-converter
oc get events -n kfone-pdf-doc-converter --sort-by=.lastTimestamp | tail -20

# Re-trigger rollout
oc rollout restart deployment/kfhub-pdf-converter -n kfone-pdf-doc-converter

# Manual API test (after deploy)
./scripts/test-conversion.sh
```

| Symptom | Likely Cause | Fix |
|---------|-------------|-----|
| `FATAL: could not fetch Aspose license` | IAM role wrong | Re-run `kfhub-pdf-converter-iam-setup.yml` workflow |
| `CredentialsProviderError` | SA annotation wrong | Check `serviceaccount.yaml` ARN |
| `AccessDeniedException` from SM | Policy too narrow | Re-run `kfhub-pdf-converter-iam-setup.yml` workflow |
| Build fails | Dockerfile issue | Check `oc get builds -n kfone-pdf-doc-converter` |
| Pod `Pending` | Resource limits | Reduce `requests` in `deployment.yaml` |
| `ASPOSE_LICENSE_B64 not found` | Secret not added | Run `add-license-to-github.sh` first |
