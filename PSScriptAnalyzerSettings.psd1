# PSScriptAnalyzer settings (run with tools\lint.ps1; CI pins PSScriptAnalyzer 1.25.0 on Windows PowerShell 5.1).
# Every Error and Warning rule runs, including the security rules (plain-text passwords, ConvertTo-SecureString
# -AsPlainText, Invoke-Expression, credential parameters, hardcoded computer names, broken hash algorithms,
# unencrypted authentication) and the correctness rules (automatic-variable assignment, $null comparison order,
# overriding built-in cmdlets, aliases). Only these are excluded, as style or false positives for console scripts:
@{
  Severity     = @('Error', 'Warning')
  ExcludeRules = @(
    'PSAvoidUsingWriteHost',                        # console scripts and tests write to the host on purpose
    'PSUseSingularNouns',                           # naming style
    'PSUseApprovedVerbs',                           # naming style; script-local helpers, not exported module commands
    'PSAvoidUsingPositionalParameters',             # style (Information)
    'PSUseShouldProcessForStateChangingFunctions',  # script-local helpers; the scripts implement their own -WhatIf plan
    'PSAvoidUsingEmptyCatchBlock',                  # deliberate best-effort steps (optional cleanup, toasts, UI cosmetics)
    'PSReviewUnusedParameter'                       # false positives for script parameters used inside functions and scriptblocks
  )
}
