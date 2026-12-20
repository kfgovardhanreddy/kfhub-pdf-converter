# KFHub PDF→DOCX Converter – OpenShift Migration Guide

## What this service does
An Express.js REST API that accepts a PDF URL, downloads it, converts it to `.docx`
using the **Aspose.PDF**-based .NET Core 3.1 CLI binary, and returns the DOCX as
a base64-encoded response.

---

## Windows → OpenShift changes made

| Old (Windows)                                           | New (OpenShift / Linux)                              |
|---------------------------------------------------------|------------------------------------------------------|
| `C:/node/kfarchitect/pdf2wordlic/...Converter.exe`      | `/app/pdf-converter/HayGroup.KfHub.Export.Converter` |
| `C:\node\...\converter` (PM2 cwd)                       | `/app/converter` (inside container)                  |
| Windows `.exe` binary                                   | Linux `linux-x64` compiled binary (Dockerfile stage 1) |
| PM2 on bare Windows Server                              | OpenShift Deployment + Service + Route               |
| Hard-coded paths in `index.js`                          | `CONVERTER_BIN` / `CONVERTER_LIC` env vars           |

---

## Project structure

```
kfarchitect-openshift/
├── Dockerfile               ← multi-stage: .NET build + Node.js runtime
├── .dockerignore
├── App/                     ← C# .NET Core 3.1 source (PDF→DOCX CLI)
│   ├── Program.cs
│   ├── HayGroup.KfHub.Export.Converter.csproj
│   └── Aspose.PDF.NET.lic   ← licence file (keep this secret!)
├── converter/               ← Node.js Express REST API
│   ├── index.js             ← FIXED: uses Linux env-var paths
│   └── package.json
├── openshift/               ← OpenShift manifests
│   ├── imagestream.yaml
│   ├── buildconfig.yaml
│   ├── deployment.yaml
│   ├── service.yaml
│   └── route.yaml
└── .pm2/
    └── ecosystem.config.js  ← Linux PM2 config (bare-metal only)
```

---

## Deployment steps

### Prerequisites
- `oc` CLI installed and logged in to your cluster
- An OpenShift project: `oc project <your-project>`

### 1. Apply all manifests
```bash
cd kfarchitect-openshift/

# Create the ImageStream and BuildConfig
oc apply -f openshift/imagestream.yaml
oc apply -f openshift/buildconfig.yaml

# Trigger the first build (uploads local source directory)
oc start-build kfhub-pdf-converter --from-dir=. --follow

# Apply Deployment, Service, Route
oc apply -f openshift/service.yaml
oc apply -f openshift/deployment.yaml
oc apply -f openshift/route.yaml
```

### 2. Update the image reference
After the build, get the internal image pull-spec and paste it into `deployment.yaml`:
```bash
oc get imagestream kfhub-pdf-converter \
   -o jsonpath='{.status.publicDockerImageRepository}'
```
Then re-apply:
```bash
oc apply -f openshift/deployment.yaml
```

### 3. Verify
```bash
oc get pods -l app=kfhub-pdf-converter
oc logs -l app=kfhub-pdf-converter --follow

# Get the public URL
oc get route kfhub-pdf-converter -o jsonpath='{.spec.host}'
```

### 4. Test the endpoint
```bash
ROUTE=$(oc get route kfhub-pdf-converter -o jsonpath='{.spec.host}')

curl -k -X POST https://$ROUTE/convertPdf \
     -H "Content-Type: application/json" \
     -d '{"pdfS3Url":"https://your-s3-url/sample.pdf"}'
```
The response is JSON:
```json
{ "pdf": "<original-url>", "data": "<base64-encoded-docx>" }
```

---

## ⚠️  Aspose licence security
`App/Aspose.PDF.NET.lic` is bundled into the image during the build.
For production, consider:
1. Storing the licence in an **OpenShift Secret**
2. Mounting it as a volume in `deployment.yaml`
3. Pointing `CONVERTER_LIC` env var to the mounted path

---

## Troubleshooting

| Symptom | Fix |
|---------|-----|
| `Permission denied` running the binary | Check `chmod +x` in Dockerfile |
| Fonts missing / garbled DOCX | Confirm `ttf-mscorefonts-installer` installed in image |
| `ENOENT` on temp file | Confirm `/tmp` emptyDir volume is mounted |
| Pod CrashLoopBackOff | `oc logs <pod>` – usually a missing lib or licence error |
