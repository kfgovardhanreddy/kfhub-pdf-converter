#!/usr/bin/env bash
# =============================================================
# test-conversion.sh  –  Post-deployment API test
# =============================================================
# Usage:
#   ./scripts/test-conversion.sh                    # auto-detect route via oc
#   ./scripts/test-conversion.sh <route-host>       # explicit host
#   ROUTE_HOST=<host> ./scripts/test-conversion.sh  # via env var
# =============================================================
set -euo pipefail

NAMESPACE="${NAMESPACE:-kfone-pdf-doc-converter}"
ROUTE_HOST="${1:-${ROUTE_HOST:-}}"

# Auto-detect route host from OpenShift if not provided
if [ -z "${ROUTE_HOST}" ]; then
  echo "[info] ROUTE_HOST not set – detecting from OpenShift..."
  ROUTE_HOST=$(oc get route kfhub-pdf-converter \
    -n "${NAMESPACE}" \
    -o jsonpath='{.spec.host}' 2>/dev/null || echo "")
fi

if [ -z "${ROUTE_HOST}" ]; then
  echo "ERROR: Cannot determine route host."
  echo "       Run: oc get route kfhub-pdf-converter -n ${NAMESPACE}"
  echo "       Or:  ROUTE_HOST=<host> $0"
  exit 1
fi

BASE_URL="https://${ROUTE_HOST}"
echo "========================================================"
echo " Testing: ${BASE_URL}"
echo "========================================================"

# ── 1. Health check ───────────────────────────────────────────
echo ""
echo "[1/2] Health check..."
HEALTH=$(curl -fsk "${BASE_URL}/health" 2>&1)
if echo "${HEALTH}" | grep -q '"ok"'; then
  echo "    PASS: ${HEALTH}"
else
  echo "    FAIL: ${HEALTH}"
  exit 1
fi

# ── 2. Conversion test ────────────────────────────────────────
echo ""
echo "[2/2] Conversion test (small public PDF)..."
TEST_PDF_URL="${TEST_PDF_URL:-https://www.w3.org/WAI/WCAG21/Techniques/pdf/sample.pdf}"
echo "    PDF URL: ${TEST_PDF_URL}"

RESPONSE=$(curl -fsk -X POST "${BASE_URL}/convertPdf" \
  -H "Content-Type: application/json" \
  -d "{\"pdfS3Url\":\"${TEST_PDF_URL}\"}" 2>&1)

if echo "${RESPONSE}" | grep -q '"data"'; then
  echo "    PASS: Conversion returned base64 DOCX data"
  # Decode and check file size
  DOCX_SIZE=$(echo "${RESPONSE}" | python3 -c "
import sys, json, base64
r = json.load(sys.stdin)
data = base64.b64decode(r['data'])
print(f'DOCX size: {len(data)} bytes')
" 2>/dev/null || echo "")
  [ -n "${DOCX_SIZE}" ] && echo "    ${DOCX_SIZE}"
else
  echo "    FAIL: Unexpected response:"
  echo "    ${RESPONSE}" | head -c 300
  exit 1
fi

echo ""
echo "========================================================"
echo " All tests PASSED"
echo "========================================================"
echo ""
echo " Conversion API endpoint (for kfone-architect tfvars):"
echo "   URL_PDF2DOC_CONVERTER_API_BASE = \"${BASE_URL}\""
echo ""
echo " kfone-architect calls: POST \${URL_PDF2DOC_CONVERTER_API_BASE}/convertPdf"
