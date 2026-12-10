# =====================================================================
#  PC-CHECK  -  audit complet d'un PC Windows (neuf ou occasion)
#  Lecture seule : ne modifie rien sur la machine, n'installe rien.
#  Compatible Windows PowerShell 5.1 et PowerShell 7.
#  Lancer depuis un PowerShell administrateur (voir README).
#  Duree du stress CPU : $env:PCCHECK_STRESS = 120 (secondes), 0 = pas de stress.
# =====================================================================
& {
$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference    = 'SilentlyContinue'

$results = New-Object System.Collections.ArrayList
$log     = New-Object System.Collections.ArrayList
$ctx     = @{}

function Out-Line([string]$text, [string]$color = 'Gray') {
    Write-Host $text -ForegroundColor $color
    [void]$log.Add($text)
}
function Add-Result([string]$cat, [string]$status, [string]$msg) {
    [void]$results.Add([pscustomobject]@{ Cat = $cat; Status = $status; Msg = $msg })
    $c = 'Cyan'
    if ($status -eq 'OK')   { $c = 'Green' }
    if ($status -eq 'WARN') { $c = 'Yellow' }
    if ($status -eq 'FAIL') { $c = 'Red' }
    Out-Line ('  [{0,-4}] {1}' -f $status, $msg) $c
}
function Invoke-Check([string]$name, [scriptblock]$sb) {
    Out-Line ''
    Out-Line ('==== ' + $name + ' ====') 'White'
    try { & $sb }
    catch { Add-Result $name 'WARN' ('Test impossible : ' + $_.Exception.Message) }
}
function GB($bytes) { return [math]::Round([double]$bytes / 1GB, 1) }

$start = Get-Date
Out-Line '=====================================================' 'White'
Out-Line '  PC-CHECK  -  audit materiel et logiciel' 'White'
Out-Line ('  ' + $start.ToString('yyyy-MM-dd HH:mm') + '  -  ' + $env:COMPUTERNAME) 'White'
Out-Line '=====================================================' 'White'

$ctx.isAdmin = $false
try {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $ctx.isAdmin = ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
} catch {}

# ---------------------------------------------------------------------
Invoke-Check 'Systeme' {
    if ($ctx.isAdmin) { Add-Result 'Systeme' 'OK' 'Lance en administrateur' }
    else { Add-Result 'Systeme' 'WARN' 'Pas lance en administrateur : sante disques, TPM et Secure Boot ne seront pas verifies' }

    $os = Get-CimInstance Win32_OperatingSystem
    $cs = Get-CimInstance Win32_ComputerSystem
    Add-Result 'Systeme' 'INFO' ("{0} build {1} ({2})" -f $os.Caption, $os.BuildNumber, $os.OSArchitecture)
    Add-Result 'Systeme' 'INFO' ("Machine : {0} {1}" -f $cs.Manufacturer, $cs.Model)
    if ($os.InstallDate) { Add-Result 'Systeme' 'INFO' ("Windows installe le " + $os.InstallDate.ToString('yyyy-MM-dd')) }
    if ($os.LastBootUpTime) {
        $up = (Get-Date) - $os.LastBootUpTime
        Add-Result 'Systeme' 'INFO' ("Allume depuis {0}h{1:00}" -f [int][math]::Floor($up.TotalHours), $up.Minutes)
    }
    if ([int]$os.BuildNumber -ge 22000) { Add-Result 'Systeme' 'OK' 'Windows 11' }
    elseif ($os.BuildNumber) { Add-Result 'Systeme' 'WARN' 'Windows 10 ou plus ancien' }

    $lic = Get-CimInstance SoftwareLicensingProduct -Filter "PartialProductKey IS NOT NULL AND ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f'" | Select-Object -First 1
    if ($lic) {
        if ($lic.LicenseStatus -eq 1) { Add-Result 'Systeme' 'OK' 'Windows active' }
        else { Add-Result 'Systeme' 'WARN' ("Windows NON active (statut {0})" -f $lic.LicenseStatus) }
    } else { Add-Result 'Systeme' 'WARN' 'Statut d activation Windows illisible' }
}

# ---------------------------------------------------------------------
Invoke-Check 'Carte mere / BIOS' {
    $bb   = Get-CimInstance Win32_BaseBoard
    $bios = Get-CimInstance Win32_BIOS
    Add-Result 'Carte mere' 'INFO' ("Carte mere : {0} {1}" -f $bb.Manufacturer, $bb.Product)
    if ($bios) {
        $d = ''
        if ($bios.ReleaseDate) { $d = $bios.ReleaseDate.ToString('yyyy-MM-dd') }
        Add-Result 'Carte mere' 'INFO' ("BIOS : {0} du {1}" -f $bios.SMBIOSBIOSVersion, $d)
    }
    if ($ctx.isAdmin) {
        try {
            if (Confirm-SecureBootUEFI -ErrorAction Stop) { Add-Result 'Carte mere' 'OK' 'Secure Boot actif' }
            else { Add-Result 'Carte mere' 'INFO' 'Secure Boot desactive (pas grave sauf anti-cheat type Valorant)' }
        } catch { Add-Result 'Carte mere' 'INFO' 'Secure Boot non supporte ou BIOS en mode legacy' }
        $tpm = Get-Tpm -ErrorAction SilentlyContinue
        if ($tpm) {
            if ($tpm.TpmPresent -and $tpm.TpmReady) { Add-Result 'Carte mere' 'OK' 'TPM present et pret' }
            else { Add-Result 'Carte mere' 'WARN' 'TPM absent ou pas pret' }
        }
    }
}

# ---------------------------------------------------------------------
Invoke-Check 'Processeur' {
    $cpus = @(Get-CimInstance Win32_Processor)
    foreach ($c in $cpus) {
        Add-Result 'CPU' 'INFO' ("{0}" -f ($c.Name -replace '\s+', ' ').Trim())
        Add-Result 'CPU' 'INFO' ("{0} coeurs / {1} threads, frequence de base {2} MHz" -f $c.NumberOfCores, $c.NumberOfLogicalProcessors, $c.MaxClockSpeed)
        if ($c.Status -and $c.Status -ne 'OK') { Add-Result 'CPU' 'WARN' ("Statut CPU : " + $c.Status) }
        else { Add-Result 'CPU' 'OK' 'CPU reconnu, statut OK' }
    }
    $ctx.cpuName = ($cpus | Select-Object -First 1).Name
}

# ---------------------------------------------------------------------
Invoke-Check 'Memoire vive' {
    $mods = @(Get-CimInstance Win32_PhysicalMemory)
    if ($mods.Count -eq 0) { Add-Result 'RAM' 'WARN' 'Barrettes illisibles'; return }
    $total = ($mods | Measure-Object -Property Capacity -Sum).Sum
    $types = @{ 20 = 'DDR'; 21 = 'DDR2'; 24 = 'DDR3'; 26 = 'DDR4'; 34 = 'DDR5' }
    $t = [int]$mods[0].SMBIOSMemoryType
    $type = 'type inconnu'
    if ($types.ContainsKey($t)) { $type = $types[$t] }

    foreach ($m in $mods) {
        $pn = ''
        if ($m.PartNumber) { $pn = ([string]$m.PartNumber).Trim() }
        Add-Result 'RAM' 'INFO' ("{0} : {1} Go {2} a {3} MT/s ({4} {5})" -f $m.DeviceLocator, (GB $m.Capacity), $type, $m.ConfiguredClockSpeed, $m.Manufacturer, $pn)
    }

    $tg = GB $total
    if ($tg -ge 31) { Add-Result 'RAM' 'OK' ("Total {0} Go" -f $tg) }
    elseif ($tg -ge 15) { Add-Result 'RAM' 'WARN' ("Total {0} Go (32 Go conseilles)" -f $tg) }
    else { Add-Result 'RAM' 'FAIL' ("Total {0} Go seulement" -f $tg) }

    $n = $mods.Count
    if ($n -eq 2 -or $n -eq 4) { Add-Result 'RAM' 'OK' ("{0} barrettes : dual channel possible" -f $n) }
    elseif ($n -eq 1) { Add-Result 'RAM' 'WARN' '1 seule barrette : single channel, perte de perfs en jeu' }
    else { Add-Result 'RAM' 'WARN' ("{0} barrettes : configuration inhabituelle" -f $n) }

    $caps = @($mods | ForEach-Object { [int64]$_.Capacity } | Select-Object -Unique)
    if ($caps.Count -gt 1) { Add-Result 'RAM' 'WARN' 'Barrettes de tailles differentes' }

    $cs = Get-CimInstance Win32_ComputerSystem
    if ($cs.TotalPhysicalMemory -and $total -gt 0) {
        $ratio = [double]$cs.TotalPhysicalMemory / [double]$total
        if ($ratio -lt 0.9) { Add-Result 'RAM' 'WARN' ("Windows ne voit que {0} Go sur {1} Go installes" -f (GB $cs.TotalPhysicalMemory), $tg) }
    }

    $spd = [int]$mods[0].ConfiguredClockSpeed
    if ($t -eq 34) {
        if ($spd -ge 5600) { Add-Result 'RAM' 'OK' ("DDR5 a {0} MT/s : profil XMP/EXPO actif" -f $spd) }
        elseif ($spd -gt 0) { Add-Result 'RAM' 'WARN' ("DDR5 a {0} MT/s : XMP/EXPO surement pas active dans le BIOS" -f $spd) }
    } elseif ($t -eq 26) {
        if ($spd -ge 3000) { Add-Result 'RAM' 'OK' ("DDR4 a {0} MT/s : profil XMP actif" -f $spd) }
        elseif ($spd -gt 0) { Add-Result 'RAM' 'WARN' ("DDR4 a {0} MT/s : XMP surement pas active dans le BIOS" -f $spd) }
    }
}

# ---------------------------------------------------------------------
Invoke-Check 'Carte graphique' {
    $vcs = @(Get-CimInstance Win32_VideoController)
    $regVram = @{}
    $cls = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
    Get-ChildItem $cls -ErrorAction SilentlyContinue | ForEach-Object {
        $p = Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue
        $q = $p.'HardwareInformation.qwMemorySize'
        if ($p.DriverDesc -and $q) { $regVram[[string]$p.DriverDesc] = [int64]$q }
    }

    $dgpu = $null
    $activeAdapters = @()
    foreach ($v in $vcs) {
        $vram = ''
        if ($regVram.ContainsKey([string]$v.Name)) { $vram = ("{0} Go" -f (GB $regVram[[string]$v.Name])) }
        $res = ''
        if ($v.CurrentHorizontalResolution) {
            $res = ("{0}x{1} @ {2} Hz" -f $v.CurrentHorizontalResolution, $v.CurrentVerticalResolution, $v.CurrentRefreshRate)
            $activeAdapters += $v
        }
        $dd = ''
        if ($v.DriverDate) { $dd = $v.DriverDate.ToString('yyyy-MM-dd') }
        Add-Result 'GPU' 'INFO' ("{0} {1} | driver {2} ({3}) {4}" -f $v.Name, $vram, $v.DriverVersion, $dd, $res)
        if ($v.ConfigManagerErrorCode -and $v.ConfigManagerErrorCode -ne 0) {
            Add-Result 'GPU' 'FAIL' ("{0} : erreur peripherique code {1}" -f $v.Name, $v.ConfigManagerErrorCode)
        }
        if ($v.Name -match 'NVIDIA|Radeon RX|Radeon Pro|Arc A|Arc B') { if (-not $dgpu) { $dgpu = $v } }
        if ($v.Name -match 'Microsoft Basic Display') { Add-Result 'GPU' 'FAIL' 'Pilote graphique Microsoft generique : drivers GPU pas installes' }
    }

    if ($dgpu) { Add-Result 'GPU' 'OK' ("Carte graphique dediee detectee : " + $dgpu.Name) }
    else { Add-Result 'GPU' 'FAIL' 'Aucune carte graphique dediee detectee' }
    $ctx.dgpu = $dgpu

    # Fabricant de la carte (ASUS, MSI...) via l identifiant PCI du sous-systeme
    if ($dgpu -and ([string]$dgpu.PNPDeviceID -match 'SUBSYS_([0-9A-F]{4})([0-9A-F]{4})')) {
        $subId = $Matches[1]; $subVen = $Matches[2]
        $vendors = @{
            '1043' = 'ASUS'; '1462' = 'MSI'; '1458' = 'Gigabyte'; '3842' = 'EVGA'; '19DA' = 'Zotac';
            '1569' = 'Palit'; '10B0' = 'Gainward'; '1B4C' = 'KFA2 / Galax'; '196E' = 'PNY'; '10DE' = 'NVIDIA (Founders Edition)';
            '7377' = 'Colorful'; '1DA2' = 'Sapphire'; '148C' = 'PowerColor'; '1682' = 'XFX'; '1849' = 'ASRock'; '1EAE' = 'XFX'
        }
        $brand = 'inconnu (code ' + $subVen + ')'
        if ($vendors.ContainsKey($subVen)) { $brand = $vendors[$subVen] }
        $ctx.gpuBrand = $brand
        Add-Result 'GPU' 'INFO' ("Fabricant de la carte : {0} (ID PCI {1}:{2})" -f $brand, $subVen, $subId)
    }

    if ($dgpu -and $dgpu.DriverDate) {
        $age = ((Get-Date) - $dgpu.DriverDate).TotalDays
        if ($age -gt 365) { Add-Result 'GPU' 'WARN' ("Driver GPU vieux de {0} jours : a mettre a jour" -f [int]$age) }
        else { Add-Result 'GPU' 'OK' 'Driver GPU recent' }
    }

    if ($dgpu -and $activeAdapters.Count -gt 0) {
        $onDgpu = @($activeAdapters | Where-Object { $_.Name -eq $dgpu.Name })
        if ($onDgpu.Count -gt 0) { Add-Result 'GPU' 'OK' 'Ecran branche sur la carte graphique' }
        else { Add-Result 'GPU' 'FAIL' 'Ecran branche sur la carte mere au lieu de la carte graphique : changer le cable de prise' }
    }

    # --- nvidia-smi ---
    $smi = $null
    $cands = @(
        (Get-Command nvidia-smi -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Source),
        "$env:SystemRoot\System32\nvidia-smi.exe",
        "$env:ProgramFiles\NVIDIA Corporation\NVSMI\nvidia-smi.exe"
    )
    foreach ($c in $cands) { if ($c -and (Test-Path $c)) { $smi = $c; break } }
    $ctx.smi = $smi
    if (-not $smi) {
        if ($dgpu -and $dgpu.Name -match 'NVIDIA') { Add-Result 'GPU' 'WARN' 'nvidia-smi introuvable : installer le driver NVIDIA officiel' }
        return
    }

    $fields = 'name,memory.total,driver_version,temperature.gpu,power.limit,pcie.link.gen.max,pcie.link.width.current,pcie.link.width.max,vbios_version,fan.speed'
    $line = (& $smi "--query-gpu=$fields" '--format=csv,noheader,nounits' 2>$null | Select-Object -First 1)
    if (-not $line) { Add-Result 'GPU' 'WARN' 'nvidia-smi ne repond pas'; return }
    $f = @(([string]$line).Split(',') | ForEach-Object { $_.Trim() })
    $name = $f[0]; $memMiB = 0; [void][int]::TryParse($f[1], [ref]$memMiB)
    $memGB = [math]::Round($memMiB / 1024.0)
    Add-Result 'GPU' 'INFO' ("nvidia-smi : {0}, {1} Go VRAM, driver {2}, VBIOS {3}" -f $name, $memGB, $f[2], $f[8])
    Add-Result 'GPU' 'INFO' ("Temperature au repos {0} C, ventilos {1} %, limite de puissance {2} W" -f $f[3], $f[9], $f[4])
    $ctx.gpuName = $name

    # Numero de serie (souvent masque par NVIDIA sur les GeForce)
    $sn = ([string](& $smi '--query-gpu=serial' '--format=csv,noheader' 2>$null | Select-Object -First 1)).Trim()
    if ($sn -and $sn -notmatch 'N/A|Not Supported|^0+$') { Add-Result 'GPU' 'INFO' ("Numero de serie lu par le driver : " + $sn) }
    else { Add-Result 'GPU' 'INFO' 'Numero de serie illisible par logiciel (normal sur GeForce) : lire l etiquette S/N sur la carte ou la boite' }

    # Coherence nom / VRAM (detecte les cartes trafiquees ou BIOS flashe)
    $table = @(
        @('5090', 32), @('5080', 16), @('5070 Ti', 16), @('5070', 12),
        @('4090', 24), @('4080', 16), @('4070 Ti SUPER', 16), @('4070 Ti', 12), @('4070 SUPER', 12), @('4070', 12),
        @('4060 Ti', -1), @('4060', 8),
        @('3090', 24), @('3080 Ti', 12), @('3080', -1), @('3070', 8), @('3060 Ti', 8), @('3060', -1)
    )
    $expected = $null
    foreach ($e in $table) { if ($name -match ('RTX ' + $e[0] + '(\s|$)')) { $expected = $e[1]; break } }
    if ($expected -and $expected -gt 0) {
        if ([math]::Abs($memGB - $expected) -le 1) { Add-Result 'GPU' 'OK' ("VRAM coherente avec le modele ({0} Go attendus)" -f $expected) }
        else { Add-Result 'GPU' 'FAIL' ("VRAM {0} Go alors qu une {1} en a {2} : carte suspecte" -f $memGB, $name, $expected) }
    }

    $temp = 0; [void][int]::TryParse($f[3], [ref]$temp)
    if ($temp -gt 0) {
        if ($temp -le 55) { Add-Result 'GPU' 'OK' ("Temperature GPU au repos {0} C" -f $temp) }
        else { Add-Result 'GPU' 'WARN' ("Temperature GPU au repos elevee : {0} C" -f $temp) }
    }

    $wc = 0; $wm = 0
    [void][int]::TryParse($f[6], [ref]$wc); [void][int]::TryParse($f[7], [ref]$wm)
    if ($wc -gt 0 -and $wm -gt 0) {
        if ($wc -ge $wm) { Add-Result 'GPU' 'OK' ("PCIe x{0} (max x{1}) : carte dans le bon slot" -f $wc, $wm) }
        else { Add-Result 'GPU' 'WARN' ("PCIe x{0} au lieu de x{1} : carte mal enfoncee ou dans le mauvais slot" -f $wc, $wm) }
    }
}

# ---------------------------------------------------------------------
Invoke-Check 'Garantie carte graphique' {
    $b = [string]$ctx.gpuBrand
    $links = @{
        'ASUS'     = 'https://www.asus.com/support/warranty-status-inquiry/'
    }
    Add-Result 'Garantie' 'INFO' 'Le statut de garantie ne se lit pas depuis Windows : il faut le S/N de l etiquette'
    if ($links.ContainsKey($b)) {
        Add-Result 'Garantie' 'INFO' ("Verifier sur le site {0} : {1}" -f $b, $links[$b])
    } elseif ($b) {
        Add-Result 'Garantie' 'INFO' ("Chercher la page garantie {0} avec le S/N" -f $b)
    }
    Add-Result 'Garantie' 'INFO' 'Demander la facture d origine au vendeur (date d achat = debut de garantie)'
}

# ---------------------------------------------------------------------
Invoke-Check 'Ecran' {
    $ids = @(Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorID)
    foreach ($m in $ids) {
        $nm = ''
        if ($m.UserFriendlyName) { $nm = (-join ($m.UserFriendlyName | Where-Object { $_ -ne 0 } | ForEach-Object { [char]$_ })) }
        if ($nm) { Add-Result 'Ecran' 'INFO' ("Ecran detecte : " + $nm) }
    }
    $maxHz = 0
    $modes = @(Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorListedSupportedSourceModes)
    foreach ($mm in $modes) {
        foreach ($s in $mm.MonitorSourceModes) {
            if ($s.VerticalRefreshRateDenominator -gt 0) {
                $hz = [math]::Round($s.VerticalRefreshRateNumerator / $s.VerticalRefreshRateDenominator)
                if ($hz -gt $maxHz) { $maxHz = $hz }
            }
        }
    }
    $cur = 0
    foreach ($v in @(Get-CimInstance Win32_VideoController)) { if ([int]$v.CurrentRefreshRate -gt $cur) { $cur = [int]$v.CurrentRefreshRate } }
    if ($cur -gt 0) {
        if ($maxHz -gt ($cur + 5)) { Add-Result 'Ecran' 'WARN' ("Ecran a {0} Hz alors qu il annonce jusqu a {1} Hz : Parametres > Affichage > Affichage avance, et cable DisplayPort" -f $cur, $maxHz) }
        elseif ($cur -le 61) { Add-Result 'Ecran' 'INFO' ("Ecran a {0} Hz" -f $cur) }
        else { Add-Result 'Ecran' 'OK' ("Ecran a {0} Hz" -f $cur) }
    }
}

# ---------------------------------------------------------------------
Invoke-Check 'Stockage' {
    $pds = @(Get-PhysicalDisk)
    if ($pds.Count -eq 0) {
        foreach ($d in @(Get-CimInstance Win32_DiskDrive)) { Add-Result 'Disque' 'INFO' ("{0} {1} Go statut {2}" -f $d.Model, (GB $d.Size), $d.Status) }
    }
    foreach ($d in $pds) {
        Add-Result 'Disque' 'INFO' ("{0} | {1} {2} | {3} Go" -f $d.FriendlyName, $d.MediaType, $d.BusType, (GB $d.Size))
        if ($d.HealthStatus -eq 'Healthy' -or $d.HealthStatus -eq 0) { Add-Result 'Disque' 'OK' ($d.FriendlyName + ' : sante OK') }
        else { Add-Result 'Disque' 'FAIL' ($d.FriendlyName + ' : sante ' + $d.HealthStatus) }

        if ($ctx.isAdmin) {
            $rc = $d | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue
            if ($rc) {
                $parts = @()
                if ($null -ne $rc.Wear) { $parts += ("usure {0} %" -f $rc.Wear) }
                if ($rc.Temperature) { $parts += ("{0} C" -f $rc.Temperature) }
                if ($null -ne $rc.PowerOnHours) { $parts += ("{0} h allume" -f $rc.PowerOnHours) }
                if ($parts.Count -gt 0) { Add-Result 'Disque' 'INFO' ($d.FriendlyName + ' : ' + ($parts -join ', ')) }
                if ($null -ne $rc.Wear) {
                    if ($rc.Wear -ge 80) { Add-Result 'Disque' 'FAIL' ($d.FriendlyName + ' : SSD use a ' + $rc.Wear + ' %') }
                    elseif ($rc.Wear -ge 20) { Add-Result 'Disque' 'WARN' ($d.FriendlyName + ' : SSD deja use a ' + $rc.Wear + ' %') }
                }
                if ($rc.ReadErrorsUncorrected -gt 0) { Add-Result 'Disque' 'FAIL' ($d.FriendlyName + ' : ' + $rc.ReadErrorsUncorrected + ' erreurs de lecture non corrigees') }
                if ($rc.Temperature -gt 70) { Add-Result 'Disque' 'WARN' ($d.FriendlyName + ' : temperature elevee') }
            }
        }
    }
    $sys = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$($env:SystemDrive)'"
    if ($sys -and $sys.Size) {
        $pct = [math]::Round(100.0 * $sys.FreeSpace / $sys.Size)
        $msg = ("{0} : {1} Go libres sur {2} Go ({3} %)" -f $env:SystemDrive, (GB $sys.FreeSpace), (GB $sys.Size), $pct)
        if ($pct -ge 10) { Add-Result 'Disque' 'OK' $msg } else { Add-Result 'Disque' 'WARN' $msg }
    }

    # Debit sequentiel du disque systeme (winsat, ~30 s, admin)
    $ws = "$env:SystemRoot\System32\winsat.exe"
    if ($ctx.isAdmin -and (Test-Path $ws)) {
        Out-Line '  ... mesure du debit disque (30 s environ)' 'DarkGray'
        $drive = $env:SystemDrive.TrimEnd(':')
        $out = (& $ws disk -seq -read -drive $drive 2>$null) | Out-String
        if ($out -match 'Sequential 64\.0 Read\s+([\d\.,]+)\s+MB/s') {
            $mbs = [double]($Matches[1] -replace ',', '.')
            $nvme = @($pds | Where-Object { $_.BusType -eq 'NVMe' -or [string]$_.BusType -eq '17' }).Count -gt 0
            $msg = ("Lecture sequentielle {0} : {1} Mo/s" -f $env:SystemDrive, [int]$mbs)
            if ($nvme -and $mbs -lt 800) { Add-Result 'Disque' 'WARN' ($msg + ' (lent pour un NVMe)') }
            elseif ($mbs -lt 300) { Add-Result 'Disque' 'WARN' ($msg + ' (lent)') }
            else { Add-Result 'Disque' 'OK' $msg }
        } else { Add-Result 'Disque' 'INFO' 'Debit disque non mesure' }
    }
}

# ---------------------------------------------------------------------
Invoke-Check 'Stabilite (30 derniers jours)' {
    $since = (Get-Date).AddDays(-30)
    $whea = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; StartTime = $since } -ErrorAction SilentlyContinue)
    $kp   = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = $since } -ErrorAction SilentlyContinue)
    $bsod = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; Id = 1001; StartTime = $since } -ErrorAction SilentlyContinue)
    $tdr  = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'nvlddmkm'; StartTime = $since } -ErrorAction SilentlyContinue | Where-Object { $_.Id -eq 13 -or $_.Id -eq 153 -or $_.Id -eq 14 })
    $tdr2 = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Display'; Id = 4101; StartTime = $since } -ErrorAction SilentlyContinue)

    if ($whea.Count -eq 0) { Add-Result 'Stabilite' 'OK' 'Aucune erreur materielle WHEA' }
    else { Add-Result 'Stabilite' 'FAIL' ("{0} erreurs materielles WHEA (CPU, RAM ou PCIe instable)" -f $whea.Count) }
    if ($bsod.Count -eq 0) { Add-Result 'Stabilite' 'OK' 'Aucun ecran bleu' }
    else { Add-Result 'Stabilite' 'FAIL' ("{0} ecrans bleus, dernier le {1}" -f $bsod.Count, $bsod[0].TimeCreated.ToString('yyyy-MM-dd')) }
    if ($kp.Count -eq 0) { Add-Result 'Stabilite' 'OK' 'Aucun arret brutal' }
    elseif ($kp.Count -le 2) { Add-Result 'Stabilite' 'WARN' ("{0} arret(s) brutal(aux) (coupure de courant ou plantage)" -f $kp.Count) }
    else { Add-Result 'Stabilite' 'FAIL' ("{0} arrets brutaux : alim ou stabilite a surveiller" -f $kp.Count) }
    $nt = $tdr.Count + $tdr2.Count
    if ($nt -eq 0) { Add-Result 'Stabilite' 'OK' 'Aucun plantage du driver graphique' }
    else { Add-Result 'Stabilite' 'WARN' ("{0} plantages / resets du driver graphique" -f $nt) }

    $md = "$env:SystemRoot\Minidump"
    $dumps = @(Get-ChildItem $md -Filter *.dmp -ErrorAction SilentlyContinue)
    if ($dumps.Count -gt 0) { Add-Result 'Stabilite' 'WARN' ("{0} fichiers de crash dans {1}" -f $dumps.Count, $md) }

    $os = Get-CimInstance Win32_OperatingSystem
    if ($os.InstallDate -and ((Get-Date) - $os.InstallDate).TotalDays -lt 7) {
        Add-Result 'Stabilite' 'INFO' 'Windows installe il y a moins de 7 jours : historique court, ces tests en disent peu'
    }
}

# ---------------------------------------------------------------------
Invoke-Check 'Peripheriques et drivers' {
    $bad = @(Get-CimInstance Win32_PnPEntity | Where-Object { $_.ConfigManagerErrorCode -and $_.ConfigManagerErrorCode -ne 0 })
    if ($bad.Count -eq 0) { Add-Result 'Drivers' 'OK' 'Aucun peripherique en erreur dans le gestionnaire de peripheriques' }
    else {
        foreach ($b in @($bad | Select-Object -First 10)) {
            $n = $b.Name; if (-not $n) { $n = $b.DeviceID }
            Add-Result 'Drivers' 'WARN' ("{0} (code {1})" -f $n, $b.ConfigManagerErrorCode)
        }
        if ($bad.Count -gt 10) { Add-Result 'Drivers' 'WARN' ("... et {0} autres" -f ($bad.Count - 10)) }
    }
    $snd = @(Get-CimInstance Win32_SoundDevice)
    if ($snd.Count -gt 0) { Add-Result 'Drivers' 'OK' ("{0} peripherique(s) audio" -f $snd.Count) }
    else { Add-Result 'Drivers' 'WARN' 'Aucun peripherique audio' }
}

# ---------------------------------------------------------------------
Invoke-Check 'Reseau' {
    $nics = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue)
    foreach ($a in $nics) {
        $s = $a.Status
        if ($s -eq 'Up') { Add-Result 'Reseau' 'OK' ("{0} ({1}) connecte a {2}" -f $a.Name, $a.InterfaceDescription, $a.LinkSpeed) }
        else { Add-Result 'Reseau' 'INFO' ("{0} ({1}) : {2}" -f $a.Name, $a.InterfaceDescription, $s) }
    }
    $wifi = @($nics | Where-Object { $_.InterfaceDescription -match 'Wi-?Fi|Wireless|802\.11|WLAN' -or $_.PhysicalMediaType -match '802\.11' })
    if ($wifi.Count -gt 0) { Add-Result 'Reseau' 'INFO' 'Carte Wi-Fi presente' } else { Add-Result 'Reseau' 'INFO' 'Pas de Wi-Fi detecte' }
    $net = $false
    try { $net = Test-Connection -ComputerName 1.1.1.1 -Count 2 -Quiet -ErrorAction SilentlyContinue } catch {}
    if ($net) { Add-Result 'Reseau' 'OK' 'Internet joignable' } else { Add-Result 'Reseau' 'WARN' 'Internet injoignable (ou ping bloque)' }
}

# ---------------------------------------------------------------------
$dur = 60
if ($env:PCCHECK_STRESS) { [void][int]::TryParse($env:PCCHECK_STRESS, [ref]$dur) }
if ($dur -gt 0) {
Invoke-Check ("Stress CPU ({0} s)" -f $dur) {
    $n = [Environment]::ProcessorCount
    Out-Line ("  ... {0} threads a 100 % pendant {1} s, ne touche a rien" -f $n, $dur) 'DarkGray'
    $deadline = (Get-Date).AddSeconds($dur)
    $pool = [runspacefactory]::CreateRunspacePool(1, $n)
    $pool.Open()
    $workers = @()
    try {
        for ($i = 0; $i -lt $n; $i++) {
            $ps = [powershell]::Create()
            $ps.RunspacePool = $pool
            [void]$ps.AddScript({
                param($t)
                $x = 0.0
                while ([DateTime]::Now -lt $t) { for ($k = 0; $k -lt 200000; $k++) { $x = [math]::Sqrt($x + $k) } }
            }).AddArgument($deadline)
            $workers += [pscustomobject]@{ PS = $ps; H = $ps.BeginInvoke() }
        }
        $util = @(); $perf = @(); $gtemp = @()
        Start-Sleep -Seconds 3
        while ((Get-Date) -lt $deadline) {
            $p = Get-CimInstance Win32_PerfFormattedData_Counters_ProcessorInformation -Filter "Name='_Total'"
            if ($p) {
                $u = [double]$p.PercentProcessorUtility
                if ($u -le 0) { $u = [double]$p.PercentProcessorTime }
                $util += $u
                if ($p.PercentProcessorPerformance) { $perf += [double]$p.PercentProcessorPerformance }
            }
            if ($ctx.smi) {
                $gt = & $ctx.smi '--query-gpu=temperature.gpu' '--format=csv,noheader,nounits' 2>$null | Select-Object -First 1
                $gv = 0; if ([int]::TryParse(([string]$gt).Trim(), [ref]$gv)) { $gtemp += $gv }
            }
            $left = [int]($deadline - (Get-Date)).TotalSeconds
            Write-Host ("`r  charge {0,3} %  perf {1,3} %  reste {2,3} s   " -f [int]($util | Select-Object -Last 1), [int]($perf | Select-Object -Last 1), [math]::Max($left, 0)) -NoNewline -ForegroundColor DarkGray
            Start-Sleep -Seconds 4
        }
        Write-Host ''
    } finally {
        foreach ($w in $workers) { try { $w.PS.Stop(); $w.PS.Dispose() } catch {} }
        try { $pool.Close(); $pool.Dispose() } catch {}
    }

    Add-Result 'Stress' 'OK' 'Aucun plantage pendant le stress CPU'
    if ($util.Count -gt 0) {
        $avgU = [int](($util | Measure-Object -Average).Average)
        if ($avgU -ge 85) { Add-Result 'Stress' 'OK' ("Charge CPU moyenne {0} %" -f $avgU) }
        else { Add-Result 'Stress' 'INFO' ("Charge CPU moyenne {0} % (test PowerShell, pas un vrai burn-in)" -f $avgU) }
    }
    if ($perf.Count -gt 2) {
        $first = ($perf | Select-Object -First 2 | Measure-Object -Average).Average
        $last  = ($perf | Select-Object -Last 2  | Measure-Object -Average).Average
        Add-Result 'Stress' 'INFO' ("Performance CPU debut {0} % / fin {1} % de la frequence de base" -f [int]$first, [int]$last)
        if ($last -lt 0.8 * $first) { Add-Result 'Stress' 'WARN' 'La frequence chute en charge : throttling thermique probable (refroidissement CPU a verifier)' }
        else { Add-Result 'Stress' 'OK' 'Pas de chute de frequence en charge' }
    }
}
}

