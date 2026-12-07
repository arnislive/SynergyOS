# Companion of disallow-data-collection.psd1: removes Synergy's fixed DiagTrack log-file
# sets through Synergy.Privacy while the install owns the machine.
$ErrorActionPreference = 'Stop'

Import-SynergyModule -Name Synergy.Privacy
Clear-SynergyTelemetryLogFiles
