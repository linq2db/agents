#!/usr/bin/env pwsh
#requires -Version 7
<#
.SYNOPSIS
    Measured startup context of a Claude Code session: in this repo, and in an empty folder.

.DESCRIPTION
    Sends one short prompt with `claude -p` in each folder, at the same time, and reads the first
    request's input tokens (uncached + cache write + cache read). The difference is what the repo adds:
    CLAUDE.md and its imports, the memory index, skills, agents and MCP servers. The empty-folder number
    is what the account adds everywhere. Hooks are off, so no hook text is counted. Each run is a paid
    request, normally well under a minute. Used by /audit-agents (check 2g) and the opt-in /chores row.

.PARAMETER Settings
    Extra settings JSON for both runs, to see the effect of a change before making it, e.g.
    '{"disableClaudeAiConnectors":true}'.

.PARAMETER Model
    Model to run. Defaults to the configured one; token counts and listing sizes differ between models.

.OUTPUTS
    One JSON object: { repo: {...}, empty: {...}, repoAdds }, each run with
    { model, tokens, tools, mcpServers, skills, agents, costUsd }.
#>
[CmdletBinding()]
param(
	[string]$Settings = '{}',
	[string]$Model
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/_shared.ps1"
$global:ScriptBaseName = 'startup-tokens'

$merged = $Settings | ConvertFrom-Json -AsHashtable
$merged['disableAllHooks'] = $true
$cliArgs = @('-p', 'Reply with OK', '--output-format', 'stream-json', '--verbose', '--no-session-persistence', '--settings', ($merged | ConvertTo-Json -Compress -Depth 10))
if ($Model) { $cliArgs += @('--model', $Model) }

# A nested call must start like a fresh terminal session, not like a child of this one.
Get-ChildItem Env: | Where-Object Name -match '^(CLAUDECODE|AI_AGENT|CLAUDE_EFFORT|CLAUDE_PID|CLAUDE_CODE_(CHILD_|SESSION_|MESSAGING_|ENTRYPOINT|EXECPATH|STARTER_).*)$' |
	ForEach-Object { Remove-Item "Env:$($_.Name)" }

$empty = Join-Path ([System.IO.Path]::GetTempPath()) "claude-startup-$PID"
New-Item -ItemType Directory -Path $empty | Out-Null

try {
	$jobs = foreach ($dir in (Resolve-Path "$PSScriptRoot/../..").Path, $empty) {
		Start-ThreadJob -ArgumentList $dir, $cliArgs {
			param($dir, $cliArgs)
			Set-Location -LiteralPath $dir
			$events = $null | & claude @cliArgs 2>&1 | ForEach-Object { try { "$_" | ConvertFrom-Json } catch { } }
			$init   = $events | Where-Object { $_.type -eq 'system' -and $_.subtype -eq 'init' } | Select-Object -First 1
			$first  = $events | Where-Object type -eq 'assistant' | Select-Object -First 1
			$result = $events | Where-Object type -eq 'result' | Select-Object -Last 1
			if (-not $init -or -not $first -or $result.is_error) { throw "claude -p failed in ${dir}: $($result.result)" }
			$u = $first.message.usage
			[ordered]@{
				model      = $first.message.model
				tokens     = $u.input_tokens + $u.cache_creation_input_tokens + $u.cache_read_input_tokens
				tools      = @($init.tools).Count
				mcpServers = @($init.mcp_servers | ForEach-Object { "$($_.name) ($($_.status))" })
				skills     = @($init.skills)
				agents     = @($init.agents).Count
				costUsd    = [math]::Round($result.total_cost_usd, 3)
			}
		}
	}
	# Per job: Receive-Job on both returns results in completion order, which swaps the two folders.
	$repo, $none = $jobs | ForEach-Object { Receive-Job $_ -Wait -AutoRemoveJob }
}
finally {
	Remove-Item -LiteralPath $empty -Recurse -Force
}

Write-JsonOutput ([ordered]@{ repo = $repo; empty = $none; repoAdds = $repo.tokens - $none.tokens })
