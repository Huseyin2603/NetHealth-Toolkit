#Requires -Version 7.0
<#
.SYNOPSIS
    NetHealth-Toolkit - Ana Orkestrasyon Scripti
.DESCRIPTION
    Tum modulleri (Scanner, Database, SecurityAudit) birlestirerek
    tek bir komutla ag taramasi, yeni cihaz tespiti, pasif cihaz
    isaretlemesi ve guvenlik denetimi gerceklestirir.
.PARAMETER Subnet
    Taranacak subnet (ornek: 192.168.1)
.PARAMETER ThrottleLimit
    Paralel is sayisi (varsayilan: 50)
.PARAMETER PgHost
    PostgreSQL sunucu adresi (varsayilan: 127.0.0.1)
.PARAMETER PgPort
    PostgreSQL portu (varsayilan: 5432)
.PARAMETER PgUser
    PostgreSQL kullanici adi (varsayilan: postgres)
.PARAMETER PgPassword
    PostgreSQL sifresi
.PARAMETER NoAudit
    Guvenlik port taramasini atla
.EXAMPLE
    .\Main.ps1 -PgPassword "sifre123"
    .\Main.ps1 -Subnet "10.0.0" -PgPassword "sifre123"
    .\Main.ps1 -NoAudit -PgPassword "sifre123"
#>

param(
    [string]$Subnet       = "192.168.1",
    [int]$ThrottleLimit   = 50,
    [string]$PgHost       = "127.0.0.1",
    [int]$PgPort          = 5432,
    [string]$PgUser       = "postgres",
    [string]$PgPassword   = "",
    [switch]$NoAudit
)

$ErrorActionPreference = "Stop"
$totalStopwatch = [System.Diagnostics.Stopwatch]::StartNew()

# ============================================================
#  BANNER
# ============================================================
Clear-Host
Write-Host ""
Write-Host "  ╔══════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "  ║                                                      ║" -ForegroundColor Cyan
Write-Host "  ║        ███╗   ██╗███████╗████████╗                   ║" -ForegroundColor Cyan
Write-Host "  ║        ████╗  ██║██╔════╝╚══██╔══╝                   ║" -ForegroundColor Cyan
Write-Host "  ║        ██╔██╗ ██║█████╗     ██║                      ║" -ForegroundColor Cyan
Write-Host "  ║        ██║╚██╗██║██╔══╝     ██║                      ║" -ForegroundColor Cyan
Write-Host "  ║        ██║ ╚████║███████╗   ██║                      ║" -ForegroundColor Cyan
Write-Host "  ║        ╚═╝  ╚═══╝╚══════╝   ╚═╝                      ║" -ForegroundColor Cyan
Write-Host "  ║              H E A L T H - T O O L K I T             ║" -ForegroundColor DarkCyan
Write-Host "  ║                                                      ║" -ForegroundColor Cyan
Write-Host "  ╠══════════════════════════════════════════════════════╣" -ForegroundColor Cyan
Write-Host "  ║  Ag Tarayici + Guvenlik Denetim + Cihaz Takip       ║" -ForegroundColor White
Write-Host "  ╚══════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""

# ============================================================
#  MODUL YUKLEME
# ============================================================
Write-Host "  ┌─ Modul Yukleme ────────────────────────────────────┐" -ForegroundColor DarkGray

$modulePath = $PSScriptRoot
try {
    Import-Module (Join-Path $modulePath "Database.psm1") -Force
    Write-Host "  │  [+] Database.psm1      yuklenildi               │" -ForegroundColor Green
} catch {
    Write-Host "  │  [!] Database.psm1      HATA: $_                  " -ForegroundColor Red
    exit 1
}

try {
    Import-Module (Join-Path $modulePath "SecurityAudit.psm1") -Force
    Write-Host "  │  [+] SecurityAudit.psm1 yuklenildi               │" -ForegroundColor Green
} catch {
    Write-Host "  │  [!] SecurityAudit.psm1 HATA: $_                  " -ForegroundColor Red
    exit 1
}

Write-Host "  └────────────────────────────────────────────────────┘" -ForegroundColor DarkGray
Write-Host ""

# ============================================================
#  FAZA 1: VERITABANI HAZIRLIK + ONCEKI KAYITLAR
# ============================================================
Write-Host "  ══════════════════════════════════════════════════════" -ForegroundColor DarkCyan
Write-Host "   FAZA 1 :: Veritabani Baglantisi & Onceki Kayitlar" -ForegroundColor Cyan
Write-Host "  ══════════════════════════════════════════════════════" -ForegroundColor DarkCyan
Write-Host ""

$dbParams = @{
    PgHost   = $PgHost
    Port     = $PgPort
    Username = $PgUser
    Password = $PgPassword
}

try {
    Initialize-Database @dbParams
} catch {
    Write-Host "  [!] Veritabani baglanti hatasi: $_" -ForegroundColor Red
    Write-Host "  [!] PgPassword parametresini kontrol edin." -ForegroundColor DarkYellow
    exit 1
}

# Onceki kayitlari cek
$previousDevices = @()
try {
    $previousDevices = @(Get-SavedDevices @dbParams)
} catch {
    # Ilk calistirmada tablo bos olabilir
}

$previousActiveIPs = @($previousDevices | Where-Object { $_.Status -eq 'Active' } | ForEach-Object { $_.IP })
$previousAllIPs    = @($previousDevices | ForEach-Object { $_.IP })

if ($previousDevices.Count -gt 0) {
    Write-Host "  ┌─ Onceki Tarama Kayitlari ──────────────────────────┐" -ForegroundColor DarkCyan
    Write-Host ("  │  Kayitli cihaz (toplam)  : {0,-25}│" -f $previousDevices.Count) -ForegroundColor White
    Write-Host ("  │  Aktif cihaz             : {0,-25}│" -f @($previousDevices | Where-Object { $_.Status -eq 'Active' }).Count) -ForegroundColor Green
    Write-Host ("  │  Pasif cihaz             : {0,-25}│" -f @($previousDevices | Where-Object { $_.Status -eq 'Passive' }).Count) -ForegroundColor DarkGray
    Write-Host ("  │  Son tarama              : {0,-25}│" -f ($previousDevices | Sort-Object LastSeen -Descending | Select-Object -First 1).LastSeen) -ForegroundColor Yellow
    Write-Host "  └────────────────────────────────────────────────────┘" -ForegroundColor DarkCyan
} else {
    Write-Host "  [*] Ilk tarama - veritabaninda onceki kayit yok." -ForegroundColor Yellow
}

Write-Host ""

# ============================================================
#  FAZA 2: AG TARAMASI (Paralel Ping)
# ============================================================
Write-Host "  ══════════════════════════════════════════════════════" -ForegroundColor DarkCyan
Write-Host "   FAZA 2 :: Ag Taramasi ($Subnet.0/24)" -ForegroundColor Cyan
Write-Host "  ══════════════════════════════════════════════════════" -ForegroundColor DarkCyan
Write-Host ""
Write-Host "  [*] 254 IP adresi paralel taranıyor (limit: $ThrottleLimit)..." -ForegroundColor Yellow
Write-Host ""

$scanStopwatch = [System.Diagnostics.Stopwatch]::StartNew()

$ipRange = 1..254
$scanResults = $ipRange | ForEach-Object -Parallel {
    $ip = "$using:Subnet.$_"
    $ping = Test-Connection -TargetName $ip -Count 1 -TimeoutSeconds 1 -ErrorAction SilentlyContinue

    if ($ping -and $ping.Status -eq 'Success') {
        $hostname = try {
            ([System.Net.Dns]::GetHostEntry($ip)).HostName
        } catch { "-" }

        $mac = try {
            $neighbor = Get-NetNeighbor -IPAddress $ip -ErrorAction SilentlyContinue |
                        Where-Object { $_.LinkLayerAddress -and $_.LinkLayerAddress -ne '' }
            if ($neighbor) { ($neighbor.LinkLayerAddress).ToUpper() } else { "-" }
        } catch { "-" }

        [PSCustomObject]@{
            IP       = $ip
            Hostname = $hostname
            MAC      = $mac
            SortKey  = [int]($ip.Split('.')[-1])
        }
    }
} -ThrottleLimit $ThrottleLimit

$scanStopwatch.Stop()

