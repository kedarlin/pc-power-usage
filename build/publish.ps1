# Builds the Windows installer, portable zip and update packages into artifacts\releases.
#   powershell -NoProfile -ExecutionPolicy Bypass -File build\publish.ps1 [-Version 1.0.1]
# The app is published self-contained, so users need nothing else installed (the window uses
# the Microsoft Edge WebView2 Runtime, which Windows 10 and 11 already have).
#
# The installer puts the app in %LocalAppData%\PCPowerUsage (the pack id below). Settings and
# history live in %LocalAppData%\PC Power Usage, a different folder, so updates and uninstalls
# never touch them. Keep the two names different.
param([string]$Version)

$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')
Push-Location $root
try {
    if (-not $Version) {
        $Version = ([xml](Get-Content Directory.Build.props)).Project.PropertyGroup.Version | Where-Object { $_ } | Select-Object -First 1
    }
    Write-Host "Building PC Power Usage $Version"

    $publish = Join-Path $root 'artifacts\publish'
    Remove-Item $publish -Recurse -Force -ErrorAction SilentlyContinue
    # Keep PublishDir relative to the app project so apostrophes in the checkout path don't break MSBuild item transforms.
    dotnet publish desktop/PowerUsage.csproj -c Release -r win-x64 --self-contained true -p:Version=$Version -p:PublishDir=../artifacts/publish/
    if ($LASTEXITCODE) { throw "dotnet publish failed" }

    dotnet tool restore
    if ($LASTEXITCODE) { throw "dotnet tool restore failed" }
    dotnet vpk pack `
        --runtime win-x64 `
        --packId PCPowerUsage `
        --packVersion $Version `
        --packDir $publish `
        --mainExe PowerUsage.exe `
        --packTitle 'PC Power Usage' `
        --packAuthors kedarlin `
        --icon web/logo.ico `
        --outputDir (Join-Path $root 'artifacts\releases')
    if ($LASTEXITCODE) { throw "vpk pack failed" }

    Write-Host "Done. The files are in artifacts\releases. Real releases are built and uploaded by the Release workflow when a release PR merges into main."
}
finally {
    Pop-Location
}
