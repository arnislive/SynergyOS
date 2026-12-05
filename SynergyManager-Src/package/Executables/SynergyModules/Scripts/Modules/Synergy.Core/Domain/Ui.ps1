# Synergy.Core domain: console presentation.
#
# One vocabulary for every interactive Synergy script: the toggle engine, companion
# functions, nested helpers and the hand-written entry scripts. Each line carries its
# meaning in words (Warning:, Error:, Next step:, Done:) so colour is only a hint and a
# transcript reads the same as the window. See docs/console-presentation.md.
#
# Prompts read through the host. A -NonInteractive or windowless process fails with a
# clear error instead of waiting forever; callers still gate prompts on their own
# silent flag so replay and installation never reach one.

$script:SynergyUiBrand = 'SynergyOS'
$script:SynergyRunOutcome = 'Applied'
# Whether the last line this vocabulary printed was blank, so the closing lines can
# separate themselves from the text above without stacking blank lines.
$script:SynergyUiLastLineBlank = $true

function Get-SynergyUiLine {
    <#
    .SYNOPSIS
        Splits text into console lines, prefixing the first and indenting the rest.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [AllowEmptyCollection()]
        [string[]]$Text,

        [string]$Prefix = ''
    )

    $lines = New-Object 'System.Collections.Generic.List[string]'
    foreach ($item in $Text) {
        foreach ($line in ([string]$item -split '\r?\n')) {
            $lines.Add($line)
        }
    }
    if ($lines.Count -eq 0) {
        $lines.Add('')
    }

    $indent = ' ' * $Prefix.Length
    for ($index = 0; $index -lt $lines.Count; $index++) {
        $lines[$index] = $(if ($index -eq 0) { $Prefix } else { $indent }) + $lines[$index]
    }
    return $lines.ToArray()
}

function Write-SynergyUiText {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [AllowEmptyCollection()]
        [string[]]$Text,

        [string]$Prefix = '',

        [string]$Color
    )

    foreach ($line in (Get-SynergyUiLine -Text $Text -Prefix $Prefix)) {
        if ($Color) {
            Write-Host $line -ForegroundColor $Color
        }
        else {
            Write-Host $line
        }
        $script:SynergyUiLastLineBlank = [string]::IsNullOrWhiteSpace($line)
    }
}

function Write-SynergyBlankLine {
    <#
    .SYNOPSIS
        Prints one blank line unless the previous line was already blank.
    #>
    if (-not $script:SynergyUiLastLineBlank) {
        Write-Host ''
        $script:SynergyUiLastLineBlank = $true
    }
}

function Read-SynergyConsoleLine {
    <#
    .SYNOPSIS
        Prints a prompt without a trailing colon and reads one line from the host.
        Returns $null when the host has no input (end of stream).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Prompt
    )

    Write-Host $Prompt -NoNewline
    $script:SynergyUiLastLineBlank = $false
    try {
        return $Host.UI.ReadLine()
    }
    catch {
        Write-Host ''
        throw "Synergy needed an answer to '$($Prompt.Trim())' but this window cannot take keyboard input: $($_.Exception.Message)"
    }
}

function Write-SynergyTitle {
    <#
    .SYNOPSIS
        Prints the Synergy heading for an interactive run and sets the window title.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Text,

        [string[]]$Explanation
    )

    $heading = "$script:SynergyUiBrand - $Text"
    try {
        $Host.UI.RawUI.WindowTitle = $heading
    }
    catch {
        $null = $_
    }

    Write-Host $heading -ForegroundColor Cyan
    Write-Host ('-' * $heading.Length) -ForegroundColor DarkCyan
    if ($Explanation) {
        Write-SynergyUiText -Text $Explanation
    }
    Write-Host ''
    $script:SynergyUiLastLineBlank = $true
}

function Write-SynergyNote {
    <#
    .SYNOPSIS
        Prints context the user needs before or after a change, as given.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string[]]$Text
    )

    Write-SynergyUiText -Text $Text
}

function Write-SynergyStep {
    <#
    .SYNOPSIS
        Announces work that takes noticeable time. Say how long when it is known.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Text
    )

    Write-SynergyUiText -Text $Text
}

function Write-SynergyWarning {
    <#
    .SYNOPSIS
        Prints a concrete consequence of the change after "Warning: ", in yellow.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string[]]$Text
    )

    Write-SynergyUiText -Text $Text -Prefix 'Warning: ' -Color Yellow
}

function Write-SynergySuccess {
    <#
    .SYNOPSIS
        Prints a verified fact the closing line doesn't already state, in green.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string[]]$Text
    )

    Write-SynergyUiText -Text $Text -Color Green
}