if (-not $scanResults -or @($scanResults).Count -eq 0) {
    Write-Host "  [!] Hicbir aktif cihaz bulunamadi. Tarama sonlandirildi." -ForegroundColor Red
    Write-Host ""
    exit 0
}

$sorted = @($scanResults | Sort-Object SortKey)
$currentActiveIPs = @($sorted | ForEach-Object { $_.IP })

# --- Aktif Cihaz Tablosu ---
Write-Host "  ┌──────────────────┬────────────────────────────────┬───────────────────┐" -ForegroundColor DarkCyan
Write-Host ("  │ {0,-16} │ {1,-30} │ {2,-17} │" -f "IP Adresi", "Hostname", "MAC Adresi") -ForegroundColor DarkCyan
Write-Host "  ├──────────────────┼────────────────────────────────┼───────────────────┤" -ForegroundColor DarkCyan

foreach ($device in $sorted) {
    $hostnameText = if ($device.Hostname.Length -gt 30) { $device.Hostname.Substring(0,27) + "..." } else { $device.Hostname }

    $color = if ($device.IP -match '\.1$')   { "Green" }
             elseif ($device.MAC -eq "-")    { "DarkGray" }
             else                            { "White" }

    Write-Host ("  │ {0,-16} │ {1,-30} │ {2,-17} │" -f $device.IP, $hostnameText, $device.MAC) -ForegroundColor $color
}

Write-Host "  └──────────────────┴────────────────────────────────┴───────────────────┘" -ForegroundColor DarkCyan
Write-Host ""
Write-Host "  [+] $($sorted.Count) aktif cihaz bulundu ($([math]::Round($scanStopwatch.Elapsed.TotalSeconds, 2)) sn)" -ForegroundColor Green
Write-Host ""

# ============================================================
#  FAZA 3: YENI CIHAZ TESPITI & PASIF ISARETLEME
# ============================================================
Write-Host "  ══════════════════════════════════════════════════════" -ForegroundColor DarkCyan
Write-Host "   FAZA 3 :: Cihaz Degisiklik Analizi" -ForegroundColor Cyan
Write-Host "  ══════════════════════════════════════════════════════" -ForegroundColor DarkCyan
Write-Host ""

# --- 3a: Veritabanina kaydet (UPSERT) ---
try {
    $dbResult = Save-ScanResults -Devices $sorted @dbParams

    Write-Host "  ┌─ Veritabani Guncelleme ────────────────────────────┐" -ForegroundColor Magenta
    Write-Host ("  │  Yeni eklenen   : {0,-34}│" -f $dbResult.Inserted) -ForegroundColor White
    Write-Host ("  │  Guncellenen    : {0,-34}│" -f $dbResult.Updated) -ForegroundColor White
    Write-Host ("  │  Toplam islem   : {0,-34}│" -f $dbResult.Total) -ForegroundColor White
    Write-Host "  └────────────────────────────────────────────────────┘" -ForegroundColor Magenta
    Write-Host ""
} catch {
    Write-Host "  [!] DB kayit hatasi: $_" -ForegroundColor Red
}

# --- 3b: Yeni cihaz uyarilari ---
$newDeviceIPs = @($currentActiveIPs | Where-Object { $_ -notin $previousAllIPs })

if ($newDeviceIPs.Count -gt 0) {
    Write-Host "  ╔══════════════════════════════════════════════════════╗" -ForegroundColor Yellow
    Write-Host "  ║   ⚠  DIKKAT: Aga yeni cihaz(lar) katildi!          ║" -ForegroundColor Yellow
    Write-Host "  ╠══════════════════════════════════════════════════════╣" -ForegroundColor Yellow

    foreach ($newIP in $newDeviceIPs) {
        $dev = $sorted | Where-Object { $_.IP -eq $newIP }
        $hn  = if ($dev.Hostname) { $dev.Hostname } else { "-" }
        $mc  = if ($dev.MAC)      { $dev.MAC }      else { "-" }

        Write-Host ("  ║  >> {0,-15} │ {1,-20} │ {2,-8} ║" -f $newIP, $hn, $mc) -ForegroundColor Yellow
    }

    Write-Host "  ╠══════════════════════════════════════════════════════╣" -ForegroundColor Yellow
    Write-Host ("  ║  Toplam yeni cihaz: {0,-34}║" -f $newDeviceIPs.Count) -ForegroundColor Yellow
    Write-Host "  ╚══════════════════════════════════════════════════════╝" -ForegroundColor Yellow
    Write-Host ""
} else {
    Write-Host "  [+] Yeni cihaz tespit edilmedi - ag durumu stabil." -ForegroundColor Green
    Write-Host ""
}

