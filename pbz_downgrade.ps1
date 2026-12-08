& {
    $ErrorActionPreference = "Stop"

    # Pastikan TLS 1.2 aktif (berguna terutama pada Windows PowerShell 5.1)
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    }
    catch {
        # Abaikan jika tidak didukung pada runtime tertentu
    }

    # ==========================================
    # KONFIGURASI PER SCRIPT / VARIANT
    # ==========================================
    $releaseZipUrl = "https://github.com/Xodernz/rsteam/releases/download/pbz/pbz-downgrade.zip"
    $zipFileName   = "pbz-downgrade.zip"
    # Isi dengan hash SHA-256 jika ingin verifikasi ketat; kosongkan ("") jika tidak dipakai
    $expectedSha256 = ""

    # Atur ke $true untuk menutup Steam sebelum ekstrak lalu membukanya lagi setelah selesai
    # Atur ke $false jika file config aman ditimpa tanpa menutup Steam
    $closeSteam = $false
    # ==========================================

    function Get-SteamPath {
        $regPaths = @(
            "HKCU:\Software\Valve\Steam",
            "HKLM:\SOFTWARE\WOW6432Node\Valve\Steam",
            "HKLM:\SOFTWARE\Valve\Steam"
        )

        foreach ($reg in $regPaths) {
            if (Test-Path -Path $reg) {
                $props = Get-ItemProperty -Path $reg -ErrorAction SilentlyContinue
                foreach ($propName in @("SteamPath", "InstallPath")) {
                    $candidate = $props.$propName
                    if (-not [string]::IsNullOrWhiteSpace($candidate)) {
                        $normalized = $candidate.Replace("/", "\").TrimEnd("\")
                        $steamExe = Join-Path -Path $normalized -ChildPath "steam.exe"
                        if (Test-Path -Path $steamExe) {
                            return $normalized
                        }
                    }
                }
            }
        }

        return $null
    }

    function Stop-SteamSafely {
        param(
            [int]$TimeoutSeconds = 15
        )

        $steamProcs = Get-Process -Name "steam" -ErrorAction SilentlyContinue
        if (-not $steamProcs) {
            Write-Host "      Steam tidak sedang berjalan." -ForegroundColor Gray
            return
        }

        Write-Host "      Steam terdeteksi berjalan. Mencoba menutup secara normal..." -ForegroundColor Yellow

        foreach ($proc in $steamProcs) {
            if (-not $proc.HasExited) {
                [void]$proc.CloseMainWindow()
            }
        }

        $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
        while ((Get-Date) -lt $deadline) {
            $remaining = Get-Process -Name "steam" -ErrorAction SilentlyContinue
            if (-not $remaining) {
                break
            }
            Start-Sleep -Milliseconds 500
        }

        $stillRunning = Get-Process -Name "steam", "steamwebhelper" -ErrorAction SilentlyContinue
        if ($stillRunning) {
            Write-Host "      Steam belum tertutup sempurna, menghentikan proses tersisa..." -ForegroundColor Yellow
            $stillRunning | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 1
        }

        Write-Host "      Steam berhasil ditutup." -ForegroundColor Green
    }

    function Start-SteamSafely {
        param(
            [Parameter(Mandatory = $true)]
            [string]$SteamDir
        )

        $steamExe = Join-Path -Path $SteamDir -ChildPath "steam.exe"
        if (-not (Test-Path -Path $steamExe)) {
            Write-Host "      steam.exe tidak ditemukan di $SteamDir, gagal membuka otomatis." -ForegroundColor Yellow
            return
        }

        $alreadyRunning = Get-Process -Name "steam" -ErrorAction SilentlyContinue
        if ($alreadyRunning) {
            Write-Host "      Steam sudah berjalan." -ForegroundColor Gray
            return
        }

        Write-Host "      Membuka kembali Steam..." -ForegroundColor Cyan
        Start-Process -FilePath $steamExe -WorkingDirectory $SteamDir | Out-Null
        Write-Host "      Steam dijalankan." -ForegroundColor Green
    }

    try {
        if ($releaseZipUrl -notmatch "^https://") {
            throw "URL unduhan wajib menggunakan protokol HTTPS."
        }

        # 1. Deteksi folder Steam
        Write-Host "[1/5] Mendeteksi folder instalasi Steam..." -ForegroundColor Cyan
        $steamDir = Get-SteamPath
        if (-not $steamDir) {
            throw "Folder instalasi Steam tidak ditemukan di registry maupun steam.exe."
        }
        Write-Host "      Ditemukan: $steamDir" -ForegroundColor Green

        $zipPath = Join-Path -Path $steamDir -ChildPath $zipFileName

        # 2. Unduh file zip dari GitHub Release ke folder Steam
        Write-Host "[2/5] Mengunduh $zipFileName dari GitHub Release..." -ForegroundColor Cyan
        Invoke-WebRequest -Uri $releaseZipUrl -OutFile $zipPath -UseBasicParsing

        if (-not (Test-Path -Path $zipPath) -or (Get-Item -Path $zipPath).Length -eq 0) {
            throw "File ZIP gagal diunduh atau kosong."
        }

        if (-not [string]::IsNullOrWhiteSpace($expectedSha256)) {
            $actualHash = (Get-FileHash -Path $zipPath -Algorithm SHA256).Hash
            if ($actualHash.ToLowerInvariant() -ne $expectedSha256.Trim().ToLowerInvariant()) {
                Remove-Item -Path $zipPath -Force -ErrorAction SilentlyContinue
                throw "Verifikasi SHA-256 gagal! Hash tidak cocok dengan yang diharapkan."
            }
            Write-Host "      Verifikasi SHA-256 valid." -ForegroundColor Green
        }

        Write-Host "      Berhasil diunduh ke: $zipPath" -ForegroundColor Green

        # 3. Cek dan tutup Steam jika $closeSteam = $true
        Write-Host "[3/5] Memeriksa opsi penutupan Steam..." -ForegroundColor Cyan
        if ($closeSteam) {
            Stop-SteamSafely -TimeoutSeconds 15
        }
        else {
            Write-Host "      Opsi tutup Steam nonaktif (`$closeSteam = `$false`), dilewati." -ForegroundColor Gray
        }

        # 4. Extract zip ke folder Steam
        Write-Host "[4/5] Mengekstrak file ZIP..." -ForegroundColor Cyan
        Expand-Archive -Path $zipPath -DestinationPath $steamDir -Force
        Write-Host "      Ekstraksi selesai." -ForegroundColor Green

        # 5. Hapus zip jika sudah ter-ekstrak
        Write-Host "[5/5] Menghapus file ZIP sementara..." -ForegroundColor Cyan
        Remove-Item -Path $zipPath -Force
        Write-Host "      File ZIP dihapus." -ForegroundColor Green

        # Buka kembali Steam jika sebelumnya opsi menutup Steam aktif
        if ($closeSteam) {
            Start-SteamSafely -SteamDir $steamDir
        }

        Write-Host "`nProses selesai dengan sukses!" -ForegroundColor Green
    }
    catch {
        Write-Host "`nTerjadi kesalahan: $($_.Exception.Message)" -ForegroundColor Red
    }
}