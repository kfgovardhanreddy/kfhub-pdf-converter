#!/usr/bin/env bash
# =============================================================
# openshift-deploy.sh
# Builds and deploys the KFHub PDF Converter on OpenShift.
# Run this AFTER aws-setup.sh has completed.
#
# Steps:
#   1. Apply ServiceAccount, ConfigMap, ImageStream, BuildConfig
#   2. Build the Docker image inside OpenShift (oc start-build)
#   3. Apply Service, Deployment, Route
#   4. Wait for the pod to become Ready
#   5. Run a health check and print the public URL
#
# Usage:  bash scripts/openshift-deploy.sh
# Safe to re-run – all oc apply commands are idempotent.
# =============================================================
set -euo pipefail

# ── Colours ──────────────────────────────────────────────────
BLUE='\033[0;34m'; GREEN='\033[0;32m'
YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
log()  { echo -e "${BLUE}[oc-deploy]${NC} $*"; }
ok()   { echo -e "${GREEN}[   ok    ]${NC} $*"; }
warn() { echo -e "${YELLOW}[  warn   ]${NC} $*"; }
die()  { echo -e "${RED}[  error  ]${NC} $*" >&2; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
OC_DIR="${ROOT_DIR}/openshift"

# ── 0. Prerequisites ─────────────────────────────────────────
log "Checking prerequisites..."
command -v oc &>/dev/null || die "'oc' CLI not found."
oc whoami &>/dev/null     || die "Not logged in to OpenShift. Run 'oc login ...' first."
ok "oc CLI ready – logged in as $(oc whoami)"

# ── Auto-detect namespace ────────────────────────────────────
NAMESPACE=$(oc project --short 2>/dev/null)
[[ -n "$NAMESPACE" ]] || die "No active OpenShift project. Run 'oc project <name>' first."
log "Target namespace: ${NAMESPACE}"

# ── 1. Apply ServiceAccount + ConfigMap ──────────────────────
log "Step 1/5 → Applying ServiceAccount and ConfigMap..."
oc apply -f "${OC_DIR}/serviceaccount.yaml"
oc apply -f "${OC_DIR}/configmap.yaml"
ok "ServiceAccount and ConfigMap applied."

# ── 2. Apply ImageStream + BuildConfig ───────────────────────
log "Step 2/5 → Applying ImageStream and BuildConfig..."
oc apply -f "${OC_DIR}/imagestream.yaml"
oc apply -f "${OC_DIR}/buildconfig.yaml"
ok "ImageStream and BuildConfig applied."

# ── 3. Build the image ───────────────────────────────────────
log "Step 3/5 → Starting image build (this may take 3–5 minutes)..."
echo "         Streaming build logs:"
echo "         ─────────────────────────────────────────────────"
oc start-build kfhub-pdf-converter \
  --from-dir="${ROOT_DIR}" \
  --follow \
  --wait
echo "         ─────────────────────────────────────────────────"
ok "Image build complete."

# ── 4. Deploy ────────────────────────────────────────────────
log "Step 4/5 → Applying Service, Deployment, Route..."
oc apply -f "${OC_DIR}/service.yaml"
oc apply -f "${OC_DIR}/deployment.yaml"
oc apply -f "${OC_DIR}/route.yaml"
ok "Service, Deployment, Route applied."

# ── 5. Wait for pod to become Ready ──────────────────────────
log "Step 5/5 → Waiting for pod to be Ready (timeout: 3 min)..."
if oc rollout status deployment/kfhub-pdf-converter \
     --namespace "$NAMESPACE" \
     --timeout=3m; then
  ok "Deployment rolled out successfully."
else
  die "Deployment did not become ready in time. Run: oc logs -l app=kfhub-pdf-converter"
fi

# ── 6. Health check ──────────────────────────────────────────
log "Running health check..."
ROUTE=$(oc get route kfhub-pdf-converter \
  --namespace "$NAMESPACE" \
  -o jsonpath='{.spec.host}' 2>/dev/null || echo "")

if [[ -z "$ROUTE" ]]; then
  warn "Could not read route hostname. Skipping health check."
else
  HEALTH=$(curl -sk --max-time 10 "https://${ROUTE}/health" || echo "unreachable")
  if echo "$HEALTH" | grep -q '"ok"'; then
    ok "Health check passed: ${HEALTH}"
  else
    warn "Health check response: ${HEALTH} (pod may still be initialising)"
  fi
fi

# ── Summary ──────────────────────────────────────────────────
echo ""
echo "════════════════════════════════════════════════════════"
echo "  ✅  Deployment Complete"
echo "════════════════════════════════════════════════════════"
echo "  Namespace  : ${NAMESPACE}"
[[ -n "$ROUTE" ]] && echo "  Service URL: https://${ROUTE}"
echo ""
echo "  Test a conversion:"
echo "    curl -k -X POST https://${ROUTE}/convertPdf \\"
echo "         -H 'Content-Type: application/json' \\"
echo "         -d '{\"pdfS3Url\":\"https://your-bucket.s3.amazonaws.com/sample.pdf\"}'"
echo ""
echo "  Watch logs:"
echo "    oc logs -l app=kfhub-pdf-converter --follow"
echo "════════════════════════════════════════════════════════"
