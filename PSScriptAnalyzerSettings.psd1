@{
    # Used by the `lint` job in .github/workflows/ci.yml.
    # All default rules run; only Error-severity findings fail the check.
    Severity     = @('Error', 'Warning')
    ExcludeRules = @()
}
