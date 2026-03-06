#Requires -Version 7.0
<#
.SYNOPSIS
    NetHealth-Toolkit - Guvenlik Denetim Modulu
.DESCRIPTION
    Aktif cihazlar uzerinde kritik port taramasi yapar.
    Riskli portlari (RDP, FTP, Telnet vb.) kirmizi uyari ile raporlar.
    Sonuclari PostgreSQL veritabanindaki Devices tablosuna OpenPorts olarak yazar.
.PARAMETER Devices
    Taranacak cihaz listesi (IP property iceren PSCustomObject dizisi)
.PARAMETER Ports
    Taranacak port listesi (varsayilan: 21,22,23,25,53,80,443,445,1433,3306,3389,5432,5900,8080)
.PARAMETER TimeoutMs
    Her port icin baglanti zaman asimi (ms) (varsayilan: 300)
.PARAMETER ThrottleLimit
    Paralel tarama limiti (varsayilan: 30)
.EXAMPLE
    Import-Module .\SecurityAudit.psm1
    $devices = @([PSCustomObject]@{ IP = "192.168.1.1" })
    Invoke-SecurityAudit -Devices $devices
#>

# ============================================================
#  Port Risk Tanimlari
# ============================================================
$script:PortDefinitions = @{
    21   = @{ Name = "FTP";       Risk = "High";   Reason = "Sifresiz dosya transferi, kimlik bilgisi sizintisi" }
    22   = @{ Name = "SSH";       Risk = "Medium"; Reason = "Brute-force saldiri hedefi" }
    23   = @{ Name = "Telnet";    Risk = "High";   Reason = "Sifresiz iletisim, tum trafik acik metin" }
    25   = @{ Name = "SMTP";      Risk = "Medium"; Reason = "Spam relay, e-posta spoofing riski" }
    53   = @{ Name = "DNS";       Risk = "Medium"; Reason = "DNS amplification, zone transfer riski" }
    80   = @{ Name = "HTTP";      Risk = "Low";    Reason = "Sifresiz web trafigi" }
    443  = @{ Name = "HTTPS";     Risk = "Low";    Reason = "Web servisi acik" }
    445  = @{ Name = "SMB";       Risk = "High";   Reason = "Ransomware yayilimi, EternalBlue" }
    1433 = @{ Name = "MSSQL";     Risk = "High";   Reason = "Veritabani dogrudan erisime acik" }
    3306 = @{ Name = "MySQL";     Risk = "High";   Reason = "Veritabani dogrudan erisime acik" }
    3389 = @{ Name = "RDP";       Risk = "High";   Reason = "Uzak masaustu, brute-force ve exploit hedefi" }
    5432 = @{ Name = "PostgreSQL";Risk = "High";   Reason = "Veritabani dogrudan erisime acik" }
    5900 = @{ Name = "VNC";       Risk = "High";   Reason = "Uzak erisim, genellikle zayif kimlik dogrulama" }
    8080 = @{ Name = "HTTP-Alt";  Risk = "Medium"; Reason = "Alternatif web servisi, yonetim paneli olabilir" }
}

# ============================================================
#  Tek Port Tarama (TCP Connect)
# ============================================================
function Test-Port {
    param(
        [string]$IP,
        [int]$Port,
        [int]$TimeoutMs = 300
    )

    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $task = $client.ConnectAsync($IP, $Port)
        $completed = $task.Wait($TimeoutMs)

        if ($completed -and $client.Connected) {
            $client.Close()
            return $true
        }
        $client.Close()
        return $false
    } catch {
        return $false
    }
}

