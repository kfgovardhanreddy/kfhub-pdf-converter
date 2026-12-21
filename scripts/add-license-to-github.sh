#!/usr/bin/env bash
# =============================================================
# add-license-to-github.sh  –  One-time setup
# =============================================================
# Stores Aspose.PDF.NET.lic as a GitHub org-level secret
# (ASPOSE_LICENSE_B64) so the deploy workflow can automatically
# upload it to AWS Secrets Manager on first run.
#
# Run this ONCE. After this, everything is click-to-deploy.
#
# Prerequisites:
#   - gh CLI installed and logged in (gh auth status)
#   - App/Aspose.PDF.NET.lic present locally
#
# Usage:
#   chmod +x scripts/add-license-to-github.sh
#   ./scripts/add-license-to-github.sh
# =============================================================
set -euo pipefail

LIC_FILE="${1:-App/Aspose.PDF.NET.lic}"
ORG="${ORG:-HayGroup}"

if [ ! -f "${LIC_FILE}" ]; then
  echo "ERROR: License file not found at ${LIC_FILE}"
  echo "       Put Aspose.PDF.NET.lic in App/ and re-run."
  exit 1
fi

echo "[1/2] Encoding license file..."
B64=$(base64 -i "${LIC_FILE}" | tr -d '\n')
echo "      Encoded ${#B64} base64 chars"

echo "[2/2] Uploading to GitHub org secrets..."
echo "${B64}" | gh secret set ASPOSE_LICENSE_B64 \
  --org "${ORG}" \
  --visibility all

echo ""
echo "========================================================"
echo " Done!"
echo "========================================================"
echo ""
echo " ASPOSE_LICENSE_B64 is now stored in:"
echo "   ${ORG} → Settings → Secrets → Actions"
echo ""
echo " Next: Trigger 'One-time AWS IAM Setup' workflow in GitHub"
echo "   Actions → 'One-time AWS IAM Setup' → Run workflow → dev"
echo ""
echo " After that: click 'Deploy' workflow and select environment."
echo " No manual steps ever again."
