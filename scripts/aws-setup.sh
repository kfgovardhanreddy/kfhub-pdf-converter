#!/usr/bin/env bash
# =============================================================
# aws-setup.sh
# Automates all AWS prerequisites for the KFHub PDF Converter:
#   1. Store Aspose license → AWS Secrets Manager
#   2. Create IAM permissions policy
#   3. Create IAM role with OIDC trust policy (IRSA)
#   4. Attach policy to role
#   5. Patch openshift/configmap.yaml and serviceaccount.yaml
#      with the real ARNs
#
# Usage:  bash scripts/aws-setup.sh
# Safe to re-run – all steps are idempotent.
# =============================================================
set -euo pipefail

# ── Colours ──────────────────────────────────────────────────
BLUE='\033[0;34m'; GREEN='\033[0;32m'
YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
log()   { echo -e "${BLUE}[aws-setup]${NC} $*"; }
ok()    { echo -e "${GREEN}[    ok   ]${NC} $*"; }
warn()  { echo -e "${YELLOW}[  warn  ]${NC} $*"; }
die()   { echo -e "${RED}[  error ]${NC} $*" >&2; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"

# sed -i behaves differently on macOS vs Linux
SED_I=(-i '')
[[ "$(uname)" == "Linux" ]] && SED_I=(-i)

# ── 0. Prerequisites ─────────────────────────────────────────
log "Checking prerequisites..."
for cmd in aws oc; do
  command -v "$cmd" &>/dev/null || die "'$cmd' CLI not found. Please install it."
done
aws sts get-caller-identity &>/dev/null || die "AWS CLI not authenticated. Run 'aws configure' or set AWS env vars."
oc whoami &>/dev/null              || die "Not logged in to OpenShift. Run 'oc login ...' first."
ok "aws + oc CLIs ready"

# ── 1. Auto-detect values ────────────────────────────────────
log "Detecting environment values..."

ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
REGION=$(aws configure get region 2>/dev/null || echo "us-east-1")
NAMESPACE=$(oc project --short 2>/dev/null)
OIDC_ISSUER=$(oc get authentication cluster \
                -o jsonpath='{.spec.serviceAccountIssuer}' 2>/dev/null)
OIDC_PROVIDER="${OIDC_ISSUER#https://}"   # strip the https:// prefix

LIC_FILE="${ROOT_DIR}/App/Aspose.PDF.NET.lic"
SECRET_NAME="kfhub/aspose-license"
POLICY_NAME="kfhub-pdf-converter-policy"
ROLE_NAME="kfhub-pdf-converter-role"
SA_NAME="kfhub-pdf-converter"

[[ -f "$LIC_FILE" ]] || die "License file not found: $LIC_FILE"
[[ -n "$NAMESPACE" ]]     || die "Could not detect OpenShift namespace. Are you logged in and in the right project?"
[[ -n "$OIDC_PROVIDER" ]] || die "Could not detect OIDC issuer from cluster. Is the cluster reachable?"

echo ""
echo "  ┌─────────────────────────────────────────────────────┐"
echo "  │  Detected configuration                             │"
printf "  │  %-20s %s\n" "Account ID:"    "$ACCOUNT_ID │"
printf "  │  %-20s %s\n" "Region:"        "$REGION │"
printf "  │  %-20s %s\n" "Namespace:"     "$NAMESPACE │"
printf "  │  %-20s %s\n" "OIDC Provider:" "$OIDC_PROVIDER │"
echo "  └─────────────────────────────────────────────────────┘"
echo ""

# ── 2. AWS Secrets Manager – store Aspose license ───────────
log "Step 1/4 → Storing Aspose license in AWS Secrets Manager..."

if aws secretsmanager describe-secret \
     --secret-id "$SECRET_NAME" \
     --region "$REGION" &>/dev/null; then
  warn "Secret '$SECRET_NAME' already exists – updating value."
  aws secretsmanager put-secret-value \
    --secret-id "$SECRET_NAME" \
    --secret-string file://"$LIC_FILE" \
    --region "$REGION" > /dev/null
  SECRET_ARN=$(aws secretsmanager describe-secret \
    --secret-id "$SECRET_NAME" \
    --region "$REGION" \
    --query ARN --output text)
else
  SECRET_ARN=$(aws secretsmanager create-secret \
    --name "$SECRET_NAME" \
    --description "Aspose.PDF.NET license for KFHub PDF→DOCX converter" \
    --secret-string file://"$LIC_FILE" \
    --region "$REGION" \
    --query ARN --output text)
fi
ok "Secret ARN: $SECRET_ARN"

# ── 3. IAM Permissions Policy ────────────────────────────────
log "Step 2/4 → Creating IAM permissions policy..."

POLICY_ARN="arn:aws:iam::${ACCOUNT_ID}:policy/${POLICY_NAME}"
POLICY_DOC=$(cat <<POLICY
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "AllowAsposeSecretRead",
      "Effect": "Allow",
      "Action": [
        "secretsmanager:GetSecretValue",
        "secretsmanager:DescribeSecret"
      ],
      "Resource": "${SECRET_ARN}"
    }
  ]
}
POLICY
)

if aws iam get-policy --policy-arn "$POLICY_ARN" &>/dev/null; then
  warn "Policy '$POLICY_NAME' already exists – skipping creation."
