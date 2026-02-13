# Test GLib socket fixes with pytest
# Validates that GLib socket event delivery works after source_remove/io_add_watch cycles
$startTime = Get-Date
Write-Host "=== Running GLib Tests with pytest ===" -ForegroundColor Green

# Set environment
$gtkBin = "C:\gtk-build\gtk\x64\release\bin"
$env:Path = "$gtkBin;" + $env:Path
$env:GI_TYPELIB_PATH = "C:\gtk-build\gtk\x64\release\lib\girepository-1.0"

# Install pytest if needed
Write-Host "Ensuring pytest is installed..." -ForegroundColor Yellow
python -m pip install --quiet pytest pytest-json-report

# Run tests
$sharedDir = Split-Path $PSScriptRoot -Parent
$testPath = Join-Path $sharedDir "tests\test_glib_with_pytest.py"
$reportPath = Join-Path $sharedDir "test-report.json"
Write-Host "Running: pytest $testPath`n" -ForegroundColor Yellow
python -m pytest $testPath -v --tb=short --json-report --json-report-file="$reportPath" --json-report-indent=2

$endTime = Get-Date
$duration = $endTime - $startTime
Write-Host "`n=== Tests Complete ===" -ForegroundColor Green
Write-Host "Duration: $($duration.ToString('mm\:ss'))" -ForegroundColor Gray
Write-Host "Report saved to: $reportPath" -ForegroundColor Cyan
