& {
    $ErrorActionPreference = "Stop"

    # Pastikan TLS 1.2 aktif (berguna terutama pada Windows PowerShell 5.1)
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    }
    catch {
        # Abaikan jika tidak didukung pada runtime tertentu
    }

    $releaseZipUrl = "https://github.com/Xodernz/rsteam/releases/download/pbz/pbz-downgrade.zip"
    $zipFileName   = "pbz-downgrade.zip"
    # Isi dengan hash SHA-256 (huruf besar/kecil bebas) jika ingin verifikasi ketat; kosongkan ("") jika tidak dipakai
    $expectedSha256 = ""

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
                        if (Test-Path -Path (Join-Path -Path $normalized -ChildPath "steam.exe")) {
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

    try {
        # Validasi URL harus HTTPS agar tidak rentan modifikasi di jalur jaringan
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
        Write-Host "[2/5] Memproses..." -ForegroundColor Cyan
        Invoke-WebRequest -Uri $releaseZipUrl -OutFile $zipPath -UseBasicParsing

        if (-not (Test-Path -Path $zipPath) -or (Get-Item -Path $zipPath).Length -eq 0) {
            throw "File ZIP gagal diunduh atau kosong."
        }

        # Verifikasi SHA-256 jika diisi
        if (-not [string]::IsNullOrWhiteSpace($expectedSha256)) {
            $actualHash = (Get-FileHash -Path $zipPath -Algorithm SHA256).Hash
            if ($actualHash.ToLowerInvariant() -ne $expectedSha256.Trim().ToLowerInvariant()) {
                Remove-Item -Path $zipPath -Force -ErrorAction SilentlyContinue
                throw "Verifikasi SHA-256 gagal! Hash tidak cocok dengan yang diharapkan."
            }
            Write-Host "      Verifikasi SHA-256 valid." -ForegroundColor Green
        }

        Write-Host "      Berhasil diunduh ke: $zipPath" -ForegroundColor Green

        # 3. Cek dan tutup Steam sebelum menimpa file
        Write-Host "[3/5] Memeriksa status proses Steam..." -ForegroundColor Cyan
        Stop-SteamSafely -TimeoutSeconds 15

        # 4. Extract zip ke folder Steam
        Write-Host "[4/5] Memproses" -ForegroundColor Cyan
        Expand-Archive -Path $zipPath -DestinationPath $steamDir -Force
        Write-Host "      Ekstraksi selesai." -ForegroundColor Green

        # 5. Hapus zip jika sudah ter-ekstrak
        Write-Host "[5/5] Membersihkan file cache..." -ForegroundColor Cyan
        Remove-Item -Path $zipPath -Force
        Write-Host "      File cache dihapus." -ForegroundColor Green

        Write-Host "`nProses selesai dengan sukses!" -ForegroundColor Green
    }
    catch {
        Write-Host "`nTerjadi kesalahan: $($_.Exception.Message)" -ForegroundColor Red
        # Jangan memanggil 'exit' agar jendela PowerShell pengguna tidak tertutup mendadak saat dijalankan via iex
    }
}