[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$FetchUrl,

    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$Ref,

    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[0-9a-f]{40}$')]
    [string]$Commit,

    [string]$PublicDirectory
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$gitEnvironmentNames = @(
    'GIT_ALTERNATE_OBJECT_DIRECTORIES',
    'GIT_CEILING_DIRECTORIES',
    'GIT_COMMON_DIR',
    'GIT_CONFIG',
    'GIT_CONFIG_COUNT',
    'GIT_CONFIG_GLOBAL',
    'GIT_CONFIG_NOSYSTEM',
    'GIT_CONFIG_PARAMETERS',
    'GIT_CONFIG_SYSTEM',
    'GIT_DIR',
    'GIT_DISCOVERY_ACROSS_FILESYSTEM',
    'GIT_GRAFT_FILE',
    'GIT_IMPLICIT_WORK_TREE',
    'GIT_INDEX_FILE',
    'GIT_INTERNAL_SUPER_PREFIX',
    'GIT_NAMESPACE',
    'GIT_NO_REPLACE_OBJECTS',
    'GIT_OBJECT_DIRECTORY',
    'GIT_PREFIX',
    'GIT_QUARANTINE_PATH',
    'GIT_REPLACE_REF_BASE',
    'GIT_SHALLOW_FILE',
    'GIT_TEMPLATE_DIR',
    'GIT_WORK_TREE'
)

function Invoke-Git {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Arguments
    )

    $output = & git @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "git command failed with exit code $LASTEXITCODE"
    }

    return $output
}

function Get-NormalizedPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $fullPath = [System.IO.Path]::GetFullPath($Path)
    $root = [System.IO.Path]::GetPathRoot($fullPath)
    if ($fullPath.Equals($root, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $root
    }

    $trimCharacters = [char[]]@(
        [System.IO.Path]::DirectorySeparatorChar,
        [System.IO.Path]::AltDirectorySeparatorChar
    )
    return $fullPath.TrimEnd($trimCharacters)
}

function Resolve-SafeDirectory {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,

        [Parameter(Mandatory = $true)]
        [string]$Description
    )

    $inputPath = Get-NormalizedPath -Path $Path
    $inputDirectory = Get-Item -LiteralPath $inputPath -Force -ErrorAction Stop
    if (-not $inputDirectory.PSIsContainer) {
        throw "$Description is not a directory"
    }

    $candidate = $inputPath
    while ($true) {
        $item = Get-Item -LiteralPath $candidate -Force -ErrorAction Stop
        if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "$Description contains a symbolic link or junction: $candidate"
        }

        $parent = [System.IO.Directory]::GetParent($candidate)
        if ($null -eq $parent) {
            break
        }

        $parentPath = Get-NormalizedPath -Path $parent.FullName
        if ($parentPath -eq $candidate) {
            break
        }

        $candidate = $parentPath
    }

    $resolvedPath = Resolve-Path -LiteralPath $inputPath -ErrorAction Stop
    if ($resolvedPath.Provider.Name -ne 'FileSystem') {
        throw "$Description is not a file-system path"
    }

    $fullPath = Get-NormalizedPath -Path $resolvedPath.ProviderPath
    if (-not $fullPath.Equals($inputPath, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "$Description resolves through a symbolic link or junction"
    }

    $directory = Get-Item -LiteralPath $fullPath -Force -ErrorAction Stop
    if (-not $directory.PSIsContainer) {
        throw "$Description is not a directory"
    }

    $candidate = $fullPath
    while ($true) {
        $item = Get-Item -LiteralPath $candidate -Force -ErrorAction Stop
        if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "$Description contains a symbolic link or junction: $candidate"
        }

        $parent = [System.IO.Directory]::GetParent($candidate)
        if ($null -eq $parent) {
            break
        }

        $parentPath = Get-NormalizedPath -Path $parent.FullName
        if ($parentPath -eq $candidate) {
            break
        }

        $candidate = $parentPath
    }

    return $fullPath
}

