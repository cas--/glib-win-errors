# Run the GLib socket bug tests
# This tests the OUT event re-registration bug

$startTime = Get-Date
Write-Host "=== Running GLib Socket Bug Tests ===" -ForegroundColor Green
Write-Host "Started at: $startTime`n" -ForegroundColor Gray

# Ensure GTK bin is in PATH
$gtkBin = "C:\gtk-build\gtk\x64\release\bin"
$env:Path = "$gtkBin;" + $env:Path

# Run the test
$testPath = Join-Path $PSScriptRoot "test_glib_socket_bug.py"
Write-Host "Running: python $testPath`n" -ForegroundColor Yellow
python $testPath

$endTime = Get-Date
$duration = $endTime - $startTime
Write-Host "`n=== Tests Complete ===" -ForegroundColor Green
Write-Host "Duration: $($duration.ToString('mm\:ss'))" -ForegroundColor Gray
