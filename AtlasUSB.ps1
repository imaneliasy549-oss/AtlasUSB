#Requires -Version 5.1
param([switch]$SelfTest)
$ErrorActionPreference = 'Stop'
$version = '0.0.1'

function Show-Menu([string]$Title, [string[]]$Items, [string[]]$Details=@()) {
    $pos = 0
    while ($true) {
        Clear-Host
        Write-Host "  AtlasUSB $version   /   $Title" -ForegroundColor Cyan
        foreach ($line in $Details) { Write-Host "  $line" -ForegroundColor Yellow }
        Write-Host ''
        $first = [Math]::Max(0,$pos-7)
        for ($i=$first; $i -lt [Math]::Min($Items.Count,$first+10); $i++) {
            if ($pos -eq $i) { Write-Host " > $($Items[$i]) " -ForegroundColor Black -BackgroundColor Cyan }
            else { Write-Host "   $($Items[$i])" }
        }
        Write-Host '  Up / Down    Enter to select    Esc to go back'
        switch ([Console]::ReadKey($true).Key.ToString()) {
            'Escape' { return -1 }
            'UpArrow' { $pos = ($pos+$Items.Count-1)%$Items.Count }
            'DownArrow' { $pos = ($pos+1)%$Items.Count }
            'Enter' { return $pos }
        }
    }
}

function Test-Eligible($Disk) {
    return ($Disk.BusType -eq 'USB' -and !$Disk.IsBoot -and !$Disk.IsSystem -and
        !$Disk.IsReadOnly -and !$Disk.IsOffline -and $Disk.Size -ge 8000000000 -and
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
        $n = Show-Menu 'Select USB' ($labels + @('Refresh','Back')) @('Only writable USB drives with a serial and ID, 8 GB or larger.')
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
    if (!$part.DriveLetter -or $part.DiskNumber -ne $Disk.Number) { throw 'Unexpected partition.' }
    $part | Format-Volume -FileSystem FAT32 -NewFileSystemLabel ATLASUSB -Confirm:$false -Force | Out-Null
    $null = Get-CheckedDisk $Disk
    $volume = $part | Get-Volume
    if ($volume.FileSystem -ne 'FAT32') { throw 'FAT32 format failed.' }
    return "$($part.DriveLetter):\"
}

function Invoke-Builder($Disk,$Iso,[bool]$Preview) {
    foreach ($path in @($Iso,$PSScriptRoot,$env:TEMP)) { Assert-SeparateDrive $path $Disk }
    $mountedHere = $false
    $stage = $null
    try {
        $image = Get-DiskImage -ImagePath $Iso
        if (!$image.Attached) {
            $image = Mount-DiskImage -ImagePath $Iso -Access ReadOnly -PassThru
            $mountedHere = $true
        }
        $volume = @($image | Get-Volume)
        if ($volume.Count -ne 1 -or !$volume[0].DriveLetter) { throw 'No unique ISO drive.' }
        $root = "$($volume[0].DriveLetter):\"
        $files = @{}
        foreach ($item in Get-ChildItem -LiteralPath $root -File -Recurse -Force) {
            if ($item.Name -in 'unattend.xml','autounattend.xml') { throw 'Use a clean ISO without unattended setup files.' }
            $rel = $item.FullName.Substring($root.Length)
            if ($item.Length -ge 4GB -and $rel -ne 'sources\install.wim') { throw "Too large for FAT32: $rel" }
            $files[$rel] = $item
        }
        foreach ($key in 'efi\boot\bootx64.efi','sources\boot.wim','setup.exe') {
            if (!$files.ContainsKey($key)) { throw "Missing $key" }
        }
        $install = @('sources\install.wim','sources\install.esd','sources\install.swm' | Where-Object { $files.ContainsKey($_) })
        if ($install.Count -ne 1) { throw 'Expected a single Windows install image.' }
        $bytes = [Math]::Min([long]30GB, [long]($Disk.Size-64MB))
        $required = ($files.Values | Measure-Object Length -Sum).Sum + 512MB
        if ($required -gt $bytes) { throw 'Insufficient FAT32 capacity.' }
        $split = $files[$install[0]].Length -ge 4GB
        $summary = @($Iso, "Disk $($Disk.Number)   $($Disk.FriendlyName)   $($Disk.SerialNumber)",
            ('Disk {0:N1} GiB | FAT32 {1:N1} GiB | Required {2:N1} GiB' -f ($Disk.Size/1GB),($bytes/1GB),($required/1GB)),
            "GPT / UEFI x64   Split WIM: $split")
        if ($Preview) { $summary | Out-Host; Write-Host 'Preview only. USB unchanged.'; return }
        if ((Show-Menu 'ALL DATA ON THIS DISK WILL BE LOST' @('Cancel','ERASE entire disk and create USB') $summary) -ne 1) { return }
        if ($split) {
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
        $dest = New-UsbVolume $Disk $bytes
        $i = 0
        foreach ($rel in $files.Keys) {
            Write-Progress -Activity 'Copy and verify SHA-256' -Status $rel -PercentComplete (100*$i/$files.Count)
            $target = Join-Path $dest $rel
            $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
            $source = $files[$rel].FullName
            [IO.File]::Copy($source,$target,$false)
            if ((Get-FileHash -LiteralPath $source).Hash -ne (Get-FileHash -LiteralPath $target).Hash) {
                throw "Verification failed: $rel"
            }
            $i++
        }
        $null = Get-CheckedDisk $Disk
        Write-Progress -Activity 'Copy and verify SHA-256' -Completed
        Write-Host "SUCCESS: $i files verified. Safely eject and test UEFI boot." -ForegroundColor Green
    } finally {
        if ($mountedHere) { Dismount-DiskImage -ImagePath $Iso | Out-Null }
        if ($stage) { Remove-Item -LiteralPath $stage.FullName -Recurse -Force }
    }
}

if ($SelfTest) {
    $fake = @{BusType='USB'; Size=16GB; UniqueId='id'; SerialNumber='123'}
    if (!(Test-Eligible $fake)) { throw 'USB filter failed' }
    foreach ($field in 'IsBoot','IsSystem','IsReadOnly','IsOffline') {
        $bad = $fake.Clone()
        $bad[$field] = $true
        if (Test-Eligible $bad) { throw "Unsafe filter: $field" }
    }
    $fake.BusType='NVMe'
    if (Test-Eligible $fake) { throw 'Internal disk accepted' }
    return
}

while ($true) {
    $mode = Show-Menu 'Windows x64 / UEFI' @('Preview USB plan','Create Windows USB','Calculate ISO SHA-256','Exit')
    if ($mode -in -1,3) { break }
    try {
        if ($mode -ne 2) {
            $disk = Select-Usb
            if (!$disk) { continue }
        }
        $iso = Select-Iso
        if (!$iso) { continue }
        if ($mode -eq 2) { Get-FileHash -LiteralPath $iso | Format-List | Out-Host }
        else { Invoke-Builder $disk $iso ($mode -eq 0) }
    } catch { Write-Host "Stopped: $_" -ForegroundColor Red }
    $null = Read-Host 'Enter to return'
}
