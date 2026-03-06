#Requires -Version 7.0
<#
.SYNOPSIS
    NetHealth-Toolkit - Yerel Ag Tarayici
.DESCRIPTION
    Belirtilen subnet'teki tum IP adreslerini paralel olarak pingleyerek
    aktif cihazlarin IP, Hostname ve MAC bilgilerini tablo halinde gosterir.
    Sonuclari PostgreSQL veritabanina kaydeder.
.PARAMETER Subnet
    Taranacak subnet (ornek: 192.168.1)
.PARAMETER ThrottleLimit
    Ayni anda calisacak maksimum paralel is sayisi (varsayilan: 50)
.PARAMETER PgHost
    PostgreSQL sunucu adresi (varsayilan: 127.0.0.1)
.PARAMETER PgPort
    PostgreSQL portu (varsayilan: 5432)
.PARAMETER PgUser
    PostgreSQL kullanici adi (varsayilan: postgres)
.PARAMETER PgPassword
    PostgreSQL sifresi
.PARAMETER NoDB
    Veritabani kaydi olmadan sadece tarama yap
.PARAMETER NoAudit
    Guvenlik port taramasi yapmadan sadece ping taramasi yap
.EXAMPLE
    .\Scanner.ps1 -PgPassword "sifre123"
    .\Scanner.ps1 -Subnet "10.0.0" -PgPassword "sifre123" -ThrottleLimit 100
    .\Scanner.ps1 -NoDB
    .\Scanner.ps1 -NoAudit -PgPassword "sifre123"
#>

param(
    [string]$Subnet       = "192.168.1",
    [int]$ThrottleLimit   = 50,
    [string]$PgHost       = "127.0.0.1",
    [int]$PgPort          = 5432,
    [string]$PgUser       = "postgres",
    [string]$PgPassword   = "",
    [switch]$NoDB,
    [switch]$NoAudit
)

# --- Banner ---
Write-Host ""
Write-Host "  ╔══════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "  ║         NetHealth-Toolkit :: Scanner         ║" -ForegroundColor Cyan
Write-Host "  ║          Yerel Ag Tarayici v1.0              ║" -ForegroundColor Cyan
Write-Host "  ╚══════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""
Write-Host "  [*] Taranan subnet : $Subnet.0/24" -ForegroundColor Yellow
Write-Host "  [*] Paralel limit  : $ThrottleLimit" -ForegroundColor Yellow
Write-Host "  [*] Veritabani     : $(if ($NoDB) { 'Devre disi' } else { 'PostgreSQL' })" -ForegroundColor Yellow
Write-Host "  [*] Guvenlik audit : $(if ($NoAudit) { 'Devre disi' } else { 'Aktif' })" -ForegroundColor Yellow
Write-Host "  [*] Tarama baslatiliyor..." -ForegroundColor Yellow
Write-Host ""

$stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

# --- Paralel Ping Taramasi ---
$ipRange = 1..254

$results = $ipRange | ForEach-Object -Parallel {
    $ip = "$using:Subnet.$_"
    $ping = Test-Connection -TargetName $ip -Count 1 -TimeoutSeconds 1 -ErrorAction SilentlyContinue

    if ($ping -and $ping.Status -eq 'Success') {
        # Hostname cozumleme
        $hostname = try {
            ([System.Net.Dns]::GetHostEntry($ip)).HostName
        } catch {
            "-"
        }

        # MAC adresi (ARP tablosundan)
        $mac = try {
            $neighbor = Get-NetNeighbor -IPAddress $ip -ErrorAction SilentlyContinue |
                        Where-Object { $_.LinkLayerAddress -and $_.LinkLayerAddress -ne '' }
            if ($neighbor) {
                ($neighbor.LinkLayerAddress).ToUpper()
            } else {
                "-"
            }
        } catch {
            "-"
        }

        [PSCustomObject]@{
            IP       = $ip
            Hostname = $hostname
            MAC      = $mac
            SortKey  = [int]($ip.Split('.')[-1])
        }
    }
} -ThrottleLimit $ThrottleLimit

$stopwatch.Stop()