# ============================================================
#  Ana Guvenlik Taramasi
# ============================================================
function Invoke-SecurityAudit {
    <#
    .SYNOPSIS
        Aktif cihazlar uzerinde paralel port taramasi yapar ve risk analizi sunar.
    #>
    param(
        [Parameter(Mandatory)]
        [array]$Devices,

        [int[]]$Ports = @(21, 22, 23, 25, 53, 80, 443, 445, 1433, 3306, 3389, 5432, 5900, 8080),

        [int]$TimeoutMs     = 300,
        [int]$ThrottleLimit = 30
    )

    Write-Host ""
    Write-Host "  ╔══════════════════════════════════════════════╗" -ForegroundColor Red
    Write-Host "  ║       NetHealth-Toolkit :: SecurityAudit     ║" -ForegroundColor Red
    Write-Host "  ║          Kritik Port Tarayici v1.0           ║" -ForegroundColor Red
    Write-Host "  ╚══════════════════════════════════════════════╝" -ForegroundColor Red
    Write-Host ""
    Write-Host "  [*] Taranan portlar : $($Ports -join ', ')" -ForegroundColor Yellow
    Write-Host "  [*] Cihaz sayisi   : $($Devices.Count)" -ForegroundColor Yellow
    Write-Host "  [*] Timeout        : ${TimeoutMs}ms" -ForegroundColor Yellow
    Write-Host "  [*] Port taramasi baslatiliyor..." -ForegroundColor Yellow
    Write-Host ""

    $auditStopwatch = [System.Diagnostics.Stopwatch]::StartNew()

    # --- Her cihaz-port cifti icin tarama gorevleri olustur ---
    $scanTasks = @()
    foreach ($device in $Devices) {
        foreach ($port in $Ports) {
            $scanTasks += [PSCustomObject]@{
                IP   = $device.IP
                Port = $port
            }
        }
    }

    # --- Paralel port taramasi ---
    $portResults = $scanTasks | ForEach-Object -Parallel {
        $ip   = $_.IP
        $port = $_.Port
        $tms  = $using:TimeoutMs

        try {
            $client = New-Object System.Net.Sockets.TcpClient
            $task = $client.ConnectAsync($ip, $port)
            $completed = $task.Wait($tms)

            if ($completed -and $client.Connected) {
                $client.Close()
                [PSCustomObject]@{ IP = $ip; Port = $port; Open = $true }
            } else {
                $client.Close()
            }
        } catch {
            # port kapali veya hata
        }
    } -ThrottleLimit $ThrottleLimit

    $auditStopwatch.Stop()

    # --- Sonuclari cihaz bazinda grupla ---
    $auditResults = @()
    $totalOpen    = 0
    $totalHigh    = 0

    foreach ($device in $Devices) {
        $openPorts = @($portResults | Where-Object { $_.IP -eq $device.IP -and $_.Open -eq $true })

        $portDetails = @()
        foreach ($op in $openPorts) {
            $def = $script:PortDefinitions[$op.Port]
            $portDetails += [PSCustomObject]@{
                Port   = $op.Port
                Name   = if ($def) { $def.Name } else { "Unknown" }
                Risk   = if ($def) { $def.Risk } else { "Low" }
                Reason = if ($def) { $def.Reason } else { "-" }
            }
        }

        $portDetails = $portDetails | Sort-Object Port

        $auditResults += [PSCustomObject]@{
            IP          = $device.IP
            Hostname    = $device.Hostname
            MAC         = $device.MAC
            OpenPorts   = $portDetails
            PortString  = if ($portDetails.Count -gt 0) { ($portDetails | ForEach-Object { "$($_.Port)/$($_.Name)" }) -join ", " } else { "-" }
        }

        $totalOpen += $portDetails.Count
        $totalHigh += @($portDetails | Where-Object { $_.Risk -eq "High" }).Count
    }

    # ============================================================
    #  Detayli Rapor Ciktisi
    # ============================================================

    foreach ($entry in ($auditResults | Sort-Object IP)) {
        if ($entry.OpenPorts.Count -eq 0) {
            Write-Host "  ──────────────────────────────────────────────" -ForegroundColor DarkGray
            Write-Host "  $($entry.IP) ($($entry.Hostname))" -ForegroundColor DarkGray
            Write-Host "    Acik port bulunamadi." -ForegroundColor DarkGray
            continue
        }

        # Cihaz basligini risk durumuna gore renklendir
        $hasHigh = ($entry.OpenPorts | Where-Object { $_.Risk -eq "High" }).Count -gt 0

        Write-Host "  ──────────────────────────────────────────────" -ForegroundColor $(if ($hasHigh) { "Red" } else { "DarkCyan" })
        Write-Host "  $($entry.IP) ($($entry.Hostname))" -ForegroundColor $(if ($hasHigh) { "Red" } else { "White" })

        if ($hasHigh) {
            Write-Host "  ⚠  UYARI: Bu cihazda yuksek riskli portlar acik!" -ForegroundColor Red
        }

        # Port tablosu
        Write-Host "  ┌────────┬─────────────┬──────────┬─────────────────────────────────────────┐" -ForegroundColor DarkCyan
        Write-Host ("  │ {0,-6} │ {1,-11} │ {2,-8} │ {3,-39} │" -f "Port", "Servis", "Risk", "Aciklama") -ForegroundColor DarkCyan
        Write-Host "  ├────────┼─────────────┼──────────┼─────────────────────────────────────────┤" -ForegroundColor DarkCyan

        foreach ($p in $entry.OpenPorts) {
            $riskColor = switch ($p.Risk) {
                "High"   { "Red"     }
                "Medium" { "Yellow"  }
                "Low"    { "Green"   }
                default  { "White"   }
            }

            $riskLabel = switch ($p.Risk) {
                "High"   { "YUKSEK"  }
                "Medium" { "ORTA"    }
                "Low"    { "DUSUK"   }
                default  { $p.Risk   }
            }

            $reason = if ($p.Reason.Length -gt 39) { $p.Reason.Substring(0,36) + "..." } else { $p.Reason }

            Write-Host ("  │ {0,-6} │ {1,-11} │ " -f $p.Port, $p.Name) -ForegroundColor White -NoNewline
            Write-Host ("{0,-8}" -f $riskLabel) -ForegroundColor $riskColor -NoNewline
            Write-Host (" │ {0,-39} │" -f $reason) -ForegroundColor $riskColor
        }

        Write-Host "  └────────┴─────────────┴──────────┴─────────────────────────────────────────┘" -ForegroundColor DarkCyan
    }

    # ============================================================
    #  Genel Ozet
    # ============================================================
    Write-Host ""
    Write-Host "  ╔══════════════════════════════════════════════╗" -ForegroundColor $(if ($totalHigh -gt 0) { "Red" } else { "Green" })
    Write-Host "  ║            Guvenlik Taramasi Ozeti           ║" -ForegroundColor $(if ($totalHigh -gt 0) { "Red" } else { "Green" })
    Write-Host "  ╠══════════════════════════════════════════════╣" -ForegroundColor $(if ($totalHigh -gt 0) { "Red" } else { "Green" })
    Write-Host ("  ║  Taranan cihaz        : {0,-20} ║" -f $Devices.Count) -ForegroundColor White
    Write-Host ("  ║  Toplam acik port     : {0,-20} ║" -f $totalOpen) -ForegroundColor White
    Write-Host ("  ║  Yuksek riskli port   : {0,-20} ║" -f $totalHigh) -ForegroundColor $(if ($totalHigh -gt 0) { "Red" } else { "Green" })
    Write-Host ("  ║  Tarama suresi        : {0,-20} ║" -f "$([math]::Round($auditStopwatch.Elapsed.TotalSeconds, 2)) sn") -ForegroundColor White
    Write-Host "  ╚══════════════════════════════════════════════╝" -ForegroundColor $(if ($totalHigh -gt 0) { "Red" } else { "Green" })

    if ($totalHigh -gt 0) {
        Write-Host ""
        Write-Host "  ██████████████████████████████████████████████" -ForegroundColor Red
        Write-Host "  ██  KRITIK: $totalHigh adet yuksek riskli acik port  ██" -ForegroundColor Red
        Write-Host "  ██  tespit edildi! Acil inceleme gerekli.   ██" -ForegroundColor Red
        Write-Host "  ██████████████████████████████████████████████" -ForegroundColor Red
    }

    Write-Host ""

    # Sonuclari dondur (DB kaydi ve Scanner entegrasyonu icin)
    return $auditResults
}

