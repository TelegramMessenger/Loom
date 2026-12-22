param([string]$Step, [string]$Root)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
function Wait-For($check) {
    for ($attempt = 0; $attempt -lt 480; $attempt++) {
        $result = & $check
        if ($result) { return $result }
        Start-Sleep -Milliseconds 250
    }
    throw "Timeout waiting for $check"
}

if ($Step -eq 'Notepad') {
    $name = Split-Path -Leaf $Root
    $document = Join-Path $Root "$name.txt"
    New-Item -Path $document -ItemType File | Out-Null
    Start-Process notepad.exe -ArgumentList ('"' + $document + '"')
    $shell = New-Object -ComObject WScript.Shell
    $editor = Wait-For {
        Get-Process -Name Notepad -ErrorAction SilentlyContinue |
            Where-Object { $_.MainWindowTitle -like "*$name*" } |
            Select-Object -First 1
    }
    for ($attempt = 0; $attempt -lt 4; $attempt++) {
        $editor.Refresh()
        if ($editor.MainWindowTitle -notlike "*$name*") { throw 'Notepad switched documents' }
        Wait-For { $shell.AppActivate([int]$editor.Id) } | Out-Null
        Start-Sleep -Seconds 2
        [Windows.Forms.SendKeys]::SendWait('^a^v')
        Start-Sleep -Seconds 2
        [Windows.Forms.SendKeys]::SendWait('^s')
        Start-Sleep -Seconds 2
        if ((Get-Item $document).Length -gt 0) { break }
    }
    if ((Get-Item $document).Length -eq 0) { throw 'Notepad did not save the pasted text' }
    [Windows.Forms.Clipboard]::Clear()
    [Windows.Forms.SendKeys]::SendWait('^a')
    Start-Sleep -Milliseconds 500
    [Windows.Forms.SendKeys]::SendWait('^c')
    Wait-For { [Windows.Forms.Clipboard]::ContainsText() } | Out-Null
    [Windows.Forms.SendKeys]::SendWait('^w')
} elseif ($Step -eq 'Explorer') {
    $target = Join-Path $Root 'target'
    $shell = New-Object -ComObject Shell.Application
    $shell.Explore($target)
    $window = Wait-For { $shell.Windows() | Where-Object { $_.Document.Folder.Self.Path -eq $target } | Select-Object -First 1 }
    try {
        $folder = $window.Document.Folder
        $folder.Self.InvokeVerb('paste')
        Wait-For { $folder.Items().Count -eq 2 } | Out-Null
        Start-Sleep -Milliseconds 500
        foreach ($item in $folder.Items()) { $window.Document.SelectItem($item, 1) }
        $selection = $window.Document.SelectedItems()
        if ($selection.Count -ne 2) { throw 'Expected two selected items' }
        [Windows.Forms.Clipboard]::Clear()
        $selection.InvokeVerbEx('copy')
        Wait-For { [Windows.Forms.Clipboard]::ContainsFileDropList() } | Out-Null
    } finally {
        $window.Quit()
    }
} else { throw "Unexpected step $Step" }
