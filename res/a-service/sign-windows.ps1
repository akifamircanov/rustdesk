param(
    [Parameter(Mandatory)]
    [System.IO.FileInfo[]] $Files
)

$ErrorActionPreference = 'Stop'
if (-not $env:A_SERVICE_SIGNING_PFX -or -not $env:A_SERVICE_SIGNING_PASSWORD) {
    throw 'Official builds require the A-SERVICE Authenticode certificate and password.'
}

$tool = Get-ChildItem "${env:ProgramFiles(x86)}/Windows Kits/10/bin/*/x64/signtool.exe" |
    Sort-Object { [version]$_.Directory.Parent.Name } -Descending |
    Select-Object -First 1
if (-not $tool) { throw 'Windows SDK signtool.exe is unavailable.' }

$certificate = Join-Path $env:RUNNER_TEMP "$([guid]::NewGuid()).pfx"
try {
    [IO.File]::WriteAllBytes(
        $certificate,
        [Convert]::FromBase64String($env:A_SERVICE_SIGNING_PFX)
    )
    foreach ($file in $Files) {
        if ($file.Extension -eq '.dll' -and
            (Get-AuthenticodeSignature -LiteralPath $file.FullName).Status -eq 'Valid') {
            continue
        }
        & $tool.FullName sign /f $certificate /p $env:A_SERVICE_SIGNING_PASSWORD `
            /fd SHA256 /tr https://timestamp.digicert.com /td SHA256 $file.FullName
        if ($LASTEXITCODE -ne 0) { throw "Signing failed for $($file.Name)." }
        & $tool.FullName verify /pa /tw $file.FullName
        if ($LASTEXITCODE -ne 0) { throw "Signature verification failed for $($file.Name)." }
    }
} finally {
    Remove-Item -LiteralPath $certificate -Force -ErrorAction SilentlyContinue
}
