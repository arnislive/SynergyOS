# Companion for the FixMSStoreIssues toggle: runs StoreFixer. Invoke-SynergyStoreFixer runs in
# the silent TrustedInstaller broker when you run the launcher; nothing is recorded.

function Invoke-SynergyStoreFixer {
    param($Toggle)

    $storeFixer = Join-Path -Path $Toggle.SynergyModulesPath -ChildPath 'Tools\StoreFixer.exe'
    if (-not (Test-Path -LiteralPath $storeFixer -PathType Leaf)) {
        throw "Required StoreFixer executable is missing: '$storeFixer'."
    }

    # The TrustedInstaller broker always runs this silently.
    Invoke-SynergyToggleNativeCommand -FilePath $storeFixer -ArgumentList ([string[]]@('silent', '-wait')) `
        -AllowedExitCodes ([int[]]@(0)) | Out-Null
}
