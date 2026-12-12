#Requires -Version 5.1
param([switch]$SelfTest)
$ErrorActionPreference = 'Stop'
$version = '0.0.2'

$programPath = if ($PSCommandPath) { $PSCommandPath } else { $env:ATLAS_BINARY }
$logDir = Join-Path $env:LOCALAPPDATA 'AtlasUSB'

function Write-Failure($Problem) {
    Write-Host "Stopped: $($Problem.Exception.Message)" -ForegroundColor Red
    try {
        $null = [IO.Directory]::CreateDirectory($logDir)
        $file = Join-Path $logDir 'errors.log'
        $entry = "$(Get-Date -Format s) $version $($Problem.Exception.Message) $($Problem.ScriptStackTrace)"
        Add-Content -LiteralPath $file -Encoding UTF8 -Value $entry
        Write-Host "Details: $file"
    } catch { Write-Host 'Could not save error details.' }
}

function Read-MenuKey {
    if ([Console]::IsInputRedirected) { throw 'Launch from a normal console window.' }
    return [Console]::ReadKey($true).Key.ToString()
}

function Show-Menu([string]$Title, [string[]]$Items, [string[]]$Details=@()) {
    $pos = 0
    while ($true) {
        try { Clear-Host } catch { Write-Host "---" }
        Write-Host "  AtlasUSB $version   /   $Title" -ForegroundColor Cyan
        foreach ($line in $Details) { Write-Host "  $line" -ForegroundColor Yellow }
        Write-Host ''
        $first = [Math]::Max(0,$pos-7)
        for ($i=$first; $i -lt [Math]::Min($Items.Count,$first+10); $i++) {
            if ($pos -eq $i) { Write-Host " > $($Items[$i]) " -ForegroundColor Black -BackgroundColor Cyan }
            else { Write-Host "   $($Items[$i])" }
        }
        Write-Host '  Up / Down    Enter to select    Esc to go back'
        switch (Read-MenuKey) {
            'Home' { $pos=0 }
            'End' { $pos=$Items.Count-1 }
            'R' { if ($Items -contains 'Refresh') { return [array]::IndexOf($Items,'Refresh') } }
            'Escape' { return -1 }
            'UpArrow' { $pos = ($pos+$Items.Count-1)%$Items.Count }
            'DownArrow' { $pos = ($pos+1)%$Items.Count }
            'Enter' { return $pos }
        }
    }
}

function Test-Eligible($Disk) {
    return ($Disk.BusType -eq 'USB' -and $Disk.IsBoot -eq $false -and $Disk.IsSystem -eq $false -and
        $Disk.IsReadOnly -eq $false -and $Disk.IsOffline -eq $false -and $Disk.Size -ge 8000000000 -and
        ![string]::IsNullOrWhiteSpace($Disk.UniqueId) -and
        ![string]::IsNullOrWhiteSpace($Disk.SerialNumber))
}

function Get-CheckedDisk($Original) {
    $now = Get-Disk -Number $Original.Number
    if (!(Test-Eligible $now)) { throw 'Target is no longer an eligible USB disk.' }
    foreach ($field in 'UniqueId','SerialNumber','Size','Path','FriendlyName') {
        if ($Original.$field -ne $now.$field) { throw 'USB identity changed. Stopping.' }
    }
    return $now
}

function Select-Usb {
    while ($true) {
        $devices = @(Get-Disk | Where-Object { Test-Eligible $_ })
        $labels = @($devices | ForEach-Object {
            'Disk {0} | {1:N1} GiB | {2} | {3}' -f $_.Number,($_.Size/1GB),$_.FriendlyName,$_.SerialNumber
        })
        $hint = if ($devices.Count) { 'Check serial and size. R to refresh.' } else { 'No eligible USB. Connect a writable drive (8 GB+, ID and serial), press R.' }
        $n = Show-Menu 'Select USB' ($labels + @('Refresh','Back')) @($hint)
        if ($n -lt 0 -or $n -gt $devices.Count) { return }
        if ($n -lt $devices.Count) { return Get-CheckedDisk $devices[$n] }
    }
}

function Select-Iso {
    Add-Type -AssemblyName System.Windows.Forms
    $dialog = New-Object System.Windows.Forms.OpenFileDialog
    try {
        $dialog.Filter = 'Windows disc image (*.iso)|*.iso'
        if ($dialog.ShowDialog() -eq 'OK') { return $dialog.FileName }
    } finally { $dialog.Dispose() }
}

function Assert-SeparateDrive($Path,$Disk) {
    if ($Path -notmatch '^[A-Za-z]:\\') { throw 'Use a local drive with a drive letter.' }
    $item = Get-Item -LiteralPath $Path -Force
    while ($null -ne $item) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Use local files outside junctions, links and cloud folders.' }
        if ($item.PSIsContainer) { $item=$item.Parent } else { $item=$item.Directory }
    }
    $part = Get-Partition -DriveLetter $Path[0]
    if (!$part -or $part.DiskNumber -eq $Disk.Number) { throw 'Keep ISO, program and temp files off the USB.' }
}

function New-UsbVolume($Disk,$Bytes) {
    $live = Get-CheckedDisk $Disk
    if ($live.PartitionStyle -ne 'RAW') {
        $live | Clear-Disk -RemoveData -RemoveOEM -Confirm:$false
    }
    $live = Get-CheckedDisk $Disk
    if ($live.PartitionStyle -eq 'RAW') {
        $live | Initialize-Disk -PartitionStyle GPT
    }
    $live = Get-CheckedDisk $Disk
    if ($live.PartitionStyle -ne 'GPT') { throw 'Cannot prepare GPT.' }
    $part = $live | New-Partition -AssignDriveLetter -Size $Bytes -GptType '{EBD0A0A2-B9E5-4433-87C0-68B6B72699C7}'
    $null = Get-CheckedDisk $Disk
    if ([string]$part.DriveLetter -notmatch '^[A-Z]$' -or $part.DiskNumber -ne $Disk.Number) { throw 'Unexpected partition.' }
    $part | Format-Volume -FileSystem FAT32 -NewFileSystemLabel ATLASUSB -Confirm:$false -Force | Out-Null
    $null = Get-CheckedDisk $Disk
    $volume = Get-Volume -DriveLetter $part.DriveLetter
    if ($volume.FileSystem -ne 'FAT32') { throw 'FAT32 format failed.' }
    return "$($part.DriveLetter):\"
}

function Assert-Destination($Root,$Disk) {
    $null = Get-CheckedDisk $Disk
    $p = Get-Partition -DriveLetter $Root[0]
    if (!$p -or $p.DiskNumber -ne $Disk.Number -or $p.GptType -ne '{EBD0A0A2-B9E5-4433-87C0-68B6B72699C7}') {
        throw 'Destination drive letter changed.'
    }
}

function Assert-Copy($Source,$Target) {
    $expected = (Get-FileHash -LiteralPath $Source -Algorithm SHA256).Hash
    $actual = (Get-FileHash -LiteralPath $Target -Algorithm SHA256).Hash
    if (!$expected -or $expected -ne $actual) { throw "Verification failed: $Target" }
}