function Test-PathWithin {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Candidate,

        [Parameter(Mandatory = $true)]
        [string]$Parent
    )

    if ($Candidate.Equals($Parent, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $true
    }

    $trimCharacters = [char[]]@(
        [System.IO.Path]::DirectorySeparatorChar,
        [System.IO.Path]::AltDirectorySeparatorChar
    )
    $prefix = $Parent.TrimEnd($trimCharacters) + [System.IO.Path]::DirectorySeparatorChar
    return $Candidate.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)
}

function Get-GitWorktree {
    param(
        [Parameter(Mandatory = $true)]
        [string]$StartPath,

        [Parameter(Mandatory = $true)]
        [string]$Description
    )

    $savedErrorActionPreference = $ErrorActionPreference
    $output = $null
    $exitCode = $null

    try {
        $ErrorActionPreference = 'Continue'
        $output = & git -C $StartPath rev-parse --show-toplevel 2>$null
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $savedErrorActionPreference
    }

    if ($null -eq $exitCode) {
        throw 'unable to probe for a Git worktree'
    }

    if ($exitCode -ne 0) {
        return $null
    }

    $worktree = (($output | Out-String).Trim())
    return (Resolve-SafeDirectory -Path $worktree -Description $Description)
}

function Invoke-CheckoutGit {
    param(
        [Parameter(Mandatory = $true)]
        [string]$GitDirectory,

        [Parameter(Mandatory = $true)]
        [string]$Worktree,

        [Parameter(Mandatory = $true)]
        [string]$HooksDirectory,

        [Parameter(Mandatory = $true)]
        [string[]]$Arguments
    )

    $baseArguments = @(
        "--git-dir=$GitDirectory",
        "--work-tree=$Worktree",
        '-c',
        "core.hooksPath=$HooksDirectory"
    )
    return (Invoke-Git -Arguments ($baseArguments + $Arguments))
}

function Invoke-WithIsolatedCheckoutConfig {
    param(
        [Parameter(Mandatory = $true)]
        [string]$GitDirectory,

        [Parameter(Mandatory = $true)]
        [string]$Worktree,

        [Parameter(Mandatory = $true)]
        [string]$HooksDirectory,

        [Parameter(Mandatory = $true)]
        [string]$EmptyConfig,

        [Parameter(Mandatory = $true)]
        [string[]]$Arguments
    )

    $configurationNames = @(
        'GIT_CONFIG_GLOBAL',
        'GIT_CONFIG_SYSTEM',
        'GIT_CONFIG_NOSYSTEM'
    )
    $savedConfiguration = @{}

    try {
        foreach ($name in $configurationNames) {
            $savedConfiguration[$name] = [System.Environment]::GetEnvironmentVariable(
                $name,
                [System.EnvironmentVariableTarget]::Process
            )
        }

        [System.Environment]::SetEnvironmentVariable(
            'GIT_CONFIG_GLOBAL',
            $EmptyConfig,
            [System.EnvironmentVariableTarget]::Process
        )
        [System.Environment]::SetEnvironmentVariable(
            'GIT_CONFIG_SYSTEM',
            $EmptyConfig,
            [System.EnvironmentVariableTarget]::Process
        )
        [System.Environment]::SetEnvironmentVariable(
            'GIT_CONFIG_NOSYSTEM',
            '1',
            [System.EnvironmentVariableTarget]::Process
        )

        $checkoutArguments = @(
            '-c',
            'core.autocrlf=false',
            '-c',
            'core.eol=lf'
        ) + $Arguments

        $output = Invoke-CheckoutGit `
            -GitDirectory $GitDirectory `
            -Worktree $Worktree `
            -HooksDirectory $HooksDirectory `
            -Arguments $checkoutArguments
        return $output
    }
    finally {
        foreach ($name in $configurationNames) {
            [System.Environment]::SetEnvironmentVariable(
                $name,
                $savedConfiguration[$name],
                [System.EnvironmentVariableTarget]::Process
            )
        }
    }
}

$savedGitEnvironment = @{}
$checkoutRoot = $null
$completed = $false
$result = $null
$savedConsoleOutputEncoding = [Console]::OutputEncoding
$consoleOutputEncodingChanged = $false

