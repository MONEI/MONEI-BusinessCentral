# Prints free space per drive and the size of what the e2e job writes, to the log and the job summary.
# The runner disk has a small margin for this job; the report shows it on every run.
param([Parameter(Mandatory)][string]$Label)

function Get-FolderGB([string]$Path) {
  if (-not (Test-Path $Path)) { return $null }
  $bytes = (Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
  [math]::Round($bytes / 1GB, 2)
}

$lines = @("### Disk: $Label")
Get-PSDrive -PSProvider FileSystem | Where-Object { $_.Used -or $_.Free } | ForEach-Object {
  $lines += '- {0}: {1:N1} GB free of {2:N1} GB' -f $_.Name, ($_.Free / 1GB), (($_.Used + $_.Free) / 1GB)
}
$folders = @(
  'C:\bcartifacts.cache', 'D:\bcartifacts.cache',
  "$env:LOCALAPPDATA\ms-playwright", "$env:LOCALAPPDATA\npm-cache",
  $env:PLAYWRIGHT_BROWSERS_PATH, $env:npm_config_cache
) | Where-Object { $_ } | Select-Object -Unique
foreach ($folder in $folders) {
  $gb = Get-FolderGB $folder
  if ($null -ne $gb) { $lines += "- $folder`: $gb GB" }
}
Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue | ForEach-Object {
  $lines += "- page file $($_.Name): $($_.AllocatedBaseSize) MB allocated"
}
$dockerRoot = docker info --format '{{.DockerRootDir}}' 2>$null
if ($dockerRoot) {
  $lines += "- Docker root dir: $dockerRoot"
  $lines += docker system df 2>$null | ForEach-Object { "  - $_" }
}
$lines | ForEach-Object { Write-Host $_ }
$lines | Add-Content -Path $env:GITHUB_STEP_SUMMARY
