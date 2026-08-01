@{
    RootModule        = 'EnterpriseIdentityTools.psm1'
    ModuleVersion     = '0.3.0'
    GUID              = 'f3a9c1d2-7b44-4e8a-9c05-1de2a6b83c47'
    Author            = 'Darren Woodard'
    Description       = 'Identity lifecycle automation and hygiene tooling for hybrid Active Directory / Entra ID / Microsoft 365 environments. Part of the Enterprise Identity Lab.'
    PowerShellVersion = '5.1'
    RequiredModules   = @('ActiveDirectory')
    # Cloud phase also needs: Microsoft.Graph.Users, Microsoft.Graph.Identity.DirectoryManagement
    FunctionsToExport = @('Get-StaleUsers','New-NewHire','Disable-TerminatedUser')
    CmdletsToExport   = @()
    AliasesToExport   = @()
    PrivateData = @{
        PSData = @{
            Tags         = @('ActiveDirectory','EntraID','IAM','Microsoft365','Identity')
            ProjectUri   = 'https://github.com/<your-github-username>/EnterpriseIdentityLab'
            ReleaseNotes = '0.3.0 - Added Disable-TerminatedUser offboarding (revoke-first ordering, group capture, audit log).'
        }
    }
}
