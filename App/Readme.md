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
dotnet publish "HayGroup.KfHub.Export.Converter.csproj" --configuration Release --self-contained false --output ./publish --runtime win10-x64
```
## Usage
```

HayGroup.KfHub.Export.Converter.exe --f=C:\Temp\test.pdf --lic=C:\Temp\Aspose.PDF.lic

output:
File successfully converted to C:\Temp\test.docx

```

