#Requires -Version 7.0
<#
.SYNOPSIS
    NetHealth-Toolkit - PostgreSQL Veritabani Modulu
.DESCRIPTION
    Tarama sonuclarini PostgreSQL veritabanina kaydeder.
    Devices tablosunu olusturur, yeni cihazlari ekler,
    mevcut cihazlarin LastSeen tarihini gunceller.
.NOTES
    PostgreSQL baglantisi icin Npgsql .NET driver kullanir.
    Ilk calistirmada NuGet'ten otomatik indirilir.
#>

# ============================================================
#  Npgsql Driver Yukleyici (dotnet publish ile tam bagimlilik)
# ============================================================
function Initialize-NpgsqlDriver {
    $npgsqlLoaded = [System.AppDomain]::CurrentDomain.GetAssemblies() |
                    Where-Object { $_.GetName().Name -eq 'Npgsql' }

    if ($npgsqlLoaded) { return }

    $driverDir = Join-Path $PSScriptRoot ".npgsql-driver"
    $publishDir = Join-Path $driverDir "publish"
    $npgsqlDll = Join-Path $publishDir "Npgsql.dll"

    # Driver henuz build edilmemisse dotnet ile olustur
    if (-not (Test-Path $npgsqlDll)) {
        Write-Host "  [*] Npgsql driver ve bagimliliklari hazirlaniyor..." -ForegroundColor Yellow

        if (Test-Path $driverDir) { Remove-Item $driverDir -Recurse -Force }
        New-Item -ItemType Directory -Path $driverDir -Force | Out-Null

        # Minimal bir .NET class library projesi olustur
        $csproj = @"
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net8.0</TargetFramework>
  </PropertyGroup>
  <ItemGroup>
    <PackageReference Include="Npgsql" Version="8.0.6" />
  </ItemGroup>
</Project>
"@
        $csprojPath = Join-Path $driverDir "NpgsqlLoader.csproj"
        Set-Content -Path $csprojPath -Value $csproj -Encoding UTF8

        # Bos bir .cs dosyasi (publish icin gerekli)
        Set-Content -Path (Join-Path $driverDir "Empty.cs") -Value "" -Encoding UTF8

        try {
            # dotnet publish: Npgsql + tum bagimliliklari tek klasore toplar
            $publishOutput = dotnet publish $csprojPath `
                --configuration Release `
                --output $publishDir `
                --nologo `
                --verbosity quiet 2>&1

            if ($LASTEXITCODE -ne 0) {
                throw "dotnet publish basarisiz: $publishOutput"
            }

            Write-Host "  [+] Npgsql driver ve bagimliliklari basariyla yuklendi." -ForegroundColor Green
        } catch {
            # Temizle
            if (Test-Path $driverDir) { Remove-Item $driverDir -Recurse -Force }
            throw "Npgsql driver hazirlama hatasi: $_"
        }
    }

    if (-not (Test-Path $npgsqlDll)) {
        throw "Npgsql.dll bulunamadi: $npgsqlDll"
    }

    # publish klasorundeki TUM DLL'leri yukle (bagimliliklar dahil)
    $dlls = Get-ChildItem -Path $publishDir -Filter "*.dll" -File
    foreach ($dll in $dlls) {
        try {
            [System.Reflection.Assembly]::LoadFrom($dll.FullName) | Out-Null
        } catch {
            # Bazi sistem DLL'leri zaten yuklu olabilir, atla
        }
    }

    # Dogrulama
    $verify = [System.AppDomain]::CurrentDomain.GetAssemblies() |
              Where-Object { $_.GetName().Name -eq 'Npgsql' }
    if (-not $verify) {
        throw "Npgsql assembly yuklenemedi."
    }
}

# ============================================================
#  Baglanti Olusturucu
# ============================================================
function New-PgConnection {
    param(
        [string]$Host     = "127.0.0.1",
        [int]$Port        = 5432,
        [string]$Database = "nethealth",
        [string]$Username = "postgres",
        [string]$Password = ""
    )

    $connStr = "Host=$Host;Port=$Port;Database=$Database;Username=$Username;Password=$Password"
    $conn = New-Object Npgsql.NpgsqlConnection($connStr)
    return $conn
}