# ============================================================
#  Audit Sonuclarini Veritabanina Kaydet
# ============================================================
function Save-AuditResults {
    <#
    .SYNOPSIS
        Port tarama sonuclarini Devices tablosundaki OpenPorts sutununa yazar.
    #>
    param(
        [Parameter(Mandatory)]
        [array]$AuditResults,
        [string]$PgHost   = "127.0.0.1",
        [int]$Port        = 5432,
        [string]$Username = "postgres",
        [string]$Password = ""
    )

    # Database modulunu yukle
    $dbModule = Join-Path $PSScriptRoot "Database.psm1"
    Import-Module $dbModule -Force

    Initialize-NpgsqlDriver

    $conn = $null
    $updatedCount = 0

    try {
        $connStr = "Host=$PgHost;Port=$Port;Database=nethealth;Username=$Username;Password=$Password"
        $conn = New-Object Npgsql.NpgsqlConnection($connStr)
        $conn.Open()

        # OpenPorts sutununu ekle (yoksa)
        $alterCmd = $conn.CreateCommand()
        $alterCmd.CommandText = @'
            DO $tag$
            BEGIN
                IF NOT EXISTS (
                    SELECT 1 FROM information_schema.columns
                    WHERE table_name = 'devices' AND column_name = 'openports'
                ) THEN
                    ALTER TABLE Devices ADD COLUMN OpenPorts TEXT DEFAULT '-';
                END IF;
            END $tag$;
'@
        $alterCmd.ExecuteNonQuery() | Out-Null

        # Her cihazin OpenPorts bilgisini guncelle
        $tx = $conn.BeginTransaction()

        foreach ($entry in $AuditResults) {
            $cmd = $conn.CreateCommand()
            $cmd.Transaction = $tx
            $cmd.CommandText = "UPDATE Devices SET OpenPorts = @ports WHERE IP = @ip"
            $cmd.Parameters.AddWithValue("ports", [string]$entry.PortString) | Out-Null
            $cmd.Parameters.AddWithValue("ip",    [string]$entry.IP)        | Out-Null

            $affected = $cmd.ExecuteNonQuery()
            $updatedCount += $affected
        }

        $tx.Commit()

        Write-Host "  ┌──────────────────────────────────────────────┐" -ForegroundColor Magenta
        Write-Host "  │       OpenPorts Veritabanina Kaydedildi      │" -ForegroundColor Magenta
        Write-Host "  ├──────────────────────────────────────────────┤" -ForegroundColor Magenta
        Write-Host ("  │  Guncellenen cihaz : {0,-24}│" -f $updatedCount) -ForegroundColor White
        Write-Host "  └──────────────────────────────────────────────┘" -ForegroundColor Magenta

    } catch {
        if ($tx) { try { $tx.Rollback() } catch {} }
        throw "Audit kayit hatasi: $_"
    } finally {
        if ($conn -and $conn.State -eq 'Open') { $conn.Close() }
    }
}

# ============================================================
#  Modul Fonksiyonlarini Disari Aktar
# ============================================================
Export-ModuleMember -Function Invoke-SecurityAudit,
                              Save-AuditResults,
                              Test-Port
