@{
    Name        = 'Configure OEM Information'
    Description = 'Sets the OEM information in Settings to show the Synergy version and the Synergy Discord server.'
    Registry    = @(
        @{ Path = 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\OEMInformation'; Name = 'Manufacturer'; Type = 'String'; Data = 'Synergy Team' }
        @{ Path = 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\OEMInformation'; Name = 'SupportURL'; Type = 'String'; Data = 'https://synergyos.arnislive.com/community' }
        @{ Path = 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\OEMInformation'; Name = 'SupportPhone'; Type = 'String'; Data = 'https://github.com/arnislive/SynergyOS' }
    )
    # Fills in the dynamic values (Synergy version/model) that cannot be expressed declaratively.
    Script      = 'config-oem-information.ps1'
}
