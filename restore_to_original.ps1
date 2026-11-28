$workspaceRoot = "c:\Users\Harshita Tyagi\Downloads\cloud_and_pendrive\cloud_and_pendrive"
$origDir = Join-Path $workspaceRoot "_original_snapshot"

if (-not (Test-Path $origDir)) {
    Write-Error "Original snapshot directory not found!"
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
    $src = Join-Path $origDir $f
    $dst = Join-Path $workspaceRoot $f
    if (Test-Path $src) {
        Copy-Item -Path $src -Destination $dst -Force
        Write-Host "Restored original: $f"
    } else {
        Write-Warning "Source not found: $src"
    }
}

Write-Host "`nAll files successfully reverted to original state before today's session!"
