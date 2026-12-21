#!/usr/bin/env bash
# =============================================================
# openshift-deploy.sh  –  Deploy kfhub-pdf-converter to OpenShift
# =============================================================
# Applies all manifests, builds image, waits for rollout.
#
# Prerequisites:
#   - oc CLI installed
#   - Run aws-setup.sh first (or manually set ARNs in YAMLs)
#   - DEV_USE1_OC_APP1_TOKEN exported (or login via web console)
#
# Usage:
#   export OC_TOKEN=<your-token>
#   export OC_SERVER=https://api.app01.dev-use1.int-kfone.com:6443
#   chmod +x scripts/openshift-deploy.sh
#   ./scripts/openshift-deploy.sh
# =============================================================
set -euo pipefail

OC_TOKEN="${OC_TOKEN:-}"
OC_SERVER="${OC_SERVER:-https://api.app01.dev-use1.int-kfone.com:6443}"
NAMESPACE="${NAMESPACE:-kfone-pdf-doc-converter}"

# ── Login ─────────────────────────────────────────────────────
if [ -n "${OC_TOKEN}" ]; then
  echo "[login] Logging in to OpenShift..."
  oc login --token="${OC_TOKEN}" --server="${OC_SERVER}" --insecure-skip-tls-verify
else
  echo "[login] OC_TOKEN not set – assuming already logged in."
fi

oc project "${NAMESPACE}" 2>/dev/null || oc new-project "${NAMESPACE}"

echo ""
echo "[1/5] Applying ServiceAccount (IRSA)..."
oc apply -f openshift/serviceaccount.yaml

echo ""
echo "[2/5] Applying ConfigMap..."
oc apply -f openshift/configmap.yaml

echo ""
echo "[3/5] Applying ImageStream..."
oc apply -f openshift/imagestream.yaml

echo ""
echo "[4/5] Applying BuildConfig, Service, Route, Deployment..."
oc apply -f openshift/buildconfig.yaml
oc apply -f openshift/service.yaml
oc apply -f openshift/route.yaml
oc apply -f openshift/deployment.yaml

echo ""
echo "[5/5] Starting image build (this takes ~3-5 minutes)..."
oc start-build kfhub-pdf-converter --from-dir=. --follow

echo ""
echo "[rollout] Waiting for deployment to complete..."
oc rollout status deployment/kfhub-pdf-converter -n "${NAMESPACE}" --timeout=300s

echo ""
echo "[health] Checking /health endpoint..."
ROUTE_HOST=$(oc get route kfhub-pdf-converter -n "${NAMESPACE}" \
  -o jsonpath='{.spec.host}' 2>/dev/null || echo "")

if [ -n "${ROUTE_HOST}" ]; then
  sleep 5
  HTTP_CODE=$(curl -sk -o /dev/null -w "%{http_code}" "https://${ROUTE_HOST}/health" || echo "000")
  if [ "${HTTP_CODE}" = "200" ]; then
    echo "    Health check passed (HTTP ${HTTP_CODE})"
  else
    echo "    Health check returned HTTP ${HTTP_CODE} – check pod logs:"
    echo "    oc logs -l app=kfhub-pdf-converter -n ${NAMESPACE} --tail=50"
  fi
  echo ""
  echo "========================================================"
  echo " Deployment complete!"
  echo "========================================================"
  echo ""
  echo " Service URL: https://${ROUTE_HOST}"
  echo " Health     : https://${ROUTE_HOST}/health"
  echo " Convert    : POST https://${ROUTE_HOST}/convertPdf"
  echo "              Body: { \"pdfS3Url\": \"https://...\" }"
  echo ""
else
  echo "    Could not determine route host. Check:"
  echo "    oc get route -n ${NAMESPACE}"
fi
