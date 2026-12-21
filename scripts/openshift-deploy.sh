#!/usr/bin/env bash
# =============================================================
# openshift-deploy.sh  –  Deploy kfhub-pdf-converter to OpenShift
# =============================================================
# Applies all manifests, builds image, waits for rollout.
#
# Prerequisites:
#   - oc CLI installed
#   - Run aws-setup.sh first (or manually verify ARNs in YAMLs)
#
# Usage:
#   export OC_TOKEN=<token>              # from web console → Copy Login Command
#   export OC_SERVER=https://api.app01.dev-use1.int-kfone.com:6443
#   chmod +x scripts/openshift-deploy.sh
#   ./scripts/openshift-deploy.sh
# =============================================================
set -euo pipefail

OC_TOKEN="${OC_TOKEN:-}"
OC_SERVER="${OC_SERVER:-https://api.app01.dev-use1.int-kfone.com:6443}"
NAMESPACE="${NAMESPACE:-kfone-pdf-doc-converter}"
ENV="${ENV:-dev}"          # used to pick iac/<env>/ config files

# ── Login ─────────────────────────────────────────────────────
if [ -n "${OC_TOKEN}" ]; then
  echo "[login] Logging in to OpenShift..."
  oc login --token="${OC_TOKEN}" --server="${OC_SERVER}" --insecure-skip-tls-verify
else
  echo "[login] OC_TOKEN not set – assuming already logged in."
fi

# Create namespace if it doesn't exist
oc project "${NAMESPACE}" 2>/dev/null || oc new-project "${NAMESPACE}"
echo "[project] Using namespace: ${NAMESPACE}"

echo ""
echo "[1/6] Applying env-specific manifests (iac/${ENV}/)..."
oc apply -f "iac/${ENV}/serviceaccount.yaml" -n "${NAMESPACE}"
oc apply -f "iac/${ENV}/configmap.yaml"      -n "${NAMESPACE}"

echo ""
echo "[2/6] Applying shared manifests (openshift/)..."
oc apply -f openshift/imagestream.yaml -n "${NAMESPACE}"
oc apply -f openshift/buildconfig.yaml -n "${NAMESPACE}"

echo ""
echo "[3/6] Starting image build (this takes ~3-5 minutes)..."
oc start-build kfhub-pdf-converter --from-dir=. --follow -n "${NAMESPACE}"

echo ""
echo "[4/6] Applying Service, Route, Deployment..."
oc apply -f openshift/service.yaml -n "${NAMESPACE}"
oc apply -f openshift/route.yaml -n "${NAMESPACE}"
oc apply -f openshift/deployment.yaml -n "${NAMESPACE}"

echo ""
echo "[5/6] Waiting for deployment rollout (timeout 5min)..."
oc rollout status deployment/kfhub-pdf-converter -n "${NAMESPACE}" --timeout=300s

echo ""
echo "[6/6] Running health check..."
ROUTE_HOST=$(oc get route kfhub-pdf-converter -n "${NAMESPACE}" \
  -o jsonpath='{.spec.host}' 2>/dev/null || echo "")

if [ -n "${ROUTE_HOST}" ]; then
  sleep 5
  HTTP_CODE=$(curl -sk -o /dev/null -w "%{http_code}" "https://${ROUTE_HOST}/health" || echo "000")
  if [ "${HTTP_CODE}" = "200" ]; then
    echo "    ✅ Health check passed (HTTP ${HTTP_CODE})"
  else
    echo "    ⚠️  Health check returned HTTP ${HTTP_CODE} – check pod logs:"
    echo "    oc logs -l app=kfhub-pdf-converter -n ${NAMESPACE} --tail=50"
  fi
  echo ""
  echo "========================================================"
  echo " ✅  Deployment complete!"
  echo "========================================================"
  echo ""
  echo " Namespace  : ${NAMESPACE}"
  echo " Service URL: https://${ROUTE_HOST}"
  echo " Health     : https://${ROUTE_HOST}/health"
  echo " Convert API: POST https://${ROUTE_HOST}/convertPdf"
  echo "              Body: { \"pdfS3Url\": \"https://...\" }"
  echo ""
else
  echo "    Could not determine route host. Check:"
  echo "    oc get route -n ${NAMESPACE}"
fi
