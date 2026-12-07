# PowerShell modules

This folder holds the `Synergy.*` PowerShell modules that the installer, toggles, tweaks and entry scripts share.
It's for contributors who add or change module functions.
The [architecture overview](../../../../../docs/architecture.md) lists what each module is responsible for.

## Layout

Each module is a folder named after it.

- `Synergy.<Name>.psd1` is the manifest, and lists the module's public functions in `FunctionsToExport`.
- `Synergy.<Name>.psm1` imports the modules it depends on, dot-sources its domain files and exports its public functions.
- `Domain/` holds one `.ps1` file for each area the module covers, such as `Synergy.Software/Domain/CbsPackages.ps1`.
  Small modules keep their functions in the `.psm1` and have no `Domain` folder.

`Synergy.Core` also has a `Native` folder with `Synergy.Native.cs`, which holds every P/Invoke and COM interop declaration.

`tests/Synergy.Contracts.Tests.ps1` checks that each module folder has one manifest named after it, and that each module exports exactly the functions its manifest lists.

## Import a module

Synergy imports its modules by exact path, so a module with the same name elsewhere can't take their place.

- Scripts in `Scripts/Entry` dot-source `Scripts/Initialize-SynergyPowerShell.ps1` before anything else, and so do many other scripts that start their own process.
  The bootstrap sets `PSModulePath` to this folder followed by the inbox Windows PowerShell modules, and imports the inbox modules Synergy uses from their exact manifests.
- Entry scripts and install tasks import modules from their manifest path.

  ```powershell
  Import-Module -Name (Join-Path $modulesRoot 'Synergy.Core\Synergy.Core.psd1') -Force -ErrorAction Stop
  ```

- Toggle companions and tweak scripts call `Import-SynergyModule -Name Synergy.<Name>`, from `Synergy.Core`.
  It imports the manifest beside `Synergy.Core` into the global session state, and reuses a module that's already loaded.
- A module imports the modules it depends on from `..\Synergy.<Name>\Synergy.<Name>.psd1`, without `-Force`.
  In Windows PowerShell 5.1, a nested forced import unloads the caller's copy of the module.

A companion function never takes the name of the module function it calls, so it can't shadow that function.
