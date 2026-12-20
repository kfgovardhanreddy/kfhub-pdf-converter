using System;
using System.IO;
using Aspose.Pdf;
using Mono.Options;

namespace HayGroup.KfHub.Export.Converter
{
    class Program
    {
        /// <summary>
        /// Entry point
        /// </summary>
        /// <remarks>
        /// Example: HayGroup.KfHub.Export.Converter --f=/tmp/test.pdf --lic=/tmp/Aspose.PDF.NET.lic
        /// </remarks>
        /// <param name="args"></param>
        static void Main(string[] args)
        {
            string path = null;
            string license = null;

            var os = new OptionSet
            {
                { "f=|file=", x=> path = x},
                { "lic=|license=", x=> license = x},
            };

            try
            {
                os.Parse(args);

                SetLicense(license);

                if (string.IsNullOrWhiteSpace(path) || !File.Exists(path))
                    throw new FileNotFoundException();

                var doc = new Document(path);
                var newPath = GetWordFilePath(path);
                doc.Save(newPath, SaveFormat.DocX);

                Console.WriteLine($"File successfully converted to {newPath}");
            }
            catch (Exception e)
            {
                Console.WriteLine(e);
                throw;
            }
        }

        public static void SetLicense(string licensePath)
        {
            // Initialize license object
            Aspose.Pdf.License license = new Aspose.Pdf.License();
            try
            {
                Console.WriteLine($"Try loading license at {licensePath}...");

                // Set license
                license.SetLicense(licensePath);

                Console.WriteLine("License set successfully.");
            }
            catch (Exception e)
            {
                Console.WriteLine($"Can't set license: {e.Message}");
            }
        }

        public static string GetWordFilePath(string pdfFilePath)
        {
            var path = Path.GetDirectoryName(pdfFilePath);
            var fileName = Path.GetFileNameWithoutExtension(pdfFilePath) + ".docx";
            return $"{path}{Path.DirectorySeparatorChar}{fileName}";
        }
    }
}