else
  POLICY_ARN=$(aws iam create-policy \
    --policy-name "$POLICY_NAME" \
    --policy-document "$POLICY_DOC" \
    --query Policy.Arn --output text)
  ok "Policy created: $POLICY_ARN"
fi

# ── 4. IAM Role with OIDC Trust Policy (IRSA) ────────────────
log "Step 3/4 → Creating IAM role with OIDC trust policy..."

ROLE_ARN="arn:aws:iam::${ACCOUNT_ID}:role/${ROLE_NAME}"
TRUST_POLICY=$(cat <<TRUST
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Federated": "arn:aws:iam::${ACCOUNT_ID}:oidc-provider/${OIDC_PROVIDER}"
      },
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Condition": {
        "StringEquals": {
          "${OIDC_PROVIDER}:sub": "system:serviceaccount:${NAMESPACE}:${SA_NAME}",
          "${OIDC_PROVIDER}:aud": "sts.amazonaws.com"
        }
      }
    }
  ]
}
TRUST
)

if aws iam get-role --role-name "$ROLE_NAME" &>/dev/null; then
  warn "Role '$ROLE_NAME' already exists – updating trust policy."
  aws iam update-assume-role-policy \
    --role-name "$ROLE_NAME" \
    --policy-document "$TRUST_POLICY" > /dev/null
  ok "Trust policy updated."
else
  ROLE_ARN=$(aws iam create-role \
    --role-name "$ROLE_NAME" \
    --assume-role-policy-document "$TRUST_POLICY" \
    --query Role.Arn --output text)
  ok "Role created: $ROLE_ARN"
fi

# ── 5. Attach policy to role ─────────────────────────────────
log "Step 4/4 → Attaching policy to role..."
aws iam attach-role-policy \
  --role-name "$ROLE_NAME" \
  --policy-arn "$POLICY_ARN" 2>/dev/null \
  && ok "Policy attached." \
  || warn "Policy may already be attached – continuing."

# ── 6. Patch OpenShift manifests with real ARNs ──────────────
log "Patching openshift/ YAML files with real ARNs..."

# configmap.yaml – update ASPOSE_LICENSE_SECRET_ARN
sed "${SED_I[@]}" \
  "s|  ASPOSE_LICENSE_SECRET_ARN:.*|  ASPOSE_LICENSE_SECRET_ARN: \"${SECRET_ARN}\"|" \
  "${ROOT_DIR}/openshift/configmap.yaml"
ok "configmap.yaml updated."

# serviceaccount.yaml – update eks.amazonaws.com/role-arn
sed "${SED_I[@]}" \
  "s|    eks.amazonaws.com/role-arn:.*|    eks.amazonaws.com/role-arn: \"${ROLE_ARN}\"|" \
  "${ROOT_DIR}/openshift/serviceaccount.yaml"
ok "serviceaccount.yaml updated."

# iam-policy.json – overwrite with exact secret ARN (no wildcard needed now)
cat > "${ROOT_DIR}/openshift/aws/iam-policy.json" <<POLICY_FILE
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "AllowAsposeSecretRead",
      "Effect": "Allow",
      "Action": [
        "secretsmanager:GetSecretValue",
        "secretsmanager:DescribeSecret"
      ],
      "Resource": "${SECRET_ARN}"
    }
  ]
}
POLICY_FILE

# iam-trust-policy.json – overwrite with resolved values
cat > "${ROOT_DIR}/openshift/aws/iam-trust-policy.json" <<TRUST_FILE
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Federated": "arn:aws:iam::${ACCOUNT_ID}:oidc-provider/${OIDC_PROVIDER}"
      },
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Condition": {
        "StringEquals": {
          "${OIDC_PROVIDER}:sub": "system:serviceaccount:${NAMESPACE}:${SA_NAME}",
          "${OIDC_PROVIDER}:aud": "sts.amazonaws.com"
        }
      }
    }
  ]
}
TRUST_FILE
ok "openshift/aws/*.json updated."

# ── 7. Commit updated files ──────────────────────────────────
log "Committing updated manifests to git..."
cd "$ROOT_DIR"
git add openshift/configmap.yaml \
        openshift/serviceaccount.yaml \
        openshift/aws/iam-policy.json \
        openshift/aws/iam-trust-policy.json

if git diff --cached --quiet; then
  warn "No changes to commit (manifests already up to date)."
else
  git commit -m "chore: apply real AWS ARNs from aws-setup.sh

  Secret ARN : ${SECRET_ARN}
  Policy ARN : ${POLICY_ARN}
  Role ARN   : ${ROLE_ARN}
  OIDC       : ${OIDC_PROVIDER}
  Namespace  : ${NAMESPACE}
  "
  git push origin "$(git rev-parse --abbrev-ref HEAD)"
  ok "Changes committed and pushed."
fi

# ── Summary ──────────────────────────────────────────────────
echo ""
echo "════════════════════════════════════════════════════════"
echo "  ✅  AWS Setup Complete"
echo "════════════════════════════════════════════════════════"
echo "  Secret ARN  : ${SECRET_ARN}"
echo "  Policy ARN  : ${POLICY_ARN}"
echo "  Role ARN    : ${ROLE_ARN}"
echo ""
echo "  Next step: bash scripts/openshift-deploy.sh"
echo "════════════════════════════════════════════════════════"
