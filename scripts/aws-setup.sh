#!/usr/bin/env bash
# =============================================================
# aws-setup.sh  –  ONE-TIME AWS IAM setup per environment
# =============================================================
# Run this ONCE per environment. After that, use the GitHub
# Actions "Deploy" workflow for all deployments.
#
# Creates:
#   1. AWS Secrets Manager secret  (kfhub/aspose-license)
#   2. IAM policy                  (kfhub-pdf-converter-policy)
#   3. IAM role + OIDC trust       (kfhub-pdf-converter-role)
#   4. Patches iac/<ENV>/ YAML files with real ARNs
#
# Usage:
#   ENV=dev ./scripts/aws-setup.sh
#   ENV=qa1 ./scripts/aws-setup.sh
# =============================================================
set -euo pipefail

ENV="${ENV:-dev}"
AWS_ACCOUNT_ID="${AWS_ACCOUNT_ID:-$(aws sts get-caller-identity --query Account --output text)}"
AWS_REGION="${AWS_REGION:-us-east-1}"
NAMESPACE="${NAMESPACE:-kfone-pdf-doc-converter}"
SERVICE_ACCOUNT="${SERVICE_ACCOUNT:-kfhub-pdf-converter}"
SECRET_NAME="kfhub/aspose-license"
POLICY_NAME="kfhub-pdf-converter-policy"
ROLE_NAME="kfhub-pdf-converter-role-${ENV}"
LIC_FILE="${LIC_FILE:-App/Aspose.PDF.NET.lic}"
IAC_DIR="iac/${ENV}"

# Auto-detect OIDC provider for the env cluster
OIDC_PROVIDER="${OIDC_PROVIDER:-$(aws iam list-open-id-connect-providers \
  --query 'OpenIDConnectProviderList[*].Arn' --output text \
  | tr '\t' '\n' | grep -i "app01\|rosa\|${ENV}\|oidc" | head -1 \
  | sed "s|arn:aws:iam::${AWS_ACCOUNT_ID}:oidc-provider/||")}"

echo "========================================================"
echo " kfhub-pdf-converter AWS Setup  [ENV: ${ENV}]"
echo "========================================================"
echo " Account  : ${AWS_ACCOUNT_ID}"
echo " Region   : ${AWS_REGION}"
echo " IAC dir  : ${IAC_DIR}"
echo " OIDC     : ${OIDC_PROVIDER}"
echo "========================================================"

# ── 1. Secrets Manager secret ──────────────────────────────────
echo ""
echo "[1/3] Secrets Manager secret: ${SECRET_NAME}"
if [ ! -f "${LIC_FILE}" ]; then
  echo "ERROR: ${LIC_FILE} not found. Put Aspose.PDF.NET.lic in App/ first."
  exit 1
fi
SECRET_ARN=$(aws secretsmanager describe-secret \
  --secret-id "${SECRET_NAME}" --region "${AWS_REGION}" \
  --query 'ARN' --output text 2>/dev/null || echo "")
if [ -z "${SECRET_ARN}" ]; then
  SECRET_ARN=$(aws secretsmanager create-secret \
    --name "${SECRET_NAME}" \
    --description "Aspose.PDF.NET license for kfhub-pdf-converter" \
    --secret-string file://"${LIC_FILE}" \
    --region "${AWS_REGION}" --query 'ARN' --output text)
  echo "    Created : ${SECRET_ARN}"
else
  aws secretsmanager put-secret-value \
    --secret-id "${SECRET_NAME}" --secret-string file://"${LIC_FILE}" \
    --region "${AWS_REGION}" > /dev/null
  echo "    Updated : ${SECRET_ARN}"
fi

# ── 2. IAM policy ──────────────────────────────────────────────
echo ""
echo "[2/3] IAM policy: ${POLICY_NAME}"
POLICY_DOC=$(sed "s|011528287407|${AWS_ACCOUNT_ID}|g; s|us-east-1|${AWS_REGION}|g" \
  "${IAC_DIR}/iam-policy.json")
POLICY_ARN="arn:aws:iam::${AWS_ACCOUNT_ID}:policy/${POLICY_NAME}"
if aws iam get-policy --policy-arn "${POLICY_ARN}" &>/dev/null; then
  aws iam create-policy-version --policy-arn "${POLICY_ARN}" \
    --policy-document "${POLICY_DOC}" --set-as-default > /dev/null
  echo "    Updated : ${POLICY_ARN}"
else
  POLICY_ARN=$(aws iam create-policy --policy-name "${POLICY_NAME}" \
    --policy-document "${POLICY_DOC}" --query 'Policy.Arn' --output text)
  echo "    Created : ${POLICY_ARN}"
fi

# ── 3. IAM role + trust policy ─────────────────────────────────
echo ""
echo "[3/3] IAM role: ${ROLE_NAME}"
TRUST_DOC=$(sed \
  "s|011528287407|${AWS_ACCOUNT_ID}|g; \
   s|app01-oidc.s3.us-east-1.amazonaws.com|${OIDC_PROVIDER}|g; \
   s|kfone-pdf-doc-converter|${NAMESPACE}|g; \
   s|kfhub-pdf-converter|${SERVICE_ACCOUNT}|g" \
  "${IAC_DIR}/iam-trust-policy.json")
ROLE_ARN="arn:aws:iam::${AWS_ACCOUNT_ID}:role/${ROLE_NAME}"
if aws iam get-role --role-name "${ROLE_NAME}" &>/dev/null; then
  aws iam update-assume-role-policy --role-name "${ROLE_NAME}" \
    --policy-document "${TRUST_DOC}" > /dev/null
  echo "    Updated : ${ROLE_ARN}"
else
  ROLE_ARN=$(aws iam create-role --role-name "${ROLE_NAME}" \
    --assume-role-policy-document "${TRUST_DOC}" \
    --description "IRSA role for kfhub-pdf-converter [${ENV}]" \
    --query 'Role.Arn' --output text)
  echo "    Created : ${ROLE_ARN}"
fi
aws iam attach-role-policy --role-name "${ROLE_NAME}" \
  --policy-arn "${POLICY_ARN}" 2>/dev/null || true
echo "    Policy attached."

# ── Patch iac/<env>/ YAMLs with real ARNs ─────────────────────
echo ""
echo "[patch] Updating ${IAC_DIR}/serviceaccount.yaml..."
sed -i.bak "s|arn:aws:iam::[0-9]*:role/kfhub-pdf-converter-role[^ \"]*|${ROLE_ARN}|g" \
  "${IAC_DIR}/serviceaccount.yaml" && rm -f "${IAC_DIR}/serviceaccount.yaml.bak"

echo "[patch] Updating ${IAC_DIR}/configmap.yaml..."
sed -i.bak "s|arn:aws:secretsmanager:[^:]*:[0-9]*:secret:kfhub/aspose-license[^ \"]*|${SECRET_ARN}|g" \
  "${IAC_DIR}/configmap.yaml" && rm -f "${IAC_DIR}/configmap.yaml.bak"

echo ""
echo "========================================================"
echo " AWS setup complete for ENV: ${ENV}"
echo "========================================================"
echo " Role ARN  : ${ROLE_ARN}"
echo " Secret ARN: ${SECRET_ARN}"
echo ""
echo " Commit the patched files:"
echo "   git add iac/${ENV}/"
echo "   git commit -m \"chore(${ENV}): update IRSA + SM ARNs\""
echo "   git push haygroup develop"
echo "========================================================"
