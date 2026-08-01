# Requires Pester 5+
# Structural tests that run anywhere (no domain required).

BeforeAll {
    $ModuleRoot = Split-Path $PSScriptRoot -Parent
    $Manifest   = Join-Path $ModuleRoot 'EnterpriseIdentityTools.psd1'
}

Describe 'EnterpriseIdentityTools module' {
    It 'has a valid manifest' {
        { Test-ModuleManifest -Path $Manifest -ErrorAction Stop } | Should -Not -Throw
    }

    It 'exports every Public function and nothing else' {
        $manifest = Test-ModuleManifest -Path $Manifest
        $public   = (Get-ChildItem "$ModuleRoot/Public/*.ps1").BaseName
        $manifest.ExportedFunctions.Keys | Sort-Object |
            Should -Be ($public | Sort-Object)
    }

    It 'every Public function has comment-based help with .SYNOPSIS and .EXAMPLE' {
        foreach ($file in Get-ChildItem "$ModuleRoot/Public/*.ps1") {
            $content = Get-Content $file -Raw
            $content | Should -Match '\.SYNOPSIS'
            $content | Should -Match '\.EXAMPLE'
        }
    }
}