# ============================================================
#  Veritabani ve Tablo Olusturucu
# ============================================================
function Initialize-Database {
    <#
    .SYNOPSIS
        nethealth veritabanini ve Devices tablosunu olusturur.
    .PARAMETER Host
        PostgreSQL sunucu adresi (varsayilan: 127.0.0.1)
    .PARAMETER Port
        PostgreSQL portu (varsayilan: 5432)
    .PARAMETER Username
        PostgreSQL kullanici adi (varsayilan: postgres)
    .PARAMETER Password
        PostgreSQL sifresi
    #>
    param(
        [string]$PgHost   = "127.0.0.1",
        [int]$Port        = 5432,
        [string]$Username = "postgres",
        [string]$Password = ""
    )

    Initialize-NpgsqlDriver

    # --- Once 'nethealth' veritabaninin var olup olmadigini kontrol et ---
    $masterConn = $null
    try {
        $masterConnStr = "Host=$PgHost;Port=$Port;Database=postgres;Username=$Username;Password=$Password"
        $masterConn = New-Object Npgsql.NpgsqlConnection($masterConnStr)
        $masterConn.Open()

        $checkDbCmd = $masterConn.CreateCommand()
        $checkDbCmd.CommandText = "SELECT 1 FROM pg_database WHERE datname = 'nethealth'"
        $exists = $checkDbCmd.ExecuteScalar()

        if (-not $exists) {
            Write-Host "  [*] 'nethealth' veritabani olusturuluyor..." -ForegroundColor Yellow
            $createDbCmd = $masterConn.CreateCommand()
            $createDbCmd.CommandText = "CREATE DATABASE nethealth"
            $createDbCmd.ExecuteNonQuery() | Out-Null
            Write-Host "  [+] Veritabani olusturuldu." -ForegroundColor Green
        }
    } finally {
        if ($masterConn -and $masterConn.State -eq 'Open') { $masterConn.Close() }
    }

    # --- Devices tablosunu olustur ---
    $conn = $null
    try {
        $conn = New-PgConnection -Host $PgHost -Port $Port -Username $Username -Password $Password
        $conn.Open()

        $tableCmd = $conn.CreateCommand()
        $tableCmd.CommandText = @'
            CREATE TABLE IF NOT EXISTS Devices (
                ID        SERIAL PRIMARY KEY,
                IP        VARCHAR(45)  NOT NULL,
                Hostname  VARCHAR(255) NOT NULL DEFAULT '-',
                MAC       VARCHAR(17)  NOT NULL DEFAULT '-',
                LastSeen  TIMESTAMP    NOT NULL DEFAULT NOW(),
                Status    VARCHAR(10)  NOT NULL DEFAULT 'Active',
                UNIQUE(IP)
            );
            CREATE INDEX IF NOT EXISTS idx_devices_ip ON Devices(IP);
'@
        $tableCmd.ExecuteNonQuery() | Out-Null

        # Status sutununu ekle (eski tablolarda yoksa)
        $alterCmd = $conn.CreateCommand()
        $alterCmd.CommandText = @'
            DO $tag$
            BEGIN
                IF NOT EXISTS (
                    SELECT 1 FROM information_schema.columns
                    WHERE table_name = 'devices' AND column_name = 'status'
                ) THEN
                    ALTER TABLE Devices ADD COLUMN Status VARCHAR(10) NOT NULL DEFAULT 'Active';
                END IF;
            END $tag$;
'@
        $alterCmd.ExecuteNonQuery() | Out-Null

        # Vendor sutununu ekle (yoksa)
        $vendorCmd = $conn.CreateCommand()
        $vendorCmd.CommandText = @'
            DO $tag$
            BEGIN
                IF NOT EXISTS (
                    SELECT 1 FROM information_schema.columns
                    WHERE table_name = 'devices' AND column_name = 'vendor'
                ) THEN
                    ALTER TABLE Devices ADD COLUMN Vendor VARCHAR(255) DEFAULT '-';
                END IF;
            END $tag$;
'@
        $vendorCmd.ExecuteNonQuery() | Out-Null

        Write-Host "  [+] Devices tablosu hazir." -ForegroundColor Green
    } finally {
        if ($conn -and $conn.State -eq 'Open') { $conn.Close() }
    }
}

