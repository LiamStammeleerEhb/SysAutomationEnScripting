FROM mcr.microsoft.com/powershell:7.4-ubuntu-22.04

SHELL ["pwsh", "-NoLogo", "-Command"]
RUN Set-PSResourceRepository -Name PSGallery -Trusted; \
    Install-PSResource -Name Pode -Version '[2.10,3.0)' -Scope AllUsers; \
    Install-PSResource -Name PSSQLite -Scope AllUsers

WORKDIR /mock
COPY MockHandlers.psm1 MockStore.psm1 MockPage.psm1 server.ps1 seed.json errorcodes.json ./

ENV MOCK_DATABASE=/mock/data/testapp.sqlite
VOLUME /mock/data

EXPOSE 8080
HEALTHCHECK --interval=10s --timeout=5s --start-period=15s --retries=3 \
    CMD ["pwsh", "-NoLogo", "-NonInteractive", "-Command", "try { $null = Invoke-WebRequest http://localhost:8080/_mock/health -TimeoutSec 3; exit 0 } catch { exit 1 }"]

ENTRYPOINT ["pwsh", "-NoLogo", "-NonInteractive", "-File", "/mock/server.ps1"]
