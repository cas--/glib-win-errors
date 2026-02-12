$env:Path = "C:\gtk-build\gtk\x64\release\bin;" + $env:Path
$env:GI_TYPELIB_PATH = "C:\gtk-build\gtk\x64\release\lib\girepository-1.0"
cd "C:\Users\Docker\Desktop\Shared"
python test_glib_socket_bug.py
