# Console application for convertion .pdf to .docx

## 1. Restore application dependencies
```
dotnet restore "HayGroup.KfHub.Export.Converter.csproj"
```

## 2. Build aplication
```
dotnet build "HayGroup.KfHub.Export.Converter.csproj" --configuration Release --output ./build
```

## 3. Publish ready application
```
dotnet publish "HayGroup.KfHub.Export.Converter.csproj" --configuration Release --self-contained false --output ./publish --runtime linux-x64
```
## Usage (Linux / OpenShift)
```

HayGroup.KfHub.Export.Converter --f=/tmp/test.pdf --lic=/app/pdf-converter/Aspose.PDF.NET.lic

output:
File successfully converted to /tmp/test.docx

```

