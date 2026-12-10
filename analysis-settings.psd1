# PSScriptAnalyzer settings - rules intentionally not enforced, with reasons.
@{
    # PSAvoidUsingWriteHost: CLI setup scripts write colored console output by
    # design; the rule targets reusable modules.
    # PSAvoidGlobalVars: the lib shares log state across scopes via $global:,
    # and tests stub with globals.
    # PSReviewUnusedParameter: mock/stub signatures declare the full parameter
    # surface of the mocked command.
    # PSAvoidOverwritingBuiltInCmdlets: false positive on Write-Log - no such
    # built-in cmdlet in any supported PowerShell (verified via Get-Command on
    # 5.1 and 7); the analyzer's internal version list disagrees with the engine.
    ExcludeRules = @(
        'PSAvoidUsingWriteHost'
        'PSAvoidGlobalVars'
        'PSReviewUnusedParameter'
        'PSAvoidOverwritingBuiltInCmdlets'
    )
}
