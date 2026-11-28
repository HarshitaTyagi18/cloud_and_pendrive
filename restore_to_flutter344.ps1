$workspaceRoot = "c:\Users\Harshita Tyagi\Downloads\cloud_and_pendrive\cloud_and_pendrive"
$backupDir = Join-Path $workspaceRoot "_backup_flutter344_signage"

if (-not (Test-Path $backupDir)) {
    Write-Error "Flutter 3.44 backup directory not found!"
    exit 1
}

$files = @(
    "pubspec.yaml",
    "android\build.gradle",
    "android\settings.gradle",
    "android\app\build.gradle",
    "android\gradle\wrapper\gradle-wrapper.properties",
    "lib\main.dart",
    "lib\cloud\screens\player_shell.dart",
    "lib\cloud\screens\layouts\half_split_layout.dart",
    "lib\cloud\screens\layouts\menu_board_layout.dart",
    "lib\cloud\screens\layouts\sidebar_layout.dart",
    "lib\cloud\screens\layouts\triple_layout.dart",
    "lib\cloud\services\sync_service.dart",
    "lib\cloud\services\zone_content_service.dart",
    "lib\pendrive\screens\orientation_screen.dart"
)

foreach ($f in $files) {
    $src = Join-Path $backupDir $f
    $dst = Join-Path $workspaceRoot $f
    if (Test-Path $src) {
        Copy-Item -Path $src -Destination $dst -Force
        Write-Host "Restored Flutter 3.44 version: $f"
    } else {
        Write-Warning "Source not found: $src"
    }
}

Write-Host "`nAll files restored to working Flutter 3.44.8 version!"
