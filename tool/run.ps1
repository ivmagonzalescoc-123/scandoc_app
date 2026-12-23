<#
Runs ScanDoc against the API on this PC, whatever its current IP address is.

  .\tool\run.ps1              Android emulator, or phone plugged in by USB
  .\tool\run.ps1 -Wifi        Device on the same Wi-Fi (finds this PC's IP)
  .\tool\run.ps1 -Port 8080   API on another port

Other arguments go to flutter run, for example: .\tool\run.ps1 -d emulator-5554
#>
param(
    [switch]$Wifi,
    [int]$Port = 8000,
    [Parameter(ValueFromRemainingArguments = $true)][string[]]$FlutterArgs
)

$apiHost = '127.0.0.1'
if ($Wifi) {
    # The adapter that has a gateway is the real network, not a virtual one.
    $net = Get-NetIPConfiguration |
        Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq 'Up' } |
        Sort-Object { $_.NetIPv4Interface.InterfaceMetric } |
        Select-Object -First 1
    if (-not $net) { Write-Error 'No active network connection found.'; exit 1 }
    $apiHost = @($net.IPv4Address)[0].IPAddress
} else {
    $adb = (Get-Command adb -ErrorAction SilentlyContinue).Source
    if (-not $adb) { $adb = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe' }
    if (-not (Test-Path $adb)) { Write-Error 'adb was not found. Install Android platform-tools or use -Wifi.'; exit 1 }
    $devices = @(& $adb devices | Select-Object -Skip 1 | Where-Object { $_ -match '\tdevice$' } | ForEach-Object { ($_ -split '\t')[0] })
    if (-not $devices) { Write-Error 'No Android device is connected. Start the emulator or plug in a phone.'; exit 1 }
    foreach ($device in $devices) { & $adb -s $device reverse "tcp:$Port" "tcp:$Port" | Out-Null }
}

$url = "http://${apiHost}:$Port/api"
Write-Host "API: $url"
Set-Location (Split-Path $PSScriptRoot)
flutter run "--dart-define=API_URL=$url" @FlutterArgs