# ============================================================
#  UPSERT: Cihaz Ekle veya Guncelle
# ============================================================
function Save-ScanResults {
    <#
    .SYNOPSIS
        Tarama sonuclarini veritabanina kaydeder.
        Yeni cihazlari INSERT eder, mevcut olanlarin LastSeen'ini gunceller.
    .PARAMETER Devices
        PSCustomObject dizisi - Her biri IP, Hostname, MAC icermeli.
    #>
    param(
        [Parameter(Mandatory)]
        [array]$Devices,
        [string]$PgHost   = "127.0.0.1",
        [int]$Port        = 5432,
        [string]$Username = "postgres",
        [string]$Password = ""
    )

    Initialize-NpgsqlDriver

    $conn = $null
    $inserted = 0
    $updated  = 0

    try {
        $conn = New-PgConnection -Host $PgHost -Port $Port -Username $Username -Password $Password
        $conn.Open()

        # Batch UPSERT icin transaction kullan
        $tx = $conn.BeginTransaction()

        foreach ($device in $Devices) {
            $cmd = $conn.CreateCommand()
            $cmd.Transaction = $tx
            $cmd.CommandText = @"
                INSERT INTO Devices (IP, Hostname, MAC, LastSeen, Status)
                VALUES (@ip, @hostname, @mac, NOW(), 'Active')
                ON CONFLICT (IP) DO UPDATE SET
                    Hostname = EXCLUDED.Hostname,
                    MAC      = EXCLUDED.MAC,
                    LastSeen = NOW(),
                    Status   = 'Active'
                RETURNING (xmax = 0) AS is_insert;
"@
            $cmd.Parameters.AddWithValue("ip",       [string]$device.IP)       | Out-Null
            $cmd.Parameters.AddWithValue("hostname", [string]$device.Hostname) | Out-Null
            $cmd.Parameters.AddWithValue("mac",      [string]$device.MAC)      | Out-Null

            $isInsert = $cmd.ExecuteScalar()
            if ($isInsert) { $inserted++ } else { $updated++ }
        }

        $tx.Commit()

        return [PSCustomObject]@{
            Inserted = $inserted
            Updated  = $updated
            Total    = $Devices.Count
        }
    } catch {
        if ($tx) { try { $tx.Rollback() } catch {} }
        throw "Veritabani kayit hatasi: $_"
    } finally {
        if ($conn -and $conn.State -eq 'Open') { $conn.Close() }
    }
}

# ============================================================
#  Kayitli Cihazlari Listele
# ============================================================
function Get-SavedDevices {
    <#
    .SYNOPSIS
        Veritabanindaki tum cihazlari dondurur.
    #>
    param(
        [string]$PgHost   = "127.0.0.1",
        [int]$Port        = 5432,
        [string]$Username = "postgres",
        [string]$Password = ""
    )

    Initialize-NpgsqlDriver

    $conn = $null
    try {
        $conn = New-PgConnection -Host $PgHost -Port $Port -Username $Username -Password $Password
        $conn.Open()

        $cmd = $conn.CreateCommand()
        $cmd.CommandText = "SELECT ID, IP, Hostname, MAC, LastSeen, COALESCE(Status,'Active') AS Status FROM Devices ORDER BY ID"
        $reader = $cmd.ExecuteReader()

        $results = @()
        while ($reader.Read()) {
            $results += [PSCustomObject]@{
                ID       = $reader["ID"]
                IP       = $reader["IP"]
                Hostname = $reader["Hostname"]
                MAC      = $reader["MAC"]
                LastSeen = ([DateTime]$reader["LastSeen"]).ToString("yyyy-MM-dd HH:mm:ss")
                Status   = $reader["Status"]
            }
        }
        $reader.Close()
        return $results
    } finally {
        if ($conn -and $conn.State -eq 'Open') { $conn.Close() }
    }
}

# ============================================================
#  Pasif Cihazlari Isaretle
# ============================================================
function Set-DevicesPassive {
    <#
    .SYNOPSIS
        Taramada bulunmayan (artik cevap vermeyen) cihazlari 'Passive' olarak isaretler.
    .PARAMETER ActiveIPs
        Su an aktif olan IP adresleri dizisi.
    #>
    param(
        [Parameter(Mandatory)]
        [string[]]$ActiveIPs,
        [string]$PgHost   = "127.0.0.1",
        [int]$Port        = 5432,
        [string]$Username = "postgres",
        [string]$Password = ""
    )

    Initialize-NpgsqlDriver

    $conn = $null
    $passiveCount = 0

    try {
        $conn = New-PgConnection -Host $PgHost -Port $Port -Username $Username -Password $Password
        $conn.Open()

        # Aktif IP listesini PostgreSQL array formatina cevir
        $ipList = ($ActiveIPs | ForEach-Object { "'$_'" }) -join ","

        $cmd = $conn.CreateCommand()
        $cmd.CommandText = "UPDATE Devices SET Status = 'Passive' WHERE IP NOT IN ($ipList) AND Status = 'Active' RETURNING IP"
        $reader = $cmd.ExecuteReader()

        $passiveDevices = @()
        while ($reader.Read()) {
            $passiveDevices += $reader["IP"]
            $passiveCount++
        }
        $reader.Close()

        return [PSCustomObject]@{
            Count   = $passiveCount
            Devices = $passiveDevices
        }
    } catch {
        throw "Pasif isaretleme hatasi: $_"
    } finally {
        if ($conn -and $conn.State -eq 'Open') { $conn.Close() }
    }
}

# ============================================================
#  Modul Fonksiyonlarini Disari Aktar
# ============================================================
Export-ModuleMember -Function Initialize-NpgsqlDriver,
                              Initialize-Database,
                              New-PgConnection,
                              Save-ScanResults,
                              Get-SavedDevices,
                              Set-DevicesPassive
