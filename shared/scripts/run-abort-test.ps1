# Run the abort connection test with GLib debug logging
$env:Path = "C:\gtk-build\gtk\x64\release\bin;" + $env:Path
$env:GI_TYPELIB_PATH = "C:\gtk-build\gtk\x64\release\lib\girepository-1.0"
$env:G_IO_WIN32_DEBUG = "1"

$sharedDir = Split-Path $PSScriptRoot -Parent
$twistedDir = Join-Path $sharedDir "twisted-source"

Push-Location $twistedDir
& python -m twisted.trial --reactor=gi twisted.internet.test.test_tcp.AbortConnectionTests_PortableGIReactorTests.test_resumeProducingThrows 2>&1
Pop-Location
