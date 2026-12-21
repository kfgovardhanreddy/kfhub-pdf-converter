const express = require('express');
const util = require('util');
const http = require('http');
const fs = require('fs');
const exec = util.promisify(require('child_process').exec);
const os = require('os');
const path = require('path');
const { v4: uuidv4 } = require('uuid');
const https = require('https');
const axios = require('axios');
const { SecretsManagerClient, GetSecretValueCommand } = require('@aws-sdk/client-secrets-manager');

const app = express();

// ─────────────────────────────────────────────────────────────────
// OpenShift / Linux paths (replaces old Windows C:\node\... paths)
// ─────────────────────────────────────────────────────────────────
const CONVERTER_BIN        = process.env.CONVERTER_BIN        || '/app/pdf-converter/HayGroup.KfHub.Export.Converter';
let   CONVERTER_LIC        = process.env.CONVERTER_LIC        || '/app/pdf-converter/Aspose.PDF.NET.lic';
const PORT                 = process.env.PORT                  || 3000;
const AWS_REGION           = process.env.AWS_REGION            || 'us-east-1';
const ASPOSE_SECRET_ARN    = process.env.ASPOSE_LICENSE_SECRET_ARN;

// ─────────────────────────────────────────────────────────────────
// Fetch Aspose license from AWS Secrets Manager at startup
// Uses IRSA (IAM Roles for Service Accounts) – no credentials needed
// ─────────────────────────────────────────────────────────────────
async function fetchLicenseFromAWS() {
  if (!ASPOSE_SECRET_ARN) {
    console.log('[license] ASPOSE_LICENSE_SECRET_ARN not set – using CONVERTER_LIC path:', CONVERTER_LIC);
    return;
  }
  console.log('[license] Fetching Aspose license from AWS Secrets Manager:', ASPOSE_SECRET_ARN);
  const client = new SecretsManagerClient({ region: AWS_REGION });
  const response = await client.send(new GetSecretValueCommand({ SecretId: ASPOSE_SECRET_ARN }));
  const licPath = path.join(os.tmpdir(), 'Aspose.PDF.NET.lic');
  if (response.SecretString) {
    fs.writeFileSync(licPath, response.SecretString, 'utf8');
  } else {
    fs.writeFileSync(licPath, Buffer.from(response.SecretBinary, 'base64'));
  }
  CONVERTER_LIC = licPath;
  console.log('[license] License written to:', CONVERTER_LIC);
}

class Convertpdf2Doc {

  async convertPdf2Doc(pdfS3Url) {
    let src;
    try {
      src = path.join(os.tmpdir(), `${uuidv4()}.pdf`);
      console.log(pdfS3Url);
      console.log(`Going to download ${pdfS3Url} to ${src}`);
      await this.downloadS3File(pdfS3Url, src);
    } catch (err) {
      console.log(`Failed to read PDF ${pdfS3Url} from S3: ${err.name}, ${err.message}`);
      throw err;
    }

    try {
      // Invoke Linux PDF→Word converter binary
      const cmd = `"${CONVERTER_BIN}" --f="${src}" --lic="${CONVERTER_LIC}"`;

      console.log(`Going to convert with: ${cmd}`);

      await this.execCmd(cmd);

      const dst = src.replace(/\.pdf$/i, '.docx');

      console.log(`Going to read: ${dst}`);

      const convertedBuffer = fs.readFileSync(dst);

      // Clean up temp files
      await this.promisifiedUnlink(src);
      await this.promisifiedUnlink(dst);

      return {
        pdf: pdfS3Url,
        data: convertedBuffer.toString('base64'),
      };
    } catch (err) {
      console.log(`Error in convertPdf2Doc Method ${err.message}`);
      throw err;
    }
  }

  async execCmd(cmd) {
    try {
      const { stdout, stderr } = await exec(cmd);
      console.log(`PDF converter stdout: ${stdout}`);
      if (stderr) console.log(`PDF converter stderr: ${stderr}`);
    } catch (err) {
      console.log(`Error in execCmd: ${err.message}`);
      throw err;
    }
  }

  async downloadS3File(url, dest) {
    const file = fs.createWriteStream(dest);
    return new Promise(async (resolve, reject) => {
      const response = await axios.get(url, {
        responseType: 'stream',
        httpsAgent: new https.Agent({ rejectUnauthorized: false }),
      });
      response.data.pipe(file);
      file.on('finish', () => {
        file.close(() => resolve());
      });
      file.on('error', (err) => reject(err));
    });
  }

  async promisifiedUnlink(file) {
    try {
      await util.promisify(fs.unlink)(file);
    } catch (err) {
      console.log(`Error in promisifiedUnlink: ${err.message}`);
      throw err;
    }
  }
}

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
// Startup: fetch license first, then start server
// ─────────────────────────────────────────────────────────────────
fetchLicenseFromAWS()
  .then(() => {
    app.listen(PORT, () => {
      console.log(`[server] listening on port ${PORT}`);
      console.log(`[server] CONVERTER_BIN: ${CONVERTER_BIN}`);
      console.log(`[server] CONVERTER_LIC: ${CONVERTER_LIC}`);
    });
  })
  .catch((err) => {
    console.error(`[startup] FATAL: could not fetch Aspose license: ${err.message}`);
    process.exit(1);
  });