function Write-SynergyFailure {
    <#
    .SYNOPSIS
        Prints why something didn't happen after "Error: ", in red.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string[]]$Text
    )

    Write-SynergyUiText -Text $Text -Prefix 'Error: ' -Color Red
}

function Write-SynergyPartial {
    <#
    .SYNOPSIS
        Reports that part of the work applied and marks the run outcome Partial.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string[]]$Text
    )

    Set-SynergyRunOutcome -Outcome Partial
    Write-SynergyUiText -Text $Text -Prefix 'Partly done: ' -Color Yellow
}

function Write-SynergyNextStep {
    <#
    .SYNOPSIS
        Advice after a completed change. The run still counts as applied.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string[]]$Text
    )

    Write-SynergyUiText -Text $Text -Prefix 'Next step: ' -Color Cyan
}

function Write-SynergyManualStep {
    <#
    .SYNOPSIS
        Hands the change over to the user (Settings was opened, a choice must be made
        there) and marks the run outcome Manual so the closing line says so.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string[]]$Text
    )

    Set-SynergyRunOutcome -Outcome Manual
    Write-SynergyUiText -Text $Text -Prefix 'To finish: ' -Color Yellow
}

function Write-SynergyRestartNotice {
    <#
    .SYNOPSIS
        Prints the fixed sentence for a restart, sign-out or File Explorer restart, so
        every launcher says the same thing.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('Recommended', 'Required', 'SignOut', 'ExplorerRestarted', 'ExplorerRestartNeeded')]
        [string]$Kind
    )

    switch ($Kind) {
        'Recommended' {
            Write-SynergyUiText -Text 'Restart recommended: restart Windows to finish applying this change.' -Color Yellow
        }
        'Required' {
            Write-SynergyUiText -Text 'Restart required: this change takes effect after Windows restarts.' -Color Yellow
        }
        'SignOut' {
            Write-SynergyUiText -Text 'Sign out required: sign out and back in to finish applying this change.' -Color Yellow
        }
        'ExplorerRestarted' {
            Write-SynergyUiText -Text 'File Explorer was restarted to apply this change.'
        }
        'ExplorerRestartNeeded' {
            Write-SynergyUiText -Text 'Restart File Explorer, or sign out and back in, to see this change.' -Color Yellow
        }
    }
}

function Write-SynergyNotApplied {
    <#
    .SYNOPSIS
        The standard failure block of an interactive entry point: what was not applied,
        why, and where the full diagnostic went.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Title,

        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Reason,

        [string]$DetailsPath
    )

    Write-SynergyBlankLine
    Write-SynergyUiText -Text "Not applied: $Title." -Color Red
    Write-SynergyFailure -Text $Reason
    if ($DetailsPath) {
        Write-SynergyUiText -Text $DetailsPath -Prefix 'Details: '
    }
}

function Reset-SynergyRunOutcome {
    <#
    .SYNOPSIS
        Starts a run's outcome at Applied, before its work reports anything.
    #>
    $script:SynergyRunOutcome = 'Applied'
}

function Get-SynergyRunOutcome {
    <#
    .SYNOPSIS
        Returns how the current run ended so far: Applied, Manual or Partial.
    #>
    return $script:SynergyRunOutcome
}

function Set-SynergyRunOutcome {
    <#
    .SYNOPSIS
        Records how the current run ended. Partial outranks Manual, which outranks
        Applied, so a later weaker report never hides an earlier stronger one.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('Applied', 'Manual', 'Partial')]
        [string]$Outcome
    )

    $rank = @{ Applied = 0; Manual = 1; Partial = 2 }
    if ($rank[$Outcome] -ge $rank[$script:SynergyRunOutcome]) {
        $script:SynergyRunOutcome = $Outcome
    }
}

function Write-SynergyCompletion {
    <#
    .SYNOPSIS
        Prints the one closing line of an interactive run from the recorded outcome.
        Print it only after every part of the work finished and was recorded.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Title
    )

    Write-SynergyBlankLine
    switch (Get-SynergyRunOutcome) {
        'Applied' { Write-SynergySuccess -Text "Done: $Title." }
        'Manual' { Write-SynergyUiText -Text 'Not finished yet: complete the step above.' -Color Yellow }
        'Partial' { Write-SynergyUiText -Text "Partly done: $Title. Review the warnings above." -Color Yellow }
    }
}

function Read-SynergyYesNo {
    <#
    .SYNOPSIS
        Asks one yes/no question. y/yes and n/no in any case are accepted, Enter takes
        the default (No unless -DefaultYes), anything else asks again.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Question,

        [switch]$DefaultYes
    )

    $hint = if ($DefaultYes) { '[Y/n]' } else { '[y/N]' }
    while ($true) {
        $answer = Read-SynergyConsoleLine -Prompt "$Question $hint "
        if ($null -eq $answer) {
            return [bool]$DefaultYes
        }
        $answer = $answer.Trim()
        if ($answer.Length -eq 0) {
            return [bool]$DefaultYes
        }
        if ($answer -match '^(?i:y|yes)$') {
            return $true
        }
        if ($answer -match '^(?i:n|no)$') {
            return $false
        }
        Write-Host 'Please answer y or n.' -ForegroundColor Yellow
    }
}

function Read-SynergyChoice {
    <#
    .SYNOPSIS
        Shows a numbered list and returns the chosen 1-based index. -CurrentIndex marks
        the active option, which cannot be chosen again; -DefaultIndex is taken on Enter.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Question,

        [Parameter(Mandatory = $true)]
        [ValidateCount(1, 99)]
        [string[]]$Option,

        [ValidateRange(0, 99)]
        [int]$CurrentIndex = 0,

        [ValidateRange(0, 99)]
        [int]$DefaultIndex = 0
    )

    if ($CurrentIndex -gt $Option.Count -or $DefaultIndex -gt $Option.Count) {
        throw 'The current or default option index is outside the option list.'
    }

    Write-SynergyUiText -Text $Question
    for ($index = 1; $index -le $Option.Count; $index++) {
        $label = "  [$index] $($Option[$index - 1])"
        if ($index -eq $CurrentIndex) {
            $label += ' (current)'
        }
        elseif ($index -eq $DefaultIndex) {
            $label += ' (default)'
        }
        Write-Host $label
    }
    Write-Host ''
    $script:SynergyUiLastLineBlank = $true

    while ($true) {
        $answer = Read-SynergyConsoleLine -Prompt "Choose 1-$($Option.Count): "
        if ($null -eq $answer) {
            if ($DefaultIndex -gt 0) {
                return $DefaultIndex
            }
            throw 'No option was chosen because this window has no keyboard input.'
        }
        $answer = $answer.Trim()
        if ($answer.Length -eq 0 -and $DefaultIndex -gt 0) {
            return $DefaultIndex
        }

        $choice = 0
        if (-not [int]::TryParse($answer, [ref]$choice) -or $choice -lt 1 -or $choice -gt $Option.Count) {
            Write-Host "Please type a number from 1 to $($Option.Count)." -ForegroundColor Yellow
            continue
        }
        if ($choice -eq $CurrentIndex) {
            Write-Host 'That is already the current setting. Choose another option.' -ForegroundColor Yellow
            continue
        }
        return $choice
    }
}

function Wait-SynergyContinue {
    <#
    .SYNOPSIS
        The acknowledgement gate after a warning. Ctrl+C ends the run without changes.
    #>
    param(
        [string]$Message = 'Press Enter to continue, or Ctrl+C to cancel.'
    )

    $null = Read-SynergyConsoleLine -Prompt "$Message "
}

function Wait-SynergyExit {
    <#
    .SYNOPSIS
        The single exit pause of an interactive run. Only the owning entry point calls it.
    #>
    param(
        [string]$Message = 'Press Enter to exit.'
    )

    Write-SynergyBlankLine
    $null = Read-SynergyConsoleLine -Prompt "$Message "
}

function Read-MessageBox {
    <#
    .SYNOPSIS
        Shows a Windows message box. Reserved for flows that already run inside a
        dialog (the software picker); console flows use the prompt helpers above.
    #>
    param (
        [Parameter(Mandatory = $true)]
        [string]$Title,
        [Parameter(Mandatory = $true)]
        [string]$Body,
        [ValidateSet('Stop', 'Question', 'Warning', 'Info', 'Information')]
        [string]$Icon = 'Info',
        [ValidateSet('Ok', 'OkCancel', 'AbortRetryIgnore', 'YesNoCancel', 'YesNo', 'RetryAndCancel')]
        [string]$Buttons = 'YesNo',
        [int]$Timeout = 0,
        [switch]$NoTopmost
    )

    $iconValues = @{ Stop = 16; Question = 32; Warning = 48; Info = 64; Information = 64 }
    $buttonValues = @{ Ok = 0; OkCancel = 1; AbortRetryIgnore = 2; YesNoCancel = 3; YesNo = 4; RetryAndCancel = 5 }
    $value = $iconValues[$Icon] + $buttonValues[$Buttons]
    if (-not $NoTopmost) { $value += 4096 }

    $result = (New-Object -ComObject 'Wscript.Shell').Popup($Body, $Timeout, $Title, $value)
    $results = @{
        1 = 'Ok'
        2 = 'Cancel'
        3 = 'Abort'
        4 = 'Retry'
        5 = 'Ignore'
        6 = 'Yes'
        7 = 'No'
    }

    if ($result -and $results.ContainsKey([int]$result)) {
        return $results[[int]$result]
    }
    return 'None'
}
