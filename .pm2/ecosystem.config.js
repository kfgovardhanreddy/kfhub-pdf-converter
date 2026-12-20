/**
 * PM2 ecosystem config – Linux / bare-metal version
 * (Use this only if NOT running in a container)
 * For OpenShift, use the Dockerfile + manifests in openshift/ instead.
 */
module.exports = {
  apps: [
    {
      name: 'pdf2doc_converter',
      namespace: 'arch',
      script: './index.js',
      cwd: '/opt/kfarchitect/kfhub_export_converter/converter',
      interpreter: '',               // let PM2 resolve node
      exec_mode: 'fork',
      out_file: '/var/log/kfarch/pdf2wordconverter.log',
      error_file: '/var/log/kfarch/pdf2wordconverter-error.log',
      min_uptime: 120000,
      restart_delay: 15000,
      autorestart: true,
      max_restarts: 3,
      env: {
        NODE_ENV: 'production',
        PORT: 3000,
        CONVERTER_BIN: '/opt/kfarchitect/pdf2wordlic/HayGroup.KfHub.Export.Converter',
        CONVERTER_LIC: '/opt/kfarchitect/pdf2wordlic/Aspose.PDF.NET.lic',
      },
    },
  ],
};