function Copy-Payload($files,$dest,$Disk) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $lastCheck = -5000
    $copied = 0L
    $total = ($files.Values | Measure-Object Length -Sum).Sum
    $i = 0
    foreach ($rel in $files.Keys) {
        if ($timer.ElapsedMilliseconds - $lastCheck -ge 3000) {
            Assert-Destination $dest $Disk
            $lastCheck = $timer.ElapsedMilliseconds
        }
        $speed = $copied / 1MB / [Math]::Max(0.1,$timer.Elapsed.TotalSeconds)
        $status = '{0}/{1} | {2:N1} MiB/s | {3}' -f ($i+1),$files.Count,$speed,$rel
        Write-Progress -Activity 'Copy and verify SHA-256' -Status $status -PercentComplete (100*$copied/$total)
        $target = Join-Path $dest $rel
        $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
        $source = $files[$rel].FullName
        if ($files[$rel].Length -lt 64MB) {
            [IO.File]::Copy($source,$target,$false)
        } else {
            $inputFile = [IO.File]::OpenRead($source)
            try {
                $outputFile = [IO.File]::Open($target,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write)
                try {
                    $buffer = New-Object byte[] (4MB)
                    $offset = 0L
                    while (($count = $inputFile.Read($buffer,0,$buffer.Length)) -gt 0) {
                        $outputFile.Write($buffer,0,$count)
                        $offset += $count
                        if ($timer.ElapsedMilliseconds - $lastCheck -ge 3000) {
                            Assert-Destination $dest $Disk
                            $lastCheck = $timer.ElapsedMilliseconds
                        }
                        $rate = ($copied+$offset) / 1MB / [Math]::Max(0.1,$timer.Elapsed.TotalSeconds)
                        Write-Progress -Activity 'Copying Windows files' -Status ('{0:N1} MiB/s | {1}' -f $rate,$rel) -PercentComplete (100*($copied+$offset)/$total)
                    }
                    $outputFile.Flush($true)
                } finally { $outputFile.Dispose() }
            } finally { $inputFile.Dispose() }
            Write-Progress -Activity 'Verifying SHA-256' -Status $rel -PercentComplete (100*($copied+$offset)/$total)
        }
        Assert-Copy $source $target
        $copied += $files[$rel].Length
        $i++
    }
    Assert-Destination $dest $Disk
    Write-Progress -Activity 'Copy and verify SHA-256' -Completed
}

function Invoke-Builder($Disk,$Iso,[bool]$Preview) {
    foreach ($path in @($Iso,$programPath,$env:TEMP)) { Assert-SeparateDrive $path $Disk }
    if ([IO.Path]::GetExtension($Iso) -ne '.iso') { throw 'Choose an ISO file.' }
    $mountedHere = $false
    $stage = $null
    try {
        $image = Get-DiskImage -ImagePath $Iso
        if (!$image.Attached) {
            $image = Mount-DiskImage -ImagePath $Iso -Access ReadOnly -PassThru
            $mountedHere = $true
        }
        for ($retry=0; $retry -lt 15; $retry++) {
            $volume = @($image | Get-Volume -ErrorAction SilentlyContinue)
            if ($volume.Count -eq 1 -and [string]$volume[0].DriveLetter -match '^[A-Z]$') { break }
            Start-Sleep -Milliseconds 300
        }
        if ($volume.Count -ne 1 -or [string]$volume[0].DriveLetter -notmatch '^[A-Z]$') { throw 'No unique ISO drive.' }
        $root = "$($volume[0].DriveLetter):\"
        $files = @{}
        foreach ($item in Get-ChildItem -LiteralPath $root -File -Recurse -Force) {
            if ($item.Name -in 'unattend.xml','autounattend.xml') { throw 'Use a clean ISO without unattended setup files.' }
            $rel = $item.FullName.Substring($root.Length)
            if ($item.Length -ge 4GB -and $rel -ne 'sources\install.wim') { throw "Too large for FAT32: $rel" }
            if ($rel.Length -gt 245 -or $rel -match '(^|\\)(\.{1,2}|CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|\\|$)|[ .](\\|$)|[:*?"<>|]' -or
                ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Unsupported ISO path: $rel" }
            $files.Add($rel,$item)
        }
        foreach ($key in 'efi\boot\bootx64.efi','sources\boot.wim','setup.exe') {
            if (!$files.ContainsKey($key)) { throw "Missing $key" }
        }
        $install = @('sources\install.wim','sources\install.esd','sources\install.swm' | Where-Object { $files.ContainsKey($_) })
        if ($install.Count -ne 1) { throw 'Expected a single Windows install image.' }
        $bytes = [Math]::Min([long]30GB, [long]($Disk.Size-64MB))
        $required = ($files.Values | Measure-Object Length -Sum).Sum + 512MB
        if ($required -le 512MB) { throw 'Empty source.' }
        if ($required -gt $bytes) { throw 'Insufficient FAT32 capacity.' }
        $split = $files[$install[0]].Length -ge 4GB
        if ($split) {
            $free = (Get-Volume -DriveLetter $env:TEMP[0]).SizeRemaining
            if ($free -lt $files[$install[0]].Length + 512MB) { throw 'Not enough temporary space to split install.wim.' }
            if (!(Test-Path -LiteralPath "$env:SystemRoot\System32\dism.exe")) { throw 'DISM is unavailable.' }
        }
        $summary = @($Iso, "Disk $($Disk.Number)   $($Disk.FriendlyName)   $($Disk.SerialNumber)",
            ('Disk {0:N1} GiB | FAT32 {1:N1} GiB | Required {2:N1} GiB' -f ($Disk.Size/1GB),($bytes/1GB),($required/1GB)),
            "GPT / UEFI x64   Split WIM: $split")
        if ($Preview) { $summary | Out-Host; Write-Host 'Preview only. USB unchanged.'; return }
        if ((Show-Menu 'ALL DATA ON THIS DISK WILL BE LOST' @('Cancel','ERASE entire disk and create USB') $summary) -ne 1) { return }
        if ($split) {
            Write-Host 'Splitting install.wim in the temporary folder before erase...'
            $stage = New-Item -ItemType Directory -Path (Join-Path $env:TEMP ([guid]::NewGuid().ToString()))
            $wim = $files[$install[0]].FullName
            $out = Join-Path $stage.FullName 'install.swm'
            & "$env:SystemRoot\System32\dism.exe" /Split-Image "/ImageFile:$wim" "/SWMFile:$out" /FileSize:3800 /CheckIntegrity
            if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $out)) { throw 'DISM split failed before erase.' }
            $files.Remove($install[0])
            foreach ($piece in Get-ChildItem -LiteralPath $stage.FullName -File) {
                if ($piece.Length -ge 4GB) { throw 'Split part too large.' }
                $files.Add("sources\$($piece.Name)",$piece)
            }
        }
        if (($files.Values | Measure-Object Length -Sum).Sum + 256MB -gt $bytes) { throw 'Payload too large.' }
        $null = Get-CheckedDisk $Disk
        foreach ($path in @($Iso,$programPath,$env:TEMP)) { Assert-SeparateDrive $path $Disk }
        Write-Host 'Preparing GPT and FAT32...'
        $dest = New-UsbVolume $Disk $bytes
        Copy-Payload $files $dest $Disk
        $i = $files.Count
        Write-Host "SUCCESS: $i files verified. Safely eject and test UEFI boot." -ForegroundColor Green
    } finally {
        try { if ($mountedHere) { Dismount-DiskImage -ImagePath $Iso | Out-Null } }
        finally { if ($stage) { Remove-Item -LiteralPath $stage.FullName -Recurse -Force } }
    }
}

