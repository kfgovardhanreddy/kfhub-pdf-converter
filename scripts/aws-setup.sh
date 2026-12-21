#!/usr/bin/env bash
# =============================================================
# aws-setup.sh  –  One-time AWS setup for kfhub-pdf-converter
# =============================================================
# Creates:
#   1. AWS Secrets Manager secret  (kfhub/aspose-license)
#   2. IAM policy                  (kfhub-pdf-converter-policy)
#   3. IAM role with trust policy  (kfhub-pdf-converter-role)
#
# Prerequisites:
#   - AWS CLI configured (or running on EC2/Cloud9 with admin role)
#   - App/Aspose.PDF.NET.lic file present locally
#   - OIDC provider already registered for your ROSA cluster
#
# Usage:
#   chmod +x scripts/aws-setup.sh
#   ./scripts/aws-setup.sh
# =============================================================
set -euo pipefail

# ── Config ────────────────────────────────────────────────────
AWS_ACCOUNT_ID="${AWS_ACCOUNT_ID:-$(aws sts get-caller-identity --query Account --output text)}"
AWS_REGION="${AWS_REGION:-us-east-1}"
NAMESPACE="${NAMESPACE:-kfone-pdf-doc-converter}"
SERVICE_ACCOUNT="${SERVICE_ACCOUNT:-kfhub-pdf-converter}"
SECRET_NAME="kfhub/aspose-license"
POLICY_NAME="kfhub-pdf-converter-policy"
ROLE_NAME="kfhub-pdf-converter-role"
LIC_FILE="${LIC_FILE:-App/Aspose.PDF.NET.lic}"

# Auto-detect OIDC provider (first one that matches app01-oidc pattern)
OIDC_PROVIDER="${OIDC_PROVIDER:-$(aws iam list-open-id-connect-providers \
  --query 'OpenIDConnectProviderList[*].Arn' --output text \
  | tr '\t' '\n' | grep -i 'app01\|rosa\|oidc' | head -1 \
  | sed "s|arn:aws:iam::${AWS_ACCOUNT_ID}:oidc-provider/||")}"

echo "========================================================"
echo " kfhub-pdf-converter AWS Setup"
echo "========================================================"
echo " Account  : ${AWS_ACCOUNT_ID}"
echo " Region   : ${AWS_REGION}"
echo " Namespace: ${NAMESPACE}"
echo " SA       : ${SERVICE_ACCOUNT}"
echo " OIDC     : ${OIDC_PROVIDER}"
echo "========================================================"

# ── 1. Create / update Secrets Manager secret ─────────────────
echo ""
echo "[1/3] Creating Secrets Manager secret: ${SECRET_NAME}"

if [ ! -f "${LIC_FILE}" ]; then
  echo "ERROR: License file not found at ${LIC_FILE}"
  echo "       Put Aspose.PDF.NET.lic in App/ and re-run."
  exit 1
fi

SECRET_ARN=$(aws secretsmanager describe-secret \
  --secret-id "${SECRET_NAME}" \
  --region "${AWS_REGION}" \
  --query 'ARN' --output text 2>/dev/null || true)

if [ -z "${SECRET_ARN}" ]; then
  SECRET_ARN=$(aws secretsmanager create-secret \
    --name "${SECRET_NAME}" \
    --description "Aspose.PDF.NET license for kfhub-pdf-converter" \
    --secret-string file://"${LIC_FILE}" \
    --region "${AWS_REGION}" \
    --query 'ARN' --output text)
  echo "    Created: ${SECRET_ARN}"
else
  aws secretsmanager put-secret-value \
    --secret-id "${SECRET_NAME}" \
    --secret-string file://"${LIC_FILE}" \
    --region "${AWS_REGION}" > /dev/null
  echo "    Updated: ${SECRET_ARN}"
fi

# ── 2. Create / update IAM policy ─────────────────────────────
echo ""
echo "[2/3] Creating IAM policy: ${POLICY_NAME}"

POLICY_DOC=$(cat openshift/aws/iam-policy.json \
  | sed "s|011528287407|${AWS_ACCOUNT_ID}|g" \
  | sed "s|us-east-1|${AWS_REGION}|g")

POLICY_ARN="arn:aws:iam::${AWS_ACCOUNT_ID}:policy/${POLICY_NAME}"

if aws iam get-policy --policy-arn "${POLICY_ARN}" &>/dev/null; then
  aws iam create-policy-version \
    --policy-arn "${POLICY_ARN}" \
    --policy-document "${POLICY_DOC}" \
    --set-as-default > /dev/null
  echo "    Updated: ${POLICY_ARN}"
else
  POLICY_ARN=$(aws iam create-policy \
    --policy-name "${POLICY_NAME}" \
    --policy-document "${POLICY_DOC}" \
    --query 'Policy.Arn' --output text)
  echo "    Created: ${POLICY_ARN}"
fi

# ── 3. Create / update IAM role with trust policy ─────────────
echo ""
echo "[3/3] Creating IAM role: ${ROLE_NAME}"

TRUST_DOC=$(cat openshift/aws/iam-trust-policy.json \
  | sed "s|011528287407|${AWS_ACCOUNT_ID}|g" \
  | sed "s|app01-oidc.s3.us-east-1.amazonaws.com|${OIDC_PROVIDER}|g" \
  | sed "s|kfone-pdf-doc-converter|${NAMESPACE}|g" \
  | sed "s|kfhub-pdf-converter|${SERVICE_ACCOUNT}|g")

ROLE_ARN="arn:aws:iam::${AWS_ACCOUNT_ID}:role/${ROLE_NAME}"

if aws iam get-role --role-name "${ROLE_NAME}" &>/dev/null; then
  aws iam update-assume-role-policy \
    --role-name "${ROLE_NAME}" \
    --policy-document "${TRUST_DOC}" > /dev/null
  echo "    Updated trust policy on: ${ROLE_ARN}"
else
  ROLE_ARN=$(aws iam create-role \
    --role-name "${ROLE_NAME}" \
    --assume-role-policy-document "${TRUST_DOC}" \
    --description "IRSA role for kfhub-pdf-converter to read Aspose license" \
    --query 'Role.Arn' --output text)
  echo "    Created: ${ROLE_ARN}"
fi

aws iam attach-role-policy \
  --role-name "${ROLE_NAME}" \
  --policy-arn "${POLICY_ARN}" 2>/dev/null || true
echo "    Policy attached."

# ── Patch YAMLs with real ARNs ────────────────────────────────
echo ""
echo "[patch] Updating openshift/serviceaccount.yaml with role ARN..."
sed -i.bak "s|arn:aws:iam::[0-9]*:role/kfhub-pdf-converter-role|${ROLE_ARN}|g" \
  openshift/serviceaccount.yaml && rm -f openshift/serviceaccount.yaml.bak

echo "[patch] Updating openshift/configmap.yaml with secret ARN..."
sed -i.bak "s|arn:aws:secretsmanager:[^:]*:[0-9]*:secret:kfhub/aspose-license[^ ]*|${SECRET_ARN}|g" \
  openshift/configmap.yaml && rm -f openshift/configmap.yaml.bak

echo ""
echo "========================================================"
echo " AWS setup complete!"
echo "========================================================"
echo ""
echo " Role ARN  : ${ROLE_ARN}"
echo " Secret ARN: ${SECRET_ARN}"
echo ""
echo " Next steps:"
echo "   git add openshift/serviceaccount.yaml openshift/configmap.yaml"
echo "   git commit -m 'chore: update IRSA role and secret ARNs'"
echo "   git push haygroup develop"
echo "   ./scripts/openshift-deploy.sh"
