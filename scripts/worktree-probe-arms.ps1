#!/usr/bin/env pwsh
<#
Run one test filter in a worktree against several versions of Source/, and report each arm.

Why this exists
---------------
A review or fix proves a regression by running the same probe on the head and on a control
(master, the reviewed head, or a mutated tree). Hand-written, that is a throwaway script per
round: check out a ref's Source/, run, copy the logs, restore. It went wrong in two ways on
#6197: a text round trip dropped a file's UTF-8 BOM, and a forgotten restore would leave the
tree on the control. This script keeps the file bytes and always restores through git.

Usage
-----
    worktree-probe-arms.ps1 -Worktree <abs> -Filter '<filter>' -Provider 'SQLite.MS,DuckDB'
        -Arms 'head,83a7117d4' [-Mutate '<file>|||<old>|||<new>'] [-MutateFile <abs.json>] [-ProbeLog <abs>] [-OutDir <abs>]
        [-ExpectHead <sha>]

  Quote the comma lists: called with & from PowerShell, a bare one binds as an array and the [string] parameter rejects it.

  -Worktree   required; absolute worktree root. Source/ must be clean, unless -Arms has `worktree`.
  -Filter     required; passed to worktree-test.ps1. Include the CreateData.CreateDatabase term.
  -Provider   required; comma list of base names. A base provider's run includes its `.LinqService` cases;
              never pass a `.LinqService` name (worktree-test.ps1 refuses it).
  -Arms       comma list, default `head`. `head` is the current tree; anything else is a ref
              whose Source/ is checked out for that arm. Only Source/ is swapped: a ref older than
              a master merge whose tests are in the tree fails to compile (CS1061 on master-only
              members). Use the first merge commit after it that still carries the code under test.
              Head without one commit X: on a local branch, `git revert --no-commit X`, then
              `git checkout HEAD -- Tests` before committing, and pass that commit as the arm. A plain revert also
              reverts X's test edits, so the probed test can leave the filter (#6647: the arm ran 0 tests).
              `worktree` is the uncommitted fix: with it in the list, modified files under Source/ are copied to
              <OutDir>/worktree-source, `head` and the refs run without them, and they are written back at the end
              (unstaged). Red on head, green on the fix, in one run: `-Arms head,worktree`. New Source/ files, staged or
              not, are part of the fix: the other arms run without them. Deleted or renamed Source/ files are refused with it:
              commit first. Mutations then run on top of the fix: each mutant arm is the fix plus its one mutation, and
              the mutated file goes back to the fix's copy afterwards, not to HEAD (#6584: loose commit objects stood in for it).
              Uncommitted changes under Tests/ only are not a `worktree` arm, and the script refuses it: use `head`, which
              runs them as they are. (#6695: found out only after the job's turn in the build queue.)
  -Mutate     optional; one more arm, `mutant`, on the current tree with the literal text replaced
              in <file> (relative to the worktree). <old> must occur exactly once.
  -MutateFile optional; a JSON array of named mutations, one arm each, run after -Arms (and -Mutate):
                [ { "name": "drop-Greater", "file": "Source/…/X.cs", "old": "…", "new": "…" }, … ]
              The control set a plan's G-01 records, one mutation per clause, in one run (#6597: seven
              mutations hand-looped). Every `old` is checked to occur exactly once before any arm runs.
              `old` / `new` match the worktree's line endings: for a file with `eol=crlf`
              (`git ls-files --eol <file>`), spell line breaks `\r\n` in the JSON. (#6512)
              `old` / `new` use the file's own line endings: files under Source/ are CRLF, so a multi-line
              `old` written with "\n" matches nothing and the run is refused (#6615).
              To force an early `return`, use a condition that names no variable, e.g.
              `if (!string.IsNullOrEmpty("mutant")) return true;`. `if (query != null)` makes the compiler treat
              `query` as maybe-null below it, and the arm fails to build with CS8602 (#6615).
              To drop a statement, comment it out (`// x = default!;`): a self-assignment `x = x;` fails the
              arm with CS1717 (#6586).
              To disable one clause of a condition, AND it with `string.IsNullOrEmpty("mutant")`, which is always
              false. `!string.IsNullOrEmpty("mutant")` is always true and leaves the code unchanged, so the mutant
              survives and measures nothing (#6268: cost a queue round).
  -ProbeLog   optional; a file the tests write. Removed before each arm and copied to OutDir.
              Test cases run in parallel, so serialise the writes (a static lock around the append):
              an unguarded File.AppendAllText throws IOException and ends that case early (#5913).
              A test that only logs always passes, so its pass count proves nothing. Log the result and the expectation,
              and read `probe`:
                ### <provider> | <shape> | <result>
                ### <provider> | <shape>/EXPECTED | <expected result>
              Other lines (the SQL) are ignored. `probe.differs` names every `<provider> | <shape>` whose result is not
              its expectation, `probe.noResult` the ones that logged an expectation and no result. (#6677: "73 of 73
              passed" was reported first, and nine shapes did not match.)
  -ExpectTests optional; comma list of test METHOD names (no class, no arguments) every arm must run. A name the first arm
              did not run stops the run there, before the other arms build: the filter missed it, and no arm would say so.
              On a later arm it goes into that arm's `missingTests` (a mutant can crash the host) and `ok` is false. Name
              every test a conclusion rests on. (#6185: a filter with the wrong fixture skipped one test in all 13 arms,
              and it was reported as green.)
  -ExpectHead optional; the commit the worktree must be on, else the run stops before the first build. Pass it whenever the
              run is queued: `head` is whatever the worktree is on when the job starts, and another session can move it
              meanwhile. (#6677: a probe queued for hours built the author's fix instead of the reviewed head, and its
              green rows read as a refutation of a correct finding.)
  -OutDir     optional; default <Worktree>/.build/.agents/probe-arms.
  -OutFile    optional; write the result JSON there and print one compact line with `summary`. The way to keep the
              result: the JSON goes to [Console]::Out, so `*> file` and `| Tee-Object` capture nothing. (2026-12-20: two
              empty result files.)
  -Project / -Tfm / -Configuration   defaults Tests/Linq/Tests.csproj, none, Testing. `Testing` builds only
              $(LatestTargetFramework), so any other -Tfm matches nothing ("No test projects were found");
              pass -Tfm only with -Configuration Debug. (#6438: the old net10.0 default ran no test on any arm.)
              To measure time or memory pass -Configuration Release: `Testing` defines BUGCHECK, which renders
              every statement as debug text. (2026-12-18: 25 heap failures of a growth test were only that.)
              After a Release build of the same tree, -Configuration Release -Tfm net10.0 reuses its output. (#6695)
  -PackTo     optional; run nothing here, but write a folder of this name into the worktree root, with which the same run
              works on a machine that gets a copy of the worktree without its `.git`: the scripts, Source/ of every arm and the
              arguments. There, `pwsh -NoProfile -File <name>/worktree-probe-arms-packed.ps1`; what it leaves behind is in that
              script's header. Everything is checked here first (refs, mutations, -ExpectHead). Source/ comes from the pack,
              Tests/ and the config files from the copy, so change neither before the copy is made. The folder is not ignored
              by git: delete it afterwards. -ProbeLog must then be relative to the worktree root; the tests read the
              full path from the environment variable PROBE_LOG. -OutDir and -OutFile are not used.
  -PackMap    set by worktree-probe-arms-packed.ps1 only.

Prints one JSON object: { ok, summary: [ … ], arms: [ { name, commit, headMoved, ok, buildFailed, tests, failed, succeeded,
skipped, total, failedTests, missingTests, failures, failedAt, runLog, probeLog, probe } ] }. `summary` compares every arm with the
first one: { name, commit, headMoved, ok, buildFailed, tests, probe, redBeyondFirst, greenButRedOnFirst }, so put the tree the
mutations change first (`head`). `probe` is { expected, matched, differs, noResult }, or null when the arm's -ProbeLog has no
`/EXPECTED` line. `commit` is the one the arm's Source/ came from (for `worktree` and the mutants, the one under the change); Tests/
always comes from the worktree. `headMoved` means the worktree changed commit during the run: that arm proves nothing, no further
arm is run, and the top-level `ok` is false.
`failedAt` lists the `<file>:<line>` test frames of the run log's stack traces, harness frames under Tests/Base left out: in a test with several assertion arms it names the
arm that went red, which the test name cannot. `ok` means every arm ran on its commit and no -ExpectTests name is missing; a failed
test is a result, not an error, because a control is expected to go red. `total` / `succeeded` / `failed` / `skipped` include the
CreateData.CreateDatabase cases the filter needs; `tests` ({ total, succeeded, failed, skipped }) leaves them
out and is the count to record (null when the run wrote no TRX). `failures` is worktree-test.ps1's: per failed test its
first message lines, so an arm's exception text needs no log parsing (#6197: three hand-parsed logs).
Read `buildFailed` first: an arm that did not build ran nothing, which reads like a survived mutant.
When the `head` arm does not build and there are mutations, the run stops there: they all change that tree.

Each arm builds, so allow several minutes per arm and run it in the background.

A run stopped mid-arm (a starved run killed by pid) restores nothing: Source/ stays on that arm. With a `worktree` arm,
copy <OutDir>/worktree-source/ back over the worktree and diff it against the fix you expect; without one,
`git checkout HEAD -- Source`.
#>
param(
	[Parameter(Mandatory)][string]$Worktree,
	[Parameter(Mandatory)][string]$Filter,
	[Parameter(Mandatory)][string]$Provider,
	[string]$Arms          = 'head',
	[string]$Mutate,
	[string]$MutateFile,
	[string]$ProbeLog,
	[string]$ExpectTests,
	[string]$ExpectHead,
	[string]$OutDir,
	[string]$OutFile,
	[string]$Project       = 'Tests/Linq/Tests.csproj',
	[string]$Tfm           = '',
	[string]$Configuration = 'Testing',
	[string]$PackTo,
	[string]$PackMap
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/_shared.ps1"

if (-not (Test-Path (Join-Path $Worktree '.git')))
{
	Exit-WithError "not a worktree root: $Worktree" -NextAction 'pass the absolute worktree root as -Worktree'
}

$startHead = git -C $Worktree rev-parse HEAD
if ($ExpectHead)
{
	$expected = git -C $Worktree rev-parse --verify --quiet "$ExpectHead^{commit}"
	if ($expected -ne $startHead)
	{
		Exit-WithError "$Worktree is on $startHead, not on -ExpectHead $ExpectHead" -NextAction 'find out who moved the worktree, then check the expected commit out again or probe the new one on purpose'
	}
}

# In a packed run git has only the commits made from the pack: the map has the local ref of each arm and the commit it stands for.
$packed       = if ($PackMap) { Get-Content -LiteralPath $PackMap -Raw | ConvertFrom-Json -AsHashtable }
$reportedHead = if ($packed) { $packed.head } else { $startHead }

if ($PackTo)
{
	if ($PackTo -notmatch '^[\w-][\w.-]*$')                     { Exit-WithError "-PackTo is a folder name, not a path: $PackTo" -NextAction 'pass a plain name; the folder is created in the worktree root' }
	if ($ProbeLog -and [IO.Path]::IsPathRooted($ProbeLog)) { Exit-WithError '-ProbeLog is a full path of this machine' -NextAction 'with -PackTo pass it relative to the worktree root, and let the tests read PROBE_LOG' }

	$pack = Join-Path $Worktree $PackTo
	if (Test-Path -LiteralPath $pack) { Exit-WithError "$pack exists" -NextAction 'pass another name, or delete the old pack' }
}

if (-not $OutDir) { $OutDir = Join-Path $Worktree '.build/.agents/probe-arms' }
if (-not $PackTo) { New-Item -ItemType Directory -Force $OutDir | Out-Null }

$armList = @($Arms.Split(',', [StringSplitOptions]::RemoveEmptyEntries) | ForEach-Object { $_.Trim() })

$dirty    = @(git -C $Worktree status --porcelain --untracked-files=all -- Source)
$fixFiles = @()
$newFiles = @()
$fixDir   = Join-Path $OutDir 'worktree-source'

if ($armList -contains 'worktree')
{
	if ($dirty.Count -eq 0)      { Exit-WithError "arm 'worktree' needs uncommitted changes under Source/" -NextAction 'for a change under Tests/ only, pass -Arms head: it runs the tree as it is, uncommitted test edits included' }

	$other = @($dirty | Where-Object { $_ -notmatch '^( M|M |MM|\?\?|A |AM) ' })
	if ($other.Count -gt 0) { Exit-WithError "arm 'worktree' handles modified and new files only: $($other -join '; ')" -NextAction 'commit the deleted / renamed Source/ files first' }

	$newFiles = @(git -C $Worktree diff --name-only --diff-filter=A HEAD -- Source) + @(git -C $Worktree ls-files --others --exclude-standard -- Source)
	$fixFiles = @(git -C $Worktree diff --name-only --diff-filter=M HEAD -- Source) + $newFiles
}
elseif ($dirty.Count -gt 0)
{
	Exit-WithError "Source/ has uncommitted changes: restoring an arm would discard them" -NextAction 'commit or stash the Source/ changes first, or add the `worktree` arm'
}

# Writes the saved fix back. WriteAllBytes gives the files a new mtime, so the next build sees them.
function Restore-Fix
{
	foreach ($file in $fixFiles)
	{
		$target = Join-Path $Worktree $file
		New-Item -ItemType Directory -Force (Split-Path -Parent $target) | Out-Null
		[IO.File]::WriteAllBytes($target, [IO.File]::ReadAllBytes((Join-Path $fixDir $file)))
	}
}

# Source/ as in HEAD. git leaves the fix's new files in place once they are untracked, so they are removed here; their copies
# are in $fixDir.
function Reset-Source
{
	git -C $Worktree restore --source=HEAD --staged --worktree -- Source
	foreach ($file in $newFiles) { Remove-Item -LiteralPath (Join-Path $Worktree $file) -Force -ErrorAction Ignore }
}

# Compares each logged result with its `/EXPECTED` line; the format is in the header, -ProbeLog.
function Get-ProbeComparison([string] $path)
{
	$logged = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[string]]]::new([System.StringComparer]::Ordinal)
	foreach ($line in [System.IO.File]::ReadLines($path))
	{
		if ($line -notmatch '^### (.+?) \| (.+?) \| (.*)$') { continue }
		$key = "$($Matches[1]) | $($Matches[2])"
		if (-not $logged.ContainsKey($key)) { $logged[$key] = [System.Collections.Generic.List[string]]::new() }
		$logged[$key].Add($Matches[3].TrimEnd())
	}

	$suffix   = '/EXPECTED'
	$expected = @($logged.Keys | Where-Object { $_.EndsWith($suffix, [System.StringComparison]::Ordinal) } | Sort-Object)
	if ($expected.Count -eq 0) { return $null }

	$differs  = [System.Collections.Generic.List[string]]::new()
	$noResult = [System.Collections.Generic.List[string]]::new()
	foreach ($expectedKey in $expected)
	{
		$key = $expectedKey.Substring(0, $expectedKey.Length - $suffix.Length)
		if (-not $logged.ContainsKey($key)) { $noResult.Add($key); continue }
		# A shape logged more than once has to match every time.
		$values = @(@($logged[$key]) + @($logged[$expectedKey]) | Sort-Object -Unique -CaseSensitive)
		if ($values.Count -ne 1) { $differs.Add($key) }
	}

	return [ordered]@{
		expected = $expected.Count
		matched  = $expected.Count - $differs.Count - $noResult.Count
		differs  = $differs.ToArray()
		noResult = $noResult.ToArray()
	}
}

function Invoke-Arm([string] $name, [string] $commit = $reportedHead)
{
	if ($ProbeLog -and (Test-Path $ProbeLog)) { Remove-Item $ProbeLog }

	$safeName = $name -replace '[^\w.-]', '_'
	$runLog   = Join-Path $OutDir "$safeName-run.log"
	$expect   = if ($ExpectTests) { @('-ExpectTests', $ExpectTests) } else { @() }
	$output   = & pwsh -NoProfile -File "$PSScriptRoot/worktree-test.ps1" -RepoRoot $Worktree -Project $Project -Tfm $Tfm -Filter $Filter -Provider $Provider -Configuration $Configuration -LogPath $runLog @expect
	$result   = ($output -join "`n") | ConvertFrom-Json

	if ((Test-Path $runLog) -and (Select-String -Path $runLog -SimpleMatch 'No test projects were found' -Quiet))
	{
		Exit-WithError "arm '$name' ran no test project: -Tfm '$Tfm' is not built by -Configuration $Configuration" -NextAction 'omit -Tfm with -Configuration Testing (it builds only $(LatestTargetFramework)), or pass -Configuration Debug'
	}

	# An arm that did not build ran nothing, which `buildFailed` already says.
	$missing = @(if (-not $result.buildFailed) { $result.missingTests | Where-Object { $_ } })
	if ($missing.Count -gt 0 -and $results.Count -eq 0)
	{
		Exit-WithError "arm '$name' did not run: $($missing -join ', ')" -NextAction "fix -Filter or the names in -ExpectTests; the run log is $runLog"
	}

	$kept = $null
	if ($ProbeLog -and (Test-Path $ProbeLog))
	{
		$kept = Join-Path $OutDir "$safeName-probe.log"
		Copy-Item $ProbeLog $kept -Force
	}

	# `total` counts the CreateData.CreateDatabase cases the filter has to carry; recording it as the probe's result
	# overstates it (#6349 A-1: "8/8" for 6 probe cases). `tests` counts the rest, read from worktree-test.ps1's TRX.
	$tests   = $null
	$trxFile = Join-Path (Split-Path -Parent $runLog) ([System.IO.Path]::GetFileNameWithoutExtension($runLog) + '-trx/run.trx')
	if (Test-Path -LiteralPath $trxFile)
	{
		$trxNs   = @{ t = 'http://microsoft.com/schemas/VisualStudio/TeamTest/2010' }
		$trxXml  = [xml][System.IO.File]::ReadAllText($trxFile)
		$setupId = @{}
		foreach ($u in (Select-Xml -Xml $trxXml -XPath '//t:UnitTest' -Namespace $trxNs))
		{
			# The setup fixture's class is `a_CreateData` (sorted first), so match the suffix, not a dotted name.
			if ($u.Node.TestMethod.className -match 'CreateData$' -and $u.Node.TestMethod.name -eq 'CreateDatabase') { $setupId[$u.Node.id] = $true }
		}
		$probe = @(Select-Xml -Xml $trxXml -XPath '//t:UnitTestResult' -Namespace $trxNs | Where-Object { -not $setupId.ContainsKey($_.Node.testId) })
		$tests = [ordered]@{
			total     = $probe.Count
			succeeded = @($probe | Where-Object { $_.Node.outcome -eq 'Passed' }).Count
			failed    = @($probe | Where-Object { $_.Node.outcome -eq 'Failed' }).Count
			skipped   = @($probe | Where-Object { $_.Node.outcome -notin 'Passed', 'Failed' }).Count
		}
	}

	$failedAt = @()
	if ([int]$result.summary.failed -gt 0 -and (Test-Path $runLog))
	{
		$failedAt = @(
			Select-String -Path $runLog -Pattern '([\w.]+\.cs):(?:line )?(\d+)' -AllMatches |
				Where-Object { $_.Line -notmatch '[\\/]Tests[\\/]Base[\\/]' -and $_.Line -match '[\\/]Tests[\\/]' } |
				ForEach-Object { $_.Matches } |
				ForEach-Object { "$($_.Groups[1].Value):$($_.Groups[2].Value)" } |
				Sort-Object -Unique)
	}

	return [ordered]@{
		name        = $name
		commit      = $commit
		headMoved   = (git -C $Worktree rev-parse HEAD) -ne $startHead
		ok          = [bool]$result.ok
		buildFailed = [bool]$result.buildFailed
		tests       = $tests
		total       = $result.summary.total
		failed      = $result.summary.failed
		succeeded   = $result.summary.succeeded
		skipped     = $result.summary.skipped
		failedTests = @($result.failedTests)
		missingTests = $missing
		failures    = @($result.failures)
		failedAt    = $failedAt
		runLog      = $runLog
		probeLog    = $kept
		probe       = if ($kept) { Get-ProbeComparison $kept } else { $null }
	}
}

# Applies one literal mutation, runs it as an arm, restores the file through git.
function Invoke-MutantArm([string] $name, [string] $relative, [string] $old, [string] $new)
{
	$file = Join-Path $Worktree $relative
	$text = [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($file))

	$count = ([regex]::Matches($text, [regex]::Escape($old))).Count
	if ($count -ne 1) { Exit-WithError "mutation '$name': text occurs $count times in $relative" -NextAction 'pass text that occurs exactly once' }

	# GetString keeps the BOM as U+FEFF, so GetBytes writes it back.
	[IO.File]::WriteAllBytes($file, [Text.Encoding]::UTF8.GetBytes($text.Replace($old, $new)))

	try { return Invoke-Arm $name }
	finally
	{
		# a file of the uncommitted fix goes back to the fix, not to HEAD
		$fixCopy = Join-Path $fixDir $relative
		if ($fixFiles -contains $relative.Replace('\', '/') -and (Test-Path -LiteralPath $fixCopy)) { [IO.File]::WriteAllBytes($file, [IO.File]::ReadAllBytes($fixCopy)) }
		else { git -C $Worktree checkout -- $relative 2>&1 | Out-Null }
	}
}

$mutations = @()
if ($MutateFile)
{
	if (-not (Test-Path -LiteralPath $MutateFile)) { Exit-WithError "MutateFile not found: $MutateFile" -NextAction 'pass the absolute path of the mutation JSON' }

	$mutations = @(Get-Content -LiteralPath $MutateFile -Raw | ConvertFrom-Json)

	# Check every mutation before the first build, so a bad anchor does not surface an hour into the run.
	foreach ($m in $mutations)
	{
		if (-not $m.name -or -not $m.file -or $null -eq $m.old -or $null -eq $m.new) { Exit-WithError "MutateFile entry missing name/file/old/new: $($m | ConvertTo-Json -Compress)" -NextAction 'give every entry name, file, old and new' }

		$text  = [IO.File]::ReadAllText((Join-Path $Worktree $m.file))
		$count = ([regex]::Matches($text, [regex]::Escape($m.old))).Count
		if ($count -ne 1) { Exit-WithError "mutation '$($m.name)': text occurs $count times in $($m.file)" -NextAction 'anchor it on text that occurs exactly once, such as the whole line' }
	}
}

# Resolved once: a ref such as origin/master can move between two arms.
$armCommit = @{}
foreach ($arm in $armList | Where-Object { $_ -notin 'head', 'worktree' })
{
	$ref = if ($packed) { $packed.arms[$arm].ref } else { $arm }
	$armCommit[$arm] = git -C $Worktree rev-parse --verify --quiet "$ref^{commit}"
	if ($LASTEXITCODE -ne 0)
	{
		# origin/pr/<n> refs can vanish mid-session when another session's fetch prunes them (#6438).
		Exit-WithError "arm ref '$arm' does not resolve in $Worktree" -NextAction 'pass the commit SHA, or re-fetch it: git fetch origin refs/pull/<n>/head:refs/remotes/origin/pr/<n> --force'
	}
}

if ($PackTo)
{
	New-Item -ItemType Directory $pack | Out-Null

	# `git archive` converts line endings as a checkout does, so an arm's files are those a checkout here would write.
	$map = [ordered]@{ head = $startHead; arms = [ordered]@{} }
	git -C $Worktree archive --format=zip -o "$pack/source-head.zip" $startHead Source
	if ($LASTEXITCODE -ne 0) { Exit-WithError 'cannot pack Source/ of HEAD' -NextAction 'read the git error above' }
	foreach ($arm in @($armCommit.Keys))
	{
		$index = $map.arms.Count
		git -C $Worktree archive --format=zip -o "$pack/source-$index.zip" $armCommit[$arm] Source
		if ($LASTEXITCODE -ne 0) { Exit-WithError "cannot pack Source/ of $arm" -NextAction 'pass a ref that has a Source/ folder' }
		$map.arms[$arm] = [ordered]@{ ref = "refs/packed/$index"; commit = $armCommit[$arm]; source = "source-$index.zip" }
	}

	foreach ($file in $fixFiles)
	{
		$saved = Join-Path $pack "fix/$file"
		New-Item -ItemType Directory -Force (Split-Path -Parent $saved) | Out-Null
		[IO.File]::WriteAllBytes($saved, [IO.File]::ReadAllBytes((Join-Path $Worktree $file)))
	}

	foreach ($script in 'worktree-probe-arms-packed.ps1', 'worktree-probe-arms.ps1', 'worktree-test.ps1', '_shared.ps1') { Copy-Item "$PSScriptRoot/$script" $pack }
	if ($MutateFile) { Copy-Item -LiteralPath $MutateFile "$pack/mutations.json" }

	$arguments = [ordered]@{ Filter = $Filter; Provider = $Provider; Arms = $Arms; Project = $Project; Tfm = $Tfm; Configuration = $Configuration }
	if ($Mutate)      { $arguments.Mutate      = $Mutate }
	if ($ExpectTests) { $arguments.ExpectTests = $ExpectTests }
	if ($ProbeLog)    { $arguments.ProbeLog    = $ProbeLog }

	$utf8 = [Text.UTF8Encoding]::new($false)
	[IO.File]::WriteAllText("$pack/map.json",       ($map       | ConvertTo-Json -Depth 5), $utf8)
	[IO.File]::WriteAllText("$pack/arguments.json", ($arguments | ConvertTo-Json),          $utf8)

	Write-JsonOutput -InputObject ([ordered]@{ ok = $true; pack = $pack; run = "pwsh -NoProfile -File $PackTo/worktree-probe-arms-packed.ps1"; results = ".build/.agents/$PackTo"; map = $map; fixFiles = $fixFiles; mutations = @($mutations | ForEach-Object name) })
	exit 0
}

$results = [System.Collections.Generic.List[object]]::new()

foreach ($file in $fixFiles)
{
	$saved = Join-Path $fixDir $file
	New-Item -ItemType Directory -Force (Split-Path -Parent $saved) | Out-Null
	[IO.File]::WriteAllBytes($saved, [IO.File]::ReadAllBytes((Join-Path $Worktree $file)))
}

try
{
	if ($fixFiles.Count -gt 0) { Reset-Source }

	foreach ($arm in $armList)
	{
		if ($arm -eq 'worktree')
		{
			Restore-Fix
		}
		elseif ($arm -ne 'head')
		{
			git -C $Worktree checkout $armCommit[$arm] -- Source
			if ($LASTEXITCODE -ne 0) { Exit-WithError "cannot check out Source/ from $arm" -NextAction 'pass a ref the worktree can resolve' }

			# `checkout <ref> -- Source` leaves files the head added, and they do not build against the ref's Source/
			# (#5913: a PR-added AST node failed the master arm with CS0117). The restore below brings them back.
			foreach ($added in @(git -C $Worktree diff --name-only --diff-filter=A $armCommit[$arm] HEAD -- Source))
			{
				Remove-Item -LiteralPath (Join-Path $Worktree $added) -Force
			}
		}

		$commit = if (-not $armCommit[$arm]) { $reportedHead } elseif ($packed) { $packed.arms[$arm].commit } else { $armCommit[$arm] }
		try { $results.Add((Invoke-Arm $arm $commit)) }
		finally
		{
			if ($arm -ne 'head') { Reset-Source }
		}

		if ($results[$results.Count - 1].headMoved) { break }

		# Every mutation changes this tree, so none of them can build either (#6145: one bad line in a probe file failed all
		# eleven arms, one build after another).
		if ($arm -eq 'head' -and $results[$results.Count - 1].buildFailed -and ($Mutate -or $mutations.Count -gt 0))
		{
			Exit-WithError "arm 'head' does not build, so no mutation was run" -NextAction "fix the build first; see $($results[$results.Count - 1].runLog)"
		}
	}

	# the mutants run on top of the uncommitted fix
	if ($fixFiles.Count -gt 0 -and ($Mutate -or $mutations.Count -gt 0)) { Restore-Fix }

	if ($Mutate -and -not $results[$results.Count - 1].headMoved)
	{
		$parts = $Mutate -split '\|\|\|'
		if ($parts.Count -ne 3) { Exit-WithError 'Mutate must be <file>|||<old>|||<new>' -NextAction "pass -Mutate '<file>|||<old>|||<new>'" }

		$results.Add((Invoke-MutantArm 'mutant' $parts[0] $parts[1] $parts[2]))
	}

	foreach ($m in $mutations)
	{
		if ($results[$results.Count - 1].headMoved) { break }
		$results.Add((Invoke-MutantArm $m.name $m.file $m.old $m.new))
	}
}
finally
{
	if ($fixFiles.Count -gt 0) { Restore-Fix }

	$left = @(git -C $Worktree status --porcelain -- Source)
	if ($fixFiles.Count -eq 0 -and $left.Count -gt 0) { [Console]::Error.WriteLine("worktree-probe-arms: Source/ not clean after restore: $($left -join '; ')") }
}

$firstRed = @($results[0].failedTests | Where-Object { $_ })
$summary  = @(foreach ($arm in $results)
{
	$red = @($arm.failedTests | Where-Object { $_ })
	[ordered]@{
		name               = $arm.name
		commit             = $arm.commit
		headMoved          = $arm.headMoved
		ok                 = $arm.ok
		buildFailed        = $arm.buildFailed
		tests              = $arm.tests
		probe              = $arm.probe
		redBeyondFirst     = @($red | Where-Object { $_ -notin $firstRed })
		# An arm that did not build has no failed tests either, which is not the same as green.
		greenButRedOnFirst = @(if (-not $arm.buildFailed) { $firstRed | Where-Object { $_ -notin $red } })
	}
})

$ok = @($results | Where-Object { $_.missingTests.Count -gt 0 -or $_.headMoved }).Count -eq 0
Write-JsonOutput -InputObject ([ordered]@{ ok = $ok; summary = $summary; arms = $results.ToArray() }) -OutFile $OutFile -Summary ([ordered]@{ ok = $ok; arms = $summary })
if (-not $ok) { exit 1 }
