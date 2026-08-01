function Write-AuditRecord {
    param($Record, [string]$Path)
    $dir = Split-Path $Path -Parent
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    ($Record | ConvertTo-Json -Depth 6 -Compress) | Add-Content -Path $Path -Encoding utf8
}
