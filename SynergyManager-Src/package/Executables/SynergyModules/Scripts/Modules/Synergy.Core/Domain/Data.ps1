# Synergy.Core domain: data-file loading and sibling module import.

function Import-SynergyDataFile {
    <#
    .SYNOPSIS
        Loads a PowerShell data file (.psd1) as a hashtable without executing code.
        Every Synergy process pins module resolution through Initialize-SynergyPowerShell.ps1
        before it reaches this function, so the inbox cmdlet is always the one that runs.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$LiteralPath
    )

    return Microsoft.PowerShell.Utility\Import-PowerShellDataFile -LiteralPath $LiteralPath -ErrorAction Stop
}

function Import-SynergyModule {
    <#
    .SYNOPSIS
        Imports a sibling Synergy module by name from its exact manifest beside Synergy.Core,
        so callers never depend on PSModulePath or an ambient module with the same name.
        An already-loaded module is reused: in Windows PowerShell 5.1, nested forced
        imports would unload commands that a long-running caller still uses.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidatePattern('^Synergy\.[A-Za-z]+$', Options = [Text.RegularExpressions.RegexOptions]::None)]
        [string]$Name
    )

    $manifest = [IO.Path]::GetFullPath(
        [IO.Path]::Combine($PSScriptRoot, '..', '..', $Name, "$Name.psd1")
    )
    if (-not [IO.File]::Exists($manifest)) {
        throw "The Synergy module manifest '$manifest' is missing."
    }

    # Import into the global session state, where entry scripts and toggle companion
    # functions run. Every sibling module imports Synergy.Core itself, and importing such a
    # sibling from inside Synergy.Core's own session state recurses without end.
    Import-Module -Name $manifest -Global -ErrorAction Stop
}