# --- 3c: Yeniden aktif olan cihazlar (Passive -> Active) ---
$reactivatedIPs = @($currentActiveIPs | Where-Object {
    $_ -in $previousAllIPs -and
    ($previousDevices | Where-Object { $_.IP -eq $_ -and $_.Status -eq 'Passive' }).Count -gt 0
})

if ($reactivatedIPs.Count -gt 0) {
    Write-Host "  ┌─ Yeniden Aktif Olan Cihazlar ──────────────────────┐" -ForegroundColor Green
    foreach ($rIP in $reactivatedIPs) {
        $dev = $sorted | Where-Object { $_.IP -eq $rIP }
        Write-Host ("  │  ↑ {0,-15} ({1})  " -f $rIP, $dev.Hostname) -ForegroundColor Green
    }
    Write-Host ("  │  Toplam: {0,-43}│" -f $reactivatedIPs.Count) -ForegroundColor Green
    Write-Host "  └────────────────────────────────────────────────────┘" -ForegroundColor Green
    Write-Host ""
}

# --- 3d: Pasif cihazlari isaretle (artik cevap vermeyenler) ---
try {
    $passiveResult = Set-DevicesPassive -ActiveIPs $currentActiveIPs @dbParams

    if ($passiveResult.Count -gt 0) {
        Write-Host "  ╔══════════════════════════════════════════════════════╗" -ForegroundColor DarkGray
        Write-Host "  ║   Agdan Ayrilan Cihazlar (Pasif Isaretlendi)        ║" -ForegroundColor DarkGray
        Write-Host "  ╠══════════════════════════════════════════════════════╣" -ForegroundColor DarkGray

        foreach ($passiveIP in $passiveResult.Devices) {
            $prev = $previousDevices | Where-Object { $_.IP -eq $passiveIP }
            $hn   = if ($prev) { $prev.Hostname } else { "-" }

            Write-Host ("  ║  ↓ {0,-15} │ {1,-30}     ║" -f $passiveIP, $hn) -ForegroundColor DarkGray
        }

        Write-Host "  ╠══════════════════════════════════════════════════════╣" -ForegroundColor DarkGray
        Write-Host ("  ║  Toplam pasif: {0,-39}║" -f $passiveResult.Count) -ForegroundColor DarkGray
        Write-Host "  ╚══════════════════════════════════════════════════════╝" -ForegroundColor DarkGray
        Write-Host ""
    } else {
        Write-Host "  [+] Agdan ayrilan cihaz yok - tum cihazlar aktif." -ForegroundColor Green
        Write-Host ""
    }
} catch {
    Write-Host "  [!] Pasif isaretleme hatasi: $_" -ForegroundColor Red
}

# ============================================================
#  FAZA 4: GUVENLIK DENETIMI
# ============================================================
if (-not $NoAudit) {
    Write-Host "  ══════════════════════════════════════════════════════" -ForegroundColor DarkCyan
    Write-Host "   FAZA 4 :: Guvenlik Denetimi (Port Taramasi)" -ForegroundColor Cyan
    Write-Host "  ══════════════════════════════════════════════════════" -ForegroundColor DarkCyan

    try {
        $auditResults = Invoke-SecurityAudit -Devices $sorted -ThrottleLimit $ThrottleLimit

        # Audit sonuclarini DB'ye kaydet
        try {
            Save-AuditResults -AuditResults $auditResults @dbParams
        } catch {
            Write-Host "  [!] Audit DB kayit hatasi: $_" -ForegroundColor Red
        }
    } catch {
        Write-Host "  [!] Guvenlik taramasi hatasi: $_" -ForegroundColor Red
    }
} else {
    Write-Host "  ══════════════════════════════════════════════════════" -ForegroundColor DarkGray
    Write-Host "   FAZA 4 :: Guvenlik Denetimi (Atlanıyor - NoAudit)" -ForegroundColor DarkGray
    Write-Host "  ══════════════════════════════════════════════════════" -ForegroundColor DarkGray
    Write-Host ""
}

