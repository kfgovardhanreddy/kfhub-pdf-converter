# =============================================================
# Stage 1 – Build the .NET Core 3.1 PDF→DOCX converter binary
# =============================================================
FROM mcr.microsoft.com/dotnet/sdk:3.1 AS dotnet-build
WORKDIR /src

COPY App/HayGroup.KfHub.Export.Converter.csproj App/NuGet.Config ./
RUN dotnet restore

COPY App/ ./
# Publish as framework-dependent, targeting linux-x64
RUN dotnet publish \
        --configuration Release \
        --runtime linux-x64 \
        --self-contained false \
        --output /app/pdf-converter

# NOTE: Aspose.PDF.NET.lic is NOT copied into the image.
# It is fetched at runtime from AWS Secrets Manager via IRSA.

# =============================================================
# Stage 2 – Final runtime image: Node.js 18 + .NET 3.1 runtime
#            + fonts required by Aspose.PDF on Linux
# =============================================================
FROM node:18-bullseye-slim

# --- System packages: .NET 3.1 runtime + libgdiplus + fonts ----
RUN apt-get update && apt-get install -y --no-install-recommends \
        wget \
        ca-certificates \
        apt-transport-https \
        gnupg2 \
        software-properties-common \
    && wget -q https://packages.microsoft.com/config/debian/11/packages-microsoft-prod.deb \
    && dpkg -i packages-microsoft-prod.deb \
    && rm packages-microsoft-prod.deb \
    && apt-get update && apt-get install -y --no-install-recommends \
        dotnet-runtime-3.1 \
        libgdiplus \
        fontconfig \
        cabextract \
    && rm -rf /var/lib/apt/lists/*

# Install fonts required by Aspose.PDF for accurate PDF rendering on Linux
# Layer 1: Liberation fonts (always available, no internet, metric-compatible with
#           Times New Roman / Arial / Courier New — guaranteed fallback)
# Layer 2: Microsoft Core Fonts via ttf-mscorefonts-installer (requires internet +
#           EULA acceptance). Non-fatal: if the CDN is unavailable at build time,
#           Liberation fonts are used automatically by fontconfig.
RUN apt-get update && \
    apt-get install -y --no-install-recommends \
        fonts-liberation \
        fonts-liberation2 \
        fonts-dejavu-core \
        fonts-freefont-ttf && \
    echo "ttf-mscorefonts-installer msttcorefonts/accepted-mscorefonts-eula select true" \
        | debconf-set-selections && \
    ( DEBIAN_FRONTEND=noninteractive \
        apt-get install -y --no-install-recommends ttf-mscorefonts-installer || \
      echo "[fonts] WARN: ttf-mscorefonts-installer unavailable; using Liberation fonts" ) && \
    fc-cache -fv && \
    rm -rf /var/lib/apt/lists/*

# --- Copy the compiled .NET binary ---------------------------------
COPY --from=dotnet-build /app/pdf-converter /app/pdf-converter
RUN chmod +x /app/pdf-converter/HayGroup.KfHub.Export.Converter

# --- Copy and install the Node.js Express app ----------------------
WORKDIR /app/converter
COPY converter/package.json converter/package-lock.json ./
RUN npm ci --omit=dev
COPY converter/index.js ./

# --- OpenShift: run as non-root (arbitrary UID support) ----------
# Give the root GROUP (0) write access so OpenShift's random UID works
RUN chown -R node:root /app && \
    chmod -R g+rwX /app && \
    chmod 1777 /tmp

USER node

# Environment defaults (override via ConfigMap/Secret in OpenShift)
# CONVERTER_LIC is set dynamically at runtime from AWS Secrets Manager (IRSA).
# ASPOSE_LICENSE_SECRET_ARN must be injected via ConfigMap in OpenShift.
ENV CONVERTER_BIN=/app/pdf-converter/HayGroup.KfHub.Export.Converter \
    PORT=3000

EXPOSE 3000

HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
    CMD wget -qO- http://localhost:3000/health || exit 1

CMD ["node", "index.js"]
