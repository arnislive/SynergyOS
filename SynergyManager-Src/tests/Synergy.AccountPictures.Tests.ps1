BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    Add-Type -AssemblyName System.Drawing
    $script:RepoRoot = Split-Path -Parent $PSScriptRoot
    $script:OtherRoot = Join-Path $script:RepoRoot 'package\Executables\SynergyModules\Other'
    $script:ProfileScript = Join-Path $script:RepoRoot `
        'package\Executables\SynergyModules\Scripts\Tweaks\scripts\set-profile-pictures.ps1'
    $script:ProfileDefinition = Join-Path $script:RepoRoot `
        'package\Executables\SynergyModules\Scripts\Tweaks\scripts\set-profile-pictures.psd1'
}

Describe 'Synergy account pictures' {
    It 'ships user and guest pictures at every Windows size' {
        foreach ($name in 'user', 'guest') {
            foreach ($size in 448, 192, 48, 40, 32) {
                $path = Join-Path $script:OtherRoot "$name-$size.png"
                Test-Path -LiteralPath $path -PathType Leaf | Should -BeTrue
                $image = [Drawing.Image]::FromFile($path)
                try {
                    $image.Width | Should -Be $size
                    $image.Height | Should -Be $size
                }
                finally { $image.Dispose() }
            }
            foreach ($extension in 'png', 'bmp') {
                $path = Join-Path $script:OtherRoot "$name.$extension"
                Test-Path -LiteralPath $path -PathType Leaf | Should -BeTrue
                $image = [Drawing.Image]::FromFile($path)
                try {
                    $image.Width | Should -Be 448
                    $image.Height | Should -Be 448
                }
                finally { $image.Dispose() }
            }
        }
    }

    It 'uses the dark Synergy background and a centred mark' {
        $path = Join-Path $script:OtherRoot 'user-448.png'
        $image = [Drawing.Bitmap]::new($path)
        try {
            $corner = $image.GetPixel(0, 0)
            $corner.R | Should -Be 18
            $corner.G | Should -Be 20
            $corner.B | Should -Be 34
            $centre = $image.GetPixel(224, 224)
            ($centre.R + $centre.G + $centre.B) | Should -BeGreaterThan 200
        }
        finally { $image.Dispose() }
    }

    It 'installs the pictures and clears the account-picture cache' {
        $text = Get-Content -LiteralPath $script:ProfileScript -Raw
        $text | Should -Match 'Microsoft\\User Account Pictures'
        $text | Should -Match 'UseDefaultTile'
        $text | Should -Match 'AccountPicture\\Users'
        $text | Should -Match 'ie4uinit\.exe'
        $text | Should -Match "'-show'"
        $definition = Import-PowerShellDataFile -LiteralPath $script:ProfileDefinition
        $definition.OnUpgrade | Should -Be 'Both'
    }
}