# --- Sonuclari Goster ---
if ($results) {
    $sorted = $results | Sort-Object SortKey

    $totalActive = $sorted.Count

    # Tablo basligini ciz
    Write-Host "  ┌──────────────────┬────────────────────────────────┬───────────────────┐" -ForegroundColor DarkCyan
    Write-Host ("  │ {0,-16} │ {1,-30} │ {2,-17} │" -f "IP Adresi", "Hostname", "MAC Adresi") -ForegroundColor DarkCyan
    Write-Host "  ├──────────────────┼────────────────────────────────┼───────────────────┤" -ForegroundColor DarkCyan

    foreach ($device in $sorted) {
        $ipText       = $device.IP
        $hostnameText = if ($device.Hostname.Length -gt 30) { $device.Hostname.Substring(0,27) + "..." } else { $device.Hostname }
        $macText      = $device.MAC

        # Gateway veya ozel cihazlari vurgula
        $color = if ($ipText -match '\.1$') { "Green" }
                 elseif ($device.MAC -eq "-")  { "DarkGray" }
                 else { "White" }

        Write-Host ("  │ {0,-16} │ {1,-30} │ {2,-17} │" -f $ipText, $hostnameText, $macText) -ForegroundColor $color
    }

    Write-Host "  └──────────────────┴────────────────────────────────┴───────────────────┘" -ForegroundColor DarkCyan

    # --- Veritabanina Kaydet ---
    if (-not $NoDB) {
        Write-Host ""
        try {
            # Database modulunu yukle
            Import-Module (Join-Path $PSScriptRoot "Database.psm1") -Force

            # Veritabani ve tabloyu hazirla
            Initialize-Database -PgHost $PgHost -Port $PgPort -Username $PgUser -Password $PgPassword

            # Sonuclari kaydet (UPSERT)
            $dbResult = Save-ScanResults -Devices $sorted `
                                         -PgHost $PgHost -Port $PgPort `
                                         -Username $PgUser -Password $PgPassword

            Write-Host "  ┌──────────────────────────────────────────────┐" -ForegroundColor Magenta
            Write-Host "  │          Veritabani Guncellendi              │" -ForegroundColor Magenta
            Write-Host "  ├──────────────────────────────────────────────┤" -ForegroundColor Magenta
            Write-Host ("  │  Yeni eklenen   : {0,-26}│" -f $dbResult.Inserted) -ForegroundColor White
            Write-Host ("  │  Guncellenen    : {0,-26}│" -f $dbResult.Updated) -ForegroundColor White
            Write-Host ("  │  Toplam islem   : {0,-26}│" -f $dbResult.Total) -ForegroundColor White
            Write-Host "  └──────────────────────────────────────────────┘" -ForegroundColor Magenta
        } catch {
            Write-Host "  [!] Veritabani hatasi: $_" -ForegroundColor Red
            Write-Host "  [!] Tarama sonuclari terminale basildi, ancak kaydedilemedi." -ForegroundColor DarkYellow
        }
    }

    # --- Guvenlik Taramasi ---
    if (-not $NoAudit) {
        try {
            Import-Module (Join-Path $PSScriptRoot "SecurityAudit.psm1") -Force

            $auditResults = Invoke-SecurityAudit -Devices $sorted -ThrottleLimit $ThrottleLimit

            # Audit sonuclarini veritabanina kaydet
            if (-not $NoDB) {
                try {
                    Save-AuditResults -AuditResults $auditResults `
                                      -PgHost $PgHost -Port $PgPort `
                                      -Username $PgUser -Password $PgPassword
                } catch {
                    Write-Host "  [!] Audit DB kayit hatasi: $_" -ForegroundColor Red
                }
            }
        } catch {
            Write-Host "  [!] Guvenlik taramasi hatasi: $_" -ForegroundColor Red
        }
    }

    # Ozet
    Write-Host ""
    Write-Host "  ──────────────────────────────────────────────" -ForegroundColor DarkGray
    Write-Host "  [+] Aktif cihaz sayisi : $totalActive" -ForegroundColor Green
    Write-Host "  [+] Tarama suresi      : $([math]::Round($stopwatch.Elapsed.TotalSeconds, 2)) saniye" -ForegroundColor Green
    Write-Host "  ──────────────────────────────────────────────" -ForegroundColor DarkGray
} else {
    Write-Host "  [!] Hicbir aktif cihaz bulunamadi." -ForegroundColor Red
}

Write-Host ""
