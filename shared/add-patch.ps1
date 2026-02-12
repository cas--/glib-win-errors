# Add our patch to gvsbuild's glib-base project configuration only
# The GLib class (overlay) doesn't need it since glib-base does the actual build

$glibPy = "C:\gtk-build\github\gvsbuild\gvsbuild\projects\glib.py"
$content = Get-Content $glibPy -Raw
$patchName = "003-fix-socket-reregistration.patch"

# First remove any existing registration (in case it was added to both classes)
$content = $content -replace ",\n\s*`"$patchName`"", ""
$content = $content -replace ",`n\s*`"$patchName`"", ""

# Now add it only to the GLibBase class (first occurrence of the patches list)
$firstPatchList = $true
$content = $content -replace '("002-gtask-fix-g_task_run_in_thread\.patch",)', {
    if ($firstPatchList) {
        $script:firstPatchList = $false
        "$($_.Value)`n                `"$patchName`","
    } else {
        $_.Value
    }
}

Set-Content $glibPy $content -NoNewline
Write-Host "Patch registered in GLibBase only"

# Verify
$verify = Get-Content $glibPy -Raw
$count = ([regex]::Matches($verify, [regex]::Escape($patchName))).Count
Write-Host "Patch appears $count time(s) in glib.py"
