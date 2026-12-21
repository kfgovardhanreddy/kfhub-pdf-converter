# Platform Team Prerequisites

> These items must be completed by the **platform/infra team** before the first deployment.
> Application team (kfgovardhanreddy) handles everything else.

---

## OpenShift Cluster Details (from kfone-common)

| Env | Cluster API URL | Runner Label |
|-----|----------------|-------------|
| dev | `https://api.app01.dev-use1.int-kfone.com:6443` | `dev-use1-app` |
| qa1 | `https://api.app03.qa1-use1.int-kfone.com:6443` | `qa1-use1-app` |
| stg | `https://api.app02.stg-use1.int-kfone.com:6443` | `stg-use1-app` |
| prd | `https://api.app01.prd-use1.int-kfone.com:6443` | `prd-use1-app` |

---

## Checklist — Required Before First Deploy (DEV)

### 1. Create OpenShift Namespace
```bash
# On DEV cluster (api.app01.dev-use1.int-kfone.com)
oc new-project kfone-pdf-doc-converter \
  --description="KFHub PDF to DOCX converter service" \
  --display-name="KFHub PDF Converter"
```

### 2. Grant OC Token Service Account Edit Permissions
The `DEV_USE1_OC_APP1_TOKEN` service account needs `edit` role in the new namespace:
```bash
# Find which service account the token belongs to, then:
oc policy add-role-to-user edit \
  system:serviceaccount:<token-sa-namespace>:<token-sa-name> \
  -n kfone-pdf-doc-converter
```

### 3. Confirm OIDC Provider is Registered for ROSA Cluster
IRSA (IAM Roles for Service Accounts) requires the ROSA cluster OIDC provider
to be registered in AWS IAM:
```bash
# Verify OIDC provider exists
aws iam list-open-id-connect-providers \
  --query 'OpenIDConnectProviderList[*].Arn'
# Should show: arn:aws:iam::011528287407:oidc-provider/app01-oidc.s3.us-east-1.amazonaws.com
```

### 4. Confirm Internet Access from Build Pods
Our Dockerfile pulls from public registries during `oc start-build`.
Confirm the build pod has outbound internet access (or Artifactory proxy) for:
- `mcr.microsoft.com` → .NET SDK 3.1 base image
- `registry-1.docker.io` → `node:18-bullseye-slim` base image
- `packages.microsoft.com` → .NET 3.1 runtime (apt)
- `nuget.org` → `Aspose.PDF 21.6.0` NuGet package
- `downloads.sourceforge.net` → MS Core Fonts

> If internet is blocked, ask us to push base images to Artifactory and update Dockerfile.

### 5. SCC (Security Context Constraint) — verify `restricted` works
Our pod runs as `runAsNonRoot: true` with UID 1000 (node user). The default
`restricted` SCC should work. Confirm:
```bash
oc get scc restricted -o yaml | grep "runAsUser"
# Should allow: MustRunAsNonRoot or RunAsAny
```

---

## Checklist — Required Before Each New Environment

Repeat steps 1–5 for each environment (qa1, stg, prd) before deploying there.

| Step | DEV | QA1 | STG | PRD |
|------|-----|-----|-----|-----|
| Namespace created | ☐ | ☐ | ☐ | ☐ |
| RBAC granted | ☐ | ☐ | ☐ | ☐ |
| OIDC provider registered | ☐ | ☐ | ☐ | ☐ |
| Internet/proxy access confirmed | ☐ | ☐ | ☐ | ☐ |
| SCC confirmed | ☐ | ☐ | ☐ | ☐ |

---

## What the Application Team Handles (no platform team needed)

- AWS IAM role + policy + Secrets Manager setup → `scripts/aws-setup.sh`
- OpenShift manifests (SA, ConfigMap, Deployment, Service, Route) → `openshift/` + `iac/`
- GitHub Actions workflows → `.github/workflows/`
- Image build and push → `oc start-build` (builds inside OpenShift)

---

## Existing Namespace Pattern (for reference)

Other kfone apps in the cluster:

| App | Namespace |
|-----|-----------|
| kfone-architect | `kfone-architect` |
| kfone-hub | `kfone-hub` |
| kfone-core-service | `core` |
| kfone-iam-service | `iam` |
| kfone-pay-reports | `kfone-pay-reports` |
| **kfhub-pdf-converter** | **`kfone-pdf-doc-converter`** ← new |