try {
    foreach ($name in $gitEnvironmentNames) {
        $savedGitEnvironment[$name] = [System.Environment]::GetEnvironmentVariable(
            $name,
            [System.EnvironmentVariableTarget]::Process
        )
    }

    foreach ($name in $gitEnvironmentNames) {
        [System.Environment]::SetEnvironmentVariable(
            $name,
            $null,
            [System.EnvironmentVariableTarget]::Process
        )
    }

    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $consoleOutputEncodingChanged = $true

    if ($FetchUrl -match '^-|[\x00-\x1f?#]|example\.invalid|^[\w-]+::|^(https?|git|file)://[^/]*@|^ssh://[^/]*:[^/]*@' -or
        $Commit -cnotmatch '^[0-9a-f]{40}\z' -or $Commit -match '^0{40}$') {
        throw 'invalid or unconfigured repository address or commit'
    }
    if ($Ref -ceq '@public') {
        if ($PublicDirectory -notmatch '^[A-Za-z0-9_./-]+$' -or
            "/$PublicDirectory/" -match '//|/\.{1,2}/|/\.git/') {
            throw 'invalid public skill directory'
        }
    } else {
        if ($PublicDirectory -or $Ref -cnotmatch '^refs/(heads|tags)/.+$') {
            throw 'ref must be a full branch or tag reference'
        }
        Invoke-Git -Arguments @('check-ref-format', $Ref) | Out-Null
    }

    $scriptDirectory = Resolve-SafeDirectory `
        -Path (Split-Path -Parent $MyInvocation.MyCommand.Path) `
        -Description 'loader directory'
    $currentDirectory = Resolve-SafeDirectory `
        -Path (Get-Location).ProviderPath `
        -Description 'current directory'
    $currentWorktree = Get-GitWorktree `
        -StartPath $currentDirectory `
        -Description 'current Git worktree'
    $scriptWorktree = Get-GitWorktree `
        -StartPath $scriptDirectory `
        -Description 'loader Git worktree'
    $tempBase = Resolve-SafeDirectory `
        -Path ([System.IO.Path]::GetTempPath()) `
        -Description 'temporary directory'

    foreach ($worktree in @($currentDirectory, $currentWorktree, $scriptWorktree)) {
        if ($null -ne $worktree -and (Test-PathWithin -Candidate $tempBase -Parent $worktree)) {
            throw "temporary directory is inside a Git worktree: $worktree"
        }
    }

    $checkoutRoot = Join-Path `
        $tempBase `
        ("ai-prototype-workflow.{0}" -f [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $checkoutRoot | Out-Null
    $checkoutRoot = Resolve-SafeDirectory `
        -Path $checkoutRoot `
        -Description 'temporary checkout directory'

    foreach ($worktree in @($currentWorktree, $scriptWorktree)) {
        if ($null -ne $worktree -and (Test-PathWithin -Candidate $checkoutRoot -Parent $worktree)) {
            throw "temporary checkout directory is inside a Git worktree: $worktree"
        }
    }

    $checkoutPath = Join-Path $checkoutRoot 'source'
    $emptyTemplate = Join-Path $checkoutRoot 'empty-template'
    New-Item -ItemType Directory -Path $emptyTemplate | Out-Null

    Invoke-Git -Arguments @(
        '-c',
        "core.hooksPath=$emptyTemplate",
        '-c',
        "core.worktree=$checkoutPath",
        'init',
        '-q',
        '--object-format=sha1',
        "--template=$emptyTemplate",
        $checkoutPath
    ) | Out-Null

    $gitDirectory = Join-Path $checkoutPath '.git'
    $disabledHooks = Join-Path $gitDirectory 'disabled-hooks'
    $infoDirectory = Join-Path $gitDirectory 'info'
    $emptyConfig = Join-Path $gitDirectory 'empty.gitconfig'
    New-Item -ItemType Directory -Path $disabledHooks | Out-Null
    New-Item -ItemType Directory -Path $infoDirectory | Out-Null
    Remove-Item -LiteralPath $emptyTemplate

    [System.IO.File]::WriteAllText(
        (Join-Path $infoDirectory 'attributes'),
        "* -filter -text -eol -ident -working-tree-encoding`n"
    )
    [System.IO.File]::WriteAllText($emptyConfig, '')

    $actualWorktree = (
        Invoke-CheckoutGit `
            -GitDirectory $gitDirectory `
            -Worktree $checkoutPath `
            -HooksDirectory $disabledHooks `
            -Arguments @('rev-parse', '--show-toplevel') |
            Out-String
    ).Trim()
    $actualWorktree = Resolve-SafeDirectory `
        -Path $actualWorktree `
        -Description 'temporary Git worktree'

    if ($actualWorktree -ne $checkoutPath) {
        throw 'temporary Git worktree resolved outside the checkout directory'
    }

    Invoke-CheckoutGit `
        -GitDirectory $gitDirectory `
        -Worktree $checkoutPath `
        -HooksDirectory $disabledHooks `
        -Arguments @('remote', 'add', 'origin', $FetchUrl) |
        Out-Null
    $fetchArguments = @('fetch', '-q', '--depth', '1', '--', 'origin', $Ref)
    if ($Ref -ceq '@public') {
        $checkoutOptions = @{
            GitDirectory = $gitDirectory
            Worktree = $checkoutPath
            HooksDirectory = $disabledHooks
        }
        Invoke-CheckoutGit @checkoutOptions -Arguments @('config', 'core.sparseCheckout', 'true') | Out-Null
        Invoke-CheckoutGit @checkoutOptions -Arguments @('config', 'core.sparseCheckoutCone', 'false') | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $infoDirectory 'sparse-checkout'), "/$PublicDirectory/`n")
        $fetchArguments = @('fetch', '-q', '--no-tags', '--depth', '1', '--filter=blob:none', '--', 'origin', $Commit)
    }
    Invoke-CheckoutGit `
        -GitDirectory $gitDirectory `
        -Worktree $checkoutPath `
        -HooksDirectory $disabledHooks `
        -Arguments $fetchArguments |
        Out-Null

    $actualCommit = (
        Invoke-CheckoutGit `
            -GitDirectory $gitDirectory `
            -Worktree $checkoutPath `
            -HooksDirectory $disabledHooks `
            -Arguments @('rev-parse', '--verify', 'FETCH_HEAD^{commit}') |
            Out-String
    ).Trim()

    if ($actualCommit -ne $Commit) {
        throw "pinned ref resolved to $actualCommit, expected $Commit"
    }

    Invoke-WithIsolatedCheckoutConfig `
        -GitDirectory $gitDirectory `
        -Worktree $checkoutPath `
        -HooksDirectory $disabledHooks `
        -EmptyConfig $emptyConfig `
        -Arguments @('checkout', '-q', '--detach', $actualCommit) |
        Out-Null
    Invoke-WithIsolatedCheckoutConfig `
        -GitDirectory $gitDirectory `
        -Worktree $checkoutPath `
        -HooksDirectory $disabledHooks `
        -EmptyConfig $emptyConfig `
        -Arguments @('diff', '--quiet', '--no-ext-diff', $actualCommit, '--') |
        Out-Null

    if ($PublicDirectory) {
        $mode = Invoke-CheckoutGit @checkoutOptions -Arguments @('ls-tree', $actualCommit, '--', "$PublicDirectory/SKILL.md")
        if (-not $mode -or $mode -notmatch '^100(644|755) blob ') {
            throw 'missing or invalid public SKILL.md'
        }
        $entry = Get-Item -LiteralPath (Join-Path $checkoutPath "$PublicDirectory/SKILL.md") -Force
        if ($entry.PSIsContainer -or $entry.Length -eq 0 -or
            ($entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'missing public SKILL.md'
        }
    }
    $completed = $true
    $result = [System.IO.Path]::GetFullPath($checkoutPath)
}
finally {
    try {
        if (-not $completed -and $null -ne $checkoutRoot -and (Test-Path -LiteralPath $checkoutRoot)) {
            Remove-Item -LiteralPath $checkoutRoot -Recurse -Force -ErrorAction SilentlyContinue
        }

        foreach ($name in $gitEnvironmentNames) {
            [System.Environment]::SetEnvironmentVariable(
                $name,
                $savedGitEnvironment[$name],
                [System.EnvironmentVariableTarget]::Process
            )
        }
    }
    finally {
        if ($consoleOutputEncodingChanged) {
            [Console]::OutputEncoding = $savedConsoleOutputEncoding
        }
    }
}

$result
