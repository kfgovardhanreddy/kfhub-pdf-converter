# kfone-architect Changes After Deployment

> **DO NOT modify kfone-architect yet.**
> Update these files AFTER each environment is successfully deployed and tested.
> Raise a PR in `HayGroup/kfone-architect` for each change — never commit to main directly.

---

## What Needs to Change

All these files in `HayGroup/kfone-architect` point to the **old Windows Azure VM**.
After deploying the PDF converter to OpenShift, update each one with the new OpenShift route URL.

The new URL is printed at the end of every GitHub Actions deploy run:
```
URL_PDF2DOC_CONVERTER_API_BASE = "https://<route-printed-by-workflow>"
```

---

## Files to Update (by environment)

### DEV — `iac/variables/us-east-1/dev.tfvars` → line 65
```hcl
# CURRENT (Windows Azure VM — to be replaced):
URL_PDF2DOC_CONVERTER_API_BASE          = "http://devuse1phis01.haygroup.azure:3000"

# NEW (OpenShift route — update after DEV deploy):
URL_PDF2DOC_CONVERTER_API_BASE          = "https://kfhub-pdf-converter-kfone-pdf-doc-converter.apps.app01.dev-use1.int-kfone.com"
```

### QA1 — `iac/variables/us-east-1/qa1.tfvars` → line 66
```hcl
# CURRENT:
URL_PDF2DOC_CONVERTER_API_BASE          = "http://qa1use1phis01.haygroup.azure:3000"

# NEW (update after QA1 deploy):
URL_PDF2DOC_CONVERTER_API_BASE          = "https://kfhub-pdf-converter-kfone-pdf-doc-converter.apps.app01.qa1-use1.int-kfone.com"
```

### STG — `iac/variables/us-east-1/stg.tfvars` → line 67
```hcl
# CURRENT:
URL_PDF2DOC_CONVERTER_API_BASE          = "http://stguse1phis01.haygroup.azure:3000"

# NEW (update after STG deploy):
URL_PDF2DOC_CONVERTER_API_BASE          = "https://kfhub-pdf-converter-kfone-pdf-doc-converter.apps.app01.stg-use1.int-kfone.com"
```

### PRD (us-east-1) — `iac/variables/us-east-1/prd.tfvars` → line 66
```hcl
# CURRENT:
URL_PDF2DOC_CONVERTER_API_BASE          = "http://prduse1phis01.haygroup.azure:3000"

# NEW (update after PRD deploy):
URL_PDF2DOC_CONVERTER_API_BASE          = "https://kfhub-pdf-converter-kfone-pdf-doc-converter.apps.app01.prd-use1.int-kfone.com"
```

### PRD (us-west-2) — `iac/variables/us-west-2/prd.tfvars` → line 65
```hcl
# CURRENT (⚠️ BUG: points to us-east-1 host even though this is us-west-2):
URL_PDF2DOC_CONVERTER_API_BASE          = "http://prduse1phis01.haygroup.azure:3000"

# NEW (needs a separate OpenShift deploy to us-west-2 cluster first):
# URL_PDF2DOC_CONVERTER_API_BASE        = "https://kfhub-pdf-converter-kfone-pdf-doc-converter.apps.app01.prd-usw2.int-kfone.com"
# NOTE: Confirm the us-west-2 cluster URL before updating this.
```

### QA1 (us-west-2) — `iac/variables/us-west-2/qa1.tfvars` → line 64
```hcl
# CURRENT:
URL_PDF2DOC_CONVERTER_API_BASE          = "http://qa1usw2phis01.haygroup.azure:3000"

# NEW (needs separate deploy to us-west-2 cluster):
# URL_PDF2DOC_CONVERTER_API_BASE        = "https://kfhub-pdf-converter-kfone-pdf-doc-converter.apps.app01.qa1-usw2.int-kfone.com"
```

### PRD (eu-central-1) — `iac/variables/eu-central-1/prd.tfvars` → line 68
```hcl
# CURRENT:
URL_PDF2DOC_CONVERTER_API_BASE          = "http://prdeuc1phis01.haygroup.azure:3000"

# NEW (needs separate deploy to eu-central-1 cluster):
# URL_PDF2DOC_CONVERTER_API_BASE        = "https://kfhub-pdf-converter-kfone-pdf-doc-converter.apps.app01.prd-euc1.int-kfone.com"
```

### Default value — `iac/variable.tf` → line 222
```hcl
# CURRENT fallback default (used by sbx, eu-west-1):
variable "URL_PDF2DOC_CONVERTER_API_BASE" {
  type    = string
  default = "http://devuse1phis01.haygroup.azure:3000"   # ← old Windows host
}

# Leave this for now — update only if sbx/eu-west-1 also needs the converter.
```

---

## Deployment Order

Deploy and update kfone-architect one environment at a time:

```
1. Deploy DEV  → test → update dev.tfvars  → PR → merge → verify
2. Deploy QA1  → test → update qa1.tfvars  → PR → merge → verify
3. Deploy STG  → test → update stg.tfvars  → PR → merge → verify
4. Deploy PRD  → test → update prd.tfvars  → PR → merge → verify
```

---

## Route URL Pattern

OpenShift auto-generates the route host in this pattern:
```
kfhub-pdf-converter-kfone-pdf-doc-converter.apps.app01.<env>-<region>.int-kfone.com
```

The **exact URL is printed** at the end of every GitHub Actions deploy workflow run. Always use the
printed URL — do not guess from the pattern above.

---

## How kfone apps use this URL

```
kfone-architect tfvars
  → Terraform → AWS AppConfig
    → kfone-architect app reads at runtime:
      configService.get('URL_PDF2DOC_CONVERTER_API_BASE')
        → appends '/convertPdf'
          → POST https://<route>/convertPdf
```

No code changes needed in kfone-architect — only the tfvars value changes.

---

## Files NOT to change (yet)

| File | Reason |
|------|--------|
| `iac/variables/us-west-2/prd.tfvars` | Needs separate us-west-2 OpenShift deploy + bug fix |
| `iac/variables/us-west-2/qa1.tfvars` | Needs separate us-west-2 OpenShift deploy |
| `iac/variables/eu-central-1/prd.tfvars` | Needs separate eu-central-1 OpenShift deploy |
| `iac/variable.tf` line 222 | Leave default — sbx/eu-west-1 not in scope |
