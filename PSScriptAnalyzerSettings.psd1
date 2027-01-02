@{
  Severity     = @('Error', 'Warning')
  ExcludeRules = @(
    'PSAvoidUsingWriteHost'                       # progress is meant for the console and the transcript
    'PSUseShouldProcessForStateChangingFunctions' # private helpers, the public command supports -WhatIf
    'PSShouldProcess'                             # functions that only pass -WhatIf on to the functions they call
    'PSUseSingularNouns'
  )
}
