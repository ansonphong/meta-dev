#!/usr/bin/env bash
# Resolve one API key for claude-headless-exec and codex-doctor.
# Order: process environment, Windows User, Windows Process.
# The value is written to stdout only. It is never logged and never placed
# on the PowerShell command line. PowerShell stderr is discarded.
# A single trailing CR from Windows is stripped.

resolve_auth_key() {
    local name="$1"
    local value ps_out
    if [[ ! "$name" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
        return 1
    fi
    value="${!name-}"
    if [[ -n "$value" ]]; then
        printf '%s' "$value"
        return 0
    fi
    if ! command -v powershell.exe >/dev/null 2>&1; then
        return 1
    fi
    # The command line carries the variable name only.
    ps_out="$(powershell.exe -NoProfile -NonInteractive -Command "
        \$n = '${name}'
        \$v = [Environment]::GetEnvironmentVariable(\$n, 'User')
        if ([string]::IsNullOrEmpty(\$v)) { \$v = [Environment]::GetEnvironmentVariable(\$n, 'Process') }
        if (-not [string]::IsNullOrEmpty(\$v)) { [Console]::Out.Write(\$v) }
    " 2>/dev/null || true)"
    ps_out="${ps_out%$'\r'}"
    if [[ -n "$ps_out" ]]; then
        printf '%s' "$ps_out"
        return 0
    fi
    return 1
}