# ============================================================
#  FAZA 5: GENEL DURUM RAPORU
# ============================================================
$totalStopwatch.Stop()

# DB'den guncel durumu cek
$finalDevices = @()
try {
    $finalDevices = @(Get-SavedDevices @dbParams)
} catch {}

$activeCount  = @($finalDevices | Where-Object { $_.Status -eq 'Active' }).Count
$passiveCount = @($finalDevices | Where-Object { $_.Status -eq 'Passive' }).Count
$totalCount   = $finalDevices.Count

Write-Host "  ╔══════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "  ║              GENEL DURUM RAPORU                      ║" -ForegroundColor Cyan
Write-Host "  ╠══════════════════════════════════════════════════════╣" -ForegroundColor Cyan
Write-Host ("  ║                                                      ║") -ForegroundColor Cyan
Write-Host ("  ║  Taranan subnet      : {0,-30} ║" -f "$Subnet.0/24") -ForegroundColor White
Write-Host ("  ║  Toplam kayitli      : {0,-30} ║" -f $totalCount) -ForegroundColor White
Write-Host ("  ║  Aktif cihaz         : {0,-30} ║" -f $activeCount) -ForegroundColor Green
Write-Host ("  ║  Pasif cihaz         : {0,-30} ║" -f $passiveCount) -ForegroundColor $(if ($passiveCount -gt 0) { "DarkGray" } else { "Green" })
Write-Host ("  ║  Bu taramada yeni    : {0,-30} ║" -f $newDeviceIPs.Count) -ForegroundColor $(if ($newDeviceIPs.Count -gt 0) { "Yellow" } else { "White" })
Write-Host ("  ║                                                      ║") -ForegroundColor Cyan
Write-Host ("  ║  Toplam sure         : {0,-30} ║" -f "$([math]::Round($totalStopwatch.Elapsed.TotalSeconds, 2)) saniye") -ForegroundColor White
Write-Host ("  ║                                                      ║") -ForegroundColor Cyan
Write-Host "  ╚══════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""

# --- Veritabanindaki Tum Cihazlar Tablosu ---
if ($finalDevices.Count -gt 0) {
    Write-Host "  ┌──────────────────┬──────────────────────────┬───────────────────┬─────────────────────┬──────────┐" -ForegroundColor DarkCyan
    Write-Host ("  │ {0,-16} │ {1,-24} │ {2,-17} │ {3,-19} │ {4,-8} │" -f "IP Adresi", "Hostname", "MAC Adresi", "Son Gorulme", "Durum") -ForegroundColor DarkCyan
    Write-Host "  ├──────────────────┼──────────────────────────┼───────────────────┼─────────────────────┼──────────┤" -ForegroundColor DarkCyan

    foreach ($dev in $finalDevices) {
        $hn = if ($dev.Hostname.Length -gt 24) { $dev.Hostname.Substring(0,21) + "..." } else { $dev.Hostname }

        $statusLabel = $dev.Status
        $rowColor = switch ($dev.Status) {
            "Active"  { if ($dev.IP -in $newDeviceIPs) { "Yellow" } else { "White" } }
            "Passive" { "DarkGray" }
            default   { "White" }
        }

        $statusColor = switch ($dev.Status) {
            "Active"  { "Green" }
            "Passive" { "DarkGray" }
            default   { "White" }
        }

        Write-Host ("  │ {0,-16} │ {1,-24} │ {2,-17} │ {3,-19} │ " -f $dev.IP, $hn, $dev.MAC, $dev.LastSeen) -ForegroundColor $rowColor -NoNewline
        Write-Host ("{0,-8}" -f $statusLabel) -ForegroundColor $statusColor -NoNewline
        Write-Host " │" -ForegroundColor $rowColor
    }

    Write-Host "  └──────────────────┴──────────────────────────┴───────────────────┴─────────────────────┴──────────┘" -ForegroundColor DarkCyan
}

Write-Host ""
Write-Host "  Tarama tamamlandi. Sonraki tarama icin tekrar calistirin." -ForegroundColor DarkGray
Write-Host ""
