# Starts the F WORD server on a Windows PC so an iPhone or Android phone on the same Wi-Fi can use
# Cloud AI and Link inspiration. Double-click start-server.cmd (next to this file) to run it.
#
# - Installs the server's packages and builds it (needs Node.js 20+ from nodejs.org).
# - Asks once for your Anthropic API key and keeps it encrypted for your Windows user (DPAPI) in
#   %APPDATA%\FWord. The key never goes into the repository or the app.
# - Creates an access token for the app, so other people on the Wi-Fi cannot use your credits.
# - Prints the address and token to enter in the app's Settings.
# Plain ASCII on purpose: Windows PowerShell 5.1 reads scripts without a BOM as ANSI.

$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath $PSScriptRoot

function Say([string]$text, [string]$color = 'Gray') { Write-Host $text -ForegroundColor $color }

$onWindows = ($env:OS -eq 'Windows_NT')
$dataDir = if ($env:APPDATA) { Join-Path $env:APPDATA 'FWord' } else { Join-Path $HOME '.fword' }
New-Item -ItemType Directory -Force -Path $dataDir | Out-Null
$keyFile = Join-Path $dataDir 'anthropic-key.dpapi'
$tokenFile = Join-Path $dataDir 'access-token.txt'

# 1. Node.js
$node = Get-Command node -ErrorAction SilentlyContinue
if (-not $node) {
    Say 'Node.js belum terpasang. Pasang versi LTS dari https://nodejs.org lalu jalankan skrip ini lagi.' 'Red'
    exit 1
}
$major = [int]((& node -p 'process.versions.node.split(".")[0]').Trim())
if ($major -lt 20) {
    Say "Node.js $major terlalu lama. Pasang versi LTS (20 atau lebih baru) dari https://nodejs.org." 'Red'
    exit 1
}

# 2. Packages and build
if (-not (Test-Path 'node_modules')) {
    Say 'Memasang paket server (sekali saja)...' 'Cyan'
    & npm install --no-fund --no-audit
    if ($LASTEXITCODE -ne 0) { Say 'npm install gagal. Cek koneksi internet lalu coba lagi.' 'Red'; exit 1 }
}
Say 'Membangun server...' 'Cyan'
& npm run build --silent
if ($LASTEXITCODE -ne 0) { Say 'Build gagal (lihat pesan di atas).' 'Red'; exit 1 }

# 3. Anthropic API key (environment variable wins; otherwise the saved, encrypted copy; otherwise ask)
if (-not $env:ANTHROPIC_API_KEY) {
    $secure = $null
    if ($onWindows -and (Test-Path $keyFile)) {
        try { $secure = Get-Content -LiteralPath $keyFile | ConvertTo-SecureString } catch { $secure = $null }
        if (-not $secure) { Say 'Kunci tersimpan tidak bisa dibuka; masukkan lagi.' 'Yellow' }
    }
    if (-not $secure) {
        Say ''
        Say 'Masukkan Anthropic API key (dari https://console.anthropic.com > API keys).' 'Cyan'
        Say 'Ketikan tidak terlihat. Jangan kirim key ini ke siapa pun, termasuk di chat.' 'Gray'
        $secure = Read-Host -AsSecureString 'API key'
        if ($onWindows) {
            $secure | ConvertFrom-SecureString | Set-Content -LiteralPath $keyFile
            Say "Disimpan terenkripsi untuk user Windows ini: $keyFile" 'Gray'
        }
    }
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { $env:ANTHROPIC_API_KEY = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
    if (-not $env:ANTHROPIC_API_KEY.Trim()) { Say 'API key kosong.' 'Red'; exit 1 }
}

# 4. Access token for the app
if (-not (Test-Path $tokenFile)) {
    $bytes = New-Object byte[] 24
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    (($bytes | ForEach-Object { $_.ToString('x2') }) -join '') | Set-Content -LiteralPath $tokenFile
}
$env:FWORD_ACCESS_TOKEN = (Get-Content -LiteralPath $tokenFile -Raw).Trim()

# 5. Address on the local network
$port = if ($env:PORT) { $env:PORT } else { '8787' }
$env:PORT = $port
$env:HOST = '0.0.0.0'
$ips = @()
foreach ($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
    if ($nic.OperationalStatus -ne 'Up' -or $nic.NetworkInterfaceType -eq 'Loopback') { continue }
    $props = $nic.GetIPProperties()
    $hasGateway = @($props.GatewayAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' -and $_.Address.ToString() -ne '0.0.0.0' }).Count -gt 0
    if (-not $hasGateway) { continue }
    foreach ($addr in $props.UnicastAddresses) {
        if ($addr.Address.AddressFamily -eq 'InterNetwork') { $ips += $addr.Address.ToString() }
    }
}

Say ''
Say '=================================================================' 'Green'
Say ' Isi di aplikasi F WORD > Settings:' 'Green'
if ($ips.Count -eq 0) {
    Say '   Server address : http://<IP PC ini>:8787  (cek dengan perintah ipconfig)' 'White'
} else {
    foreach ($ip in $ips) { Say "   Server address : http://${ip}:$port" 'White' }
}
Say "   Access token   : $($env:FWORD_ACCESS_TOKEN)" 'White'
Say ' Lalu ketuk Test connection. HP harus di Wi-Fi yang sama dengan PC ini.' 'Green'
Say ' Jika Windows bertanya soal firewall untuk Node.js, centang "Private networks" lalu Allow.' 'Green'
Say ' Biarkan jendela ini terbuka selama memakai Cloud AI / Link. Tutup untuk mematikan server.' 'Green'
Say '=================================================================' 'Green'
Say ''

& node dist/src/server.js