function Show-Health {
    Write-Host "AtlasUSB $version | Windows $([Environment]::OSVersion.Version) | PowerShell $($PSVersionTable.PSVersion)"
    Write-Host "Logs: $logDir"
    foreach ($name in 'Get-Disk','Get-Volume','Get-Partition','Mount-DiskImage','Get-FileHash','dism.exe') {
        if (Get-Command $name -ErrorAction SilentlyContinue) { Write-Host "OK  $name" }
        else { Write-Host "Missing  $name" -ForegroundColor Yellow }
    }
    Get-Disk | Where-Object BusType -eq USB | ForEach-Object {
        Write-Host "Disk $($_.Number)  $($_.FriendlyName)  Eligible: $(Test-Eligible $_)"
    }
}

if ($SelfTest) {
    $fake = @{BusType='USB'; Size=16GB; UniqueId='id'; SerialNumber='123'; Number=7;
        IsBoot=$false; IsSystem=$false; IsReadOnly=$false; IsOffline=$false}
    if (!(Test-Eligible $fake)) { throw 'USB filter failed' }
    foreach ($field in 'IsBoot','IsSystem','IsReadOnly','IsOffline') {
        $bad = $fake.Clone()
        $bad[$field] = $true
        if (Test-Eligible ([pscustomobject]$bad)) { throw "Unsafe filter: $field" }
        $bad.Remove($field)
        if (Test-Eligible ([pscustomobject]$bad)) { throw "Missing field: $field" }
    }
    function Get-Disk { param($Number) return $fake }
    function Get-Partition { param($DriveLetter) return @{ DiskNumber=99 } }
    $changed=$fake.Clone()
    $changed.SerialNumber='other'
    try { $null=Get-CheckedDisk $changed; throw 'Disk swap accepted' }
    catch { if ($_.Exception.Message -notlike 'USB identity*') { throw } }
    try { Assert-Destination 'X:\' $fake; throw 'Drive swap accepted' }
    catch { if ($_.Exception.Message -notlike 'Destination drive*') { throw } }
    $fake.BusType='NVMe'
    if (Test-Eligible $fake) { throw 'Internal disk accepted' }
    function Clear-Host {}
    function Read-MenuKey { return $keys.Dequeue() }
    $keys = New-Object Collections.Queue
    foreach ($k in 'DownArrow','Enter','Escape','Enter','R') { $keys.Enqueue($k) }
    if ((Show-Menu 'Navigation' @('A','B')) -ne 1) { throw 'Navigation failed' }
    if ((Show-Menu 'Back' @('A','B')) -ne -1) { throw 'Escape failed' }
    if ((Show-Menu 'Confirm' @('Cancel','Erase')) -ne 0) { throw 'Unsafe default' }
    if ((Show-Menu 'USB' @('Disk','Refresh')) -ne 1) { throw 'Refresh failed' }
    Add-Type -AssemblyName System.Windows.Forms
    $dialog = New-Object System.Windows.Forms.OpenFileDialog
    $dialog.Dispose()
    if (!$programPath -or !(Test-Path -LiteralPath $programPath)) { throw 'Cannot locate program' }
    function Test-CopyLoop {
        function Assert-Destination($Root,$Disk) {
            if ($Root -ne $testDir) { throw 'Unexpected test path' }
        }
        $testDir = Join-Path $env:TEMP ([guid]::NewGuid().ToString())
        $null = [IO.Directory]::CreateDirectory($testDir)
        try {
            $small = Join-Path $testDir 'small file.bin'
            $large = Join-Path $testDir 'large.bin'
            [IO.File]::WriteAllText($small,'atlas')
            $stream = [IO.File]::Create($large)
            try { $stream.SetLength(64MB+71) } finally { $stream.Dispose() }
            $items = @{'nested\one.bin'=(Get-Item -LiteralPath $small); 'two.bin'=(Get-Item -LiteralPath $large)}
            Copy-Payload $items $testDir $fake
            $damaged = Join-Path $testDir 'nested\one.bin'
            [IO.File]::WriteAllText($damaged,'other')
            try { Assert-Copy $small $damaged; throw 'Corruption accepted' }
            catch { if ($_.Exception.Message -notlike 'Verification failed*') { throw } }
        } finally { Remove-Item -LiteralPath $testDir -Force -Recurse }
    }
    Test-CopyLoop
    Write-Host 'PASS copy, streamed copy, SHA-256 and tamper detection'
    Write-Host "PASS AtlasUSB $version startup, file dialog, menus and safety guards"
    return
}

try {
    if (![Environment]::Is64BitProcess) { throw 'Open 64-bit Windows PowerShell or AtlasUSB.exe.' }
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Right-click and select Run as administrator.' }
    while ($true) {
        $mode = Show-Menu 'Windows x64 / UEFI' @('Preview USB plan','Create Windows USB','Calculate ISO SHA-256','System diagnostics','Exit')
        if ($mode -in -1,4) { break }
        try {
            if ($mode -eq 3) { Show-Health }
            else {
                if ($mode -ne 2) {
                    $disk = Select-Usb
                    if (!$disk) { continue }
                }
                $iso = Select-Iso
                if (!$iso) { continue }
                if ($mode -eq 2) { Get-FileHash -LiteralPath $iso | Format-List | Out-Host }
                else { Invoke-Builder $disk $iso ($mode -eq 0) }
            }
        } catch { Write-Failure $_ }
        $null = Read-Host 'Enter to return'
    }
} catch { Write-Failure $_; throw }
