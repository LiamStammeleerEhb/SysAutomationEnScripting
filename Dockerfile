FROM mcr.microsoft.com/powershell:7.4-ubuntu-22.04

SHELL ["pwsh", "-NoLogo", "-Command"]

RUN Set-PSResourceRepository -Name PSGallery -Trusted; \
    Install-PSResource -Name Pester -Version '[5.5,6.0)' -Scope AllUsers; \
    Install-PSResource -Name PSScriptAnalyzer -Scope AllUsers; \
    Install-PSResource -Name ImportExcel -Scope AllUsers; \
    Install-PSResource -Name PSSQLite -Scope AllUsers; \
    Install-PSResource -Name Pode -Version '[2.10,3.0)' -Scope AllUsers

WORKDIR /work
