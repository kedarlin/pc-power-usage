# Build the self-contained Windows x64 desktop app and a ZIP for distribution.
$ErrorActionPreference = 'Stop'
$PackageName = 'PC-Power-Usage-win-x64'
$Dist = Join-Path $PSScriptRoot 'dist'
$AppDir = Join-Path $Dist $PackageName
$Zip = Join-Path $Dist "$PackageName.zip"
$Project = Join-Path $PSScriptRoot 'desktop\PowerUsage.csproj'

Push-Location (Split-Path -Parent $Project)
try {
    # A relative PublishDir also works when the checkout path contains an apostrophe.
    dotnet publish $Project -c Release -r win-x64 --self-contained true "-p:PublishDir=../dist/$PackageName/"
    if ($LASTEXITCODE -ne 0) { throw "Desktop build failed (exit code $LASTEXITCODE)." }
} finally {
    Pop-Location
}

Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$TempZip = Join-Path $Dist "$PackageName.$([Guid]::NewGuid()).zip"
try {
    # Only package published files. Local settings and recorded data may already exist
    # beside the executable if this folder has previously been used to run the app.
    $Archive = [IO.Compression.ZipFile]::Open($TempZip, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($File in Get-ChildItem -LiteralPath $AppDir -File -Recurse) {
            $RelativePath = $File.FullName.Substring($AppDir.Length + 1).Replace('\', '/')
            if ($RelativePath -eq 'config.json' -or $RelativePath.StartsWith('data/')) { continue }
            [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                $Archive, $File.FullName, "$PackageName/$RelativePath", [IO.Compression.CompressionLevel]::Optimal)
        }
    } finally {
        $Archive.Dispose()
    }
    Move-Item -LiteralPath $TempZip -Destination $Zip -Force
} finally {
    if (Test-Path -LiteralPath $TempZip) { Remove-Item -LiteralPath $TempZip }
}
Write-Host "Desktop ZIP: $Zip"