# ---------------------------------------------------------------------
# Synthese
$ok   = @($results | Where-Object { $_.Status -eq 'OK' }).Count
$warn = @($results | Where-Object { $_.Status -eq 'WARN' })
$fail = @($results | Where-Object { $_.Status -eq 'FAIL' })

Out-Line ''
Out-Line '=====================================================' 'White'
Out-Line ('  RESULTAT : {0} OK, {1} a surveiller, {2} problemes' -f $ok, $warn.Count, $fail.Count) 'White'
Out-Line '=====================================================' 'White'
foreach ($r in $fail) { Out-Line ('  [FAIL] ' + $r.Msg) 'Red' }
foreach ($r in $warn) { Out-Line ('  [WARN] ' + $r.Msg) 'Yellow' }
if ($fail.Count -eq 0 -and $warn.Count -eq 0) { Out-Line '  Tout est bon.' 'Green' }
elseif ($fail.Count -eq 0) { Out-Line '  Rien de bloquant, regarde juste les WARN.' 'Yellow' }
else { Out-Line '  Au moins un probleme serieux, a regler avant de valider le PC.' 'Red' }
Out-Line ('  Duree : {0} s' -f [int]((Get-Date) - $start).TotalSeconds) 'DarkGray'

try {
    $desk = [Environment]::GetFolderPath('Desktop')
    if (-not $desk -or -not (Test-Path $desk)) { $desk = $env:TEMP }
    $file = Join-Path $desk ('pc-check-' + $start.ToString('yyyyMMdd-HHmm') + '.txt')
    $log | Out-File -FilePath $file -Encoding UTF8
    Write-Host ('  Rapport enregistre : ' + $file) -ForegroundColor Cyan
} catch { Write-Host '  Rapport non enregistre' -ForegroundColor DarkGray }
Write-Host ''
}
