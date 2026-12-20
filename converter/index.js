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

const app = express();

// ─────────────────────────────────────────────────────────────────
// OpenShift / Linux paths (replaces old Windows C:\node\... paths)
// ─────────────────────────────────────────────────────────────────
const CONVERTER_BIN  = process.env.CONVERTER_BIN  || '/app/pdf-converter/HayGroup.KfHub.Export.Converter';
const CONVERTER_LIC  = process.env.CONVERTER_LIC  || '/app/pdf-converter/Aspose.PDF.NET.lic';
const PORT           = process.env.PORT            || 3000;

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

app.listen(PORT, () => {
  console.log(`Server is running on port ${PORT}`);
});
