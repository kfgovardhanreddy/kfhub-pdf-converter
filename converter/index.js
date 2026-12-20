const express = require('express');
const util    = require('util');
const fs      = require('fs');
const exec    = util.promisify(require('child_process').exec);
const os      = require('os');
const path    = require('path');
const { v4: uuidv4 } = require('uuid');
const https   = require('https');
const axios   = require('axios');
const { SecretsManagerClient, GetSecretValueCommand } = require('@aws-sdk/client-secrets-manager');

const app = express();

// ─────────────────────────────────────────────────────────────────
// Config – all values come from ConfigMap env vars (openshift/configmap.yaml)
// ─────────────────────────────────────────────────────────────────
const CONVERTER_BIN       = process.env.CONVERTER_BIN       || '/app/pdf-converter/HayGroup.KfHub.Export.Converter';
let   CONVERTER_LIC       = process.env.CONVERTER_LIC       || '/app/pdf-converter/Aspose.PDF.NET.lic';
const PORT                = process.env.PORT                || 3000;
const AWS_REGION          = process.env.AWS_REGION          || 'us-east-1';
const ASPOSE_SECRET_ARN   = process.env.ASPOSE_LICENSE_SECRET_ARN;  // e.g. arn:aws:secretsmanager:...

// ─────────────────────────────────────────────────────────────────
// AWS Secrets Manager – fetch Aspose license at startup (no creds
// in image; authentication via IRSA / IAM Role for Service Account)
// ─────────────────────────────────────────────────────────────────
async function fetchLicenseFromAWS() {
  if (!ASPOSE_SECRET_ARN) {
    console.log('[license] ASPOSE_LICENSE_SECRET_ARN not set – using CONVERTER_LIC path as-is');
    return;
  }

  console.log(`[license] Fetching Aspose license from AWS Secrets Manager (${ASPOSE_SECRET_ARN}) ...`);

  const client  = new SecretsManagerClient({ region: AWS_REGION });
  const command = new GetSecretValueCommand({ SecretId: ASPOSE_SECRET_ARN });
  const response = await client.send(command);

  const licPath = path.join(os.tmpdir(), 'Aspose.PDF.NET.lic');

  if (response.SecretString) {
    // Secret stored as plain text (UTF-8 license XML)
    fs.writeFileSync(licPath, response.SecretString, 'utf8');
  } else if (response.SecretBinary) {
    // Secret stored as binary blob
    fs.writeFileSync(licPath, Buffer.from(response.SecretBinary, 'base64'));
  } else {
    throw new Error('[license] AWS SM response has neither SecretString nor SecretBinary');
  }

  // Override the module-level variable so all future conversions use the fetched path
  CONVERTER_LIC = licPath;
  console.log(`[license] License written to ${licPath}`);
}

// ─────────────────────────────────────────────────────────────────
// PDF → DOCX converter
// ─────────────────────────────────────────────────────────────────
class Convertpdf2Doc {

  async convertPdf2Doc(pdfS3Url) {
    let src;
    try {
      src = path.join(os.tmpdir(), `${uuidv4()}.pdf`);
      console.log(`[convert] Downloading ${pdfS3Url} → ${src}`);
      await this.downloadS3File(pdfS3Url, src);
    } catch (err) {
      console.log(`[convert] Failed to download PDF from S3: ${err.name} – ${err.message}`);
      throw err;
    }

    try {
      // Invoke the Linux PDF→DOCX binary compiled in Dockerfile Stage 1
      const cmd = `"${CONVERTER_BIN}" --f="${src}" --lic="${CONVERTER_LIC}"`;
      console.log(`[convert] Running: ${cmd}`);

      await this.execCmd(cmd);

      const dst = src.replace(/\.pdf$/i, '.docx');
      console.log(`[convert] Reading output: ${dst}`);

      const convertedBuffer = fs.readFileSync(dst);

      // Clean up temp files regardless of success/failure
      await this.safeUnlink(src);
      await this.safeUnlink(dst);

      return {
        pdf:  pdfS3Url,
        data: convertedBuffer.toString('base64'),
      };
    } catch (err) {
      console.log(`[convert] Error in convertPdf2Doc: ${err.message}`);
      // Best-effort cleanup on error
      if (src) await this.safeUnlink(src).catch(() => {});
      throw err;
    }
  }

  async execCmd(cmd) {
    try {
      const { stdout, stderr } = await exec(cmd);
      if (stdout) console.log(`[converter-stdout] ${stdout}`);
      if (stderr) console.log(`[converter-stderr] ${stderr}`);
    } catch (err) {
      console.log(`[convert] execCmd failed: ${err.message}`);
      throw err;
    }
  }

  async downloadS3File(url, dest) {
    const file = fs.createWriteStream(dest);
    return new Promise(async (resolve, reject) => {
      const response = await axios.get(url, {
        responseType: 'stream',
        // NOTE: rejectUnauthorized is false to support internal/self-signed S3-compatible endpoints.
        // Set to true (or remove this agent) when using public AWS S3 with valid certs.
        httpsAgent: new https.Agent({ rejectUnauthorized: false }),
      });
      response.data.pipe(file);
      file.on('finish', () => file.close(() => resolve()));
      file.on('error', (err) => reject(err));
    });
  }

  async safeUnlink(file) {
    try {
      await util.promisify(fs.unlink)(file);
    } catch (err) {
      console.log(`[convert] safeUnlink failed for ${file}: ${err.message}`);
      throw err;
    }
  }
}

// ─────────────────────────────────────────────────────────────────
// Express routes
// ─────────────────────────────────────────────────────────────────
app.use(express.json());

app.get('/health', (_req, res) => {
  res.json({ status: 'ok' });
});

app.post('/convertPdf', async (req, res) => {
  const { pdfS3Url } = req.body;
  if (!pdfS3Url) {
    return res.status(400).json({ error: 'pdfS3Url is required' });
  }
  const converter = new Convertpdf2Doc();
  try {
    const result = await converter.convertPdf2Doc(pdfS3Url);
    res.json(result);
  } catch (error) {
    console.error(error);
    res.status(error.statusCode || 500).json({ error: error.message });
  }
});

// ─────────────────────────────────────────────────────────────────
// Startup: fetch license first, then start the HTTP server.
// The server will NOT accept requests until the license is ready.
// ─────────────────────────────────────────────────────────────────
fetchLicenseFromAWS()
  .then(() => {
    app.listen(PORT, () => {
      console.log(`[server] KFHub PDF Converter listening on port ${PORT}`);
    });
  })
  .catch((err) => {
    console.error(`[startup] FATAL – could not fetch Aspose license: ${err.message}`);
    process.exit(1);
  });
