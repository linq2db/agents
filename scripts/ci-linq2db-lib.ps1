#!/usr/bin/env pwsh
<#
Extract the CI-built linq2db.dll of a `build` run without downloading the whole `nugets` artifact.

Why this script exists
----------------------
A probe that compares a PR with master on CI binaries (evidence-discipline.md -> "The same recipe can run the
queries on a real server") needs one DLL. `gh run download -n nugets` fetches the whole artifact, about 1 GB, to
get it. GitHub serves an artifact as one zip from storage that supports HTTP range requests, so this reads the zip
directory and then only the package that is asked for (about 20 MB).

Usage (via the PowerShell tool, from the linq2db checkout):

    .claude/scripts/ci-linq2db-lib.ps1 -RunId 51086243558 -OutDir .build/.agents/pr6647/merged-lib
    .claude/scripts/ci-linq2db-lib.ps1 -RunId 51086243558 -OutDir <dir> -Tfm netstandard2.0

-RunId is the `build` workflow run: of the PR (`gh pr checks <n>`, the "Build and pack" link), or of the master push.
-OutDir is created when missing. Files of the same name in it are overwritten.
-Package is the package id (default linq2db). An id that is built in several versions needs the major version too:
-Package linq2db.EntityFrameworkCore.10. Every DLL of its lib/<Tfm> folder is extracted, plus the .nuspec.
-WaitMinutes waits up to that long for the package of a run that is still queued or running, and checks once a minute. It
stops early when the run ends without the artifact. Start it with `run_in_background`. Default 0: no wait.
Every request is tried up to three times, so one dropped connection doesn't end a long wait. (#6581: a TLS handshake timeout did)

Output is a single JSON document: { runId, package, files[], productVersion, commit, parents[], bytesRead }.
`commit` is what CI built. For a PR run it is GitHub's merge of the head into the base, so check that `parents`
holds the PR head you mean. Exit codes: 0 = extracted, non-zero = nothing usable was written.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)][long]$RunId,
    [Parameter(Mandatory)][string]$OutDir,
    [string]$Tfm      = 'net10.0',
    [string]$Package  = 'linq2db',
    [string]$Artifact = 'nugets',
    [string]$Repo     = 'linq2db/linq2db',
    [int]$WaitMinutes = 0
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/_shared.ps1"

if (-not ('Linq2DbCi.HttpRangeStream' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Threading;
using System.Threading.Tasks;

namespace Linq2DbCi
{
    // Read-only, seekable view of a remote file. Keeps one block, enough for the mostly sequential reads of ZipArchive.
    public sealed class HttpRangeStream : Stream
    {
        const int BlockSize = 4 << 20;

        readonly HttpClient _http;
        readonly string     _url;
        readonly long       _length;
        byte[] _block      = Array.Empty<byte>();
        long   _blockStart = -1;
        long   _position;

        public long BytesRead { get; private set; }

        public HttpRangeStream(HttpClient http, string url)
        {
            _http = http;
            _url  = url;

            using var response = Get(0, 0);
            _length = response.Content.Headers.ContentRange.Length.Value;
        }

        HttpResponseMessage Get(long from, long to)
        {
            for (var attempt = 1; ; attempt++)
            {
                using var request = new HttpRequestMessage(HttpMethod.Get, _url);
                request.Headers.Range = new RangeHeaderValue(from, to);

                HttpResponseMessage response;
                try
                {
                    response = _http.Send(request);
                }
                catch (Exception e) when (attempt < 3 && e is (HttpRequestException or TaskCanceledException))
                {
                    Thread.Sleep(2000 * attempt);
                    continue;
                }

                if (response.StatusCode == HttpStatusCode.PartialContent)
                    return response;

                var status = (int)response.StatusCode;
                response.Dispose();
                if (attempt >= 3 || status < 500)
                    throw new IOException("range request answered HTTP " + status + " instead of 206");

                Thread.Sleep(2000 * attempt);
            }
        }

        public override int Read(byte[] buffer, int offset, int count)
        {
            if (_position >= _length || count == 0)
                return 0;

            var start = _position / BlockSize * BlockSize;
            if (start != _blockStart)
            {
                using var response = Get(start, Math.Min(start + BlockSize, _length) - 1);
                using var content  = new MemoryStream();
                response.Content.ReadAsStream().CopyTo(content);
                _block      = content.ToArray();
                _blockStart = start;
                BytesRead  += _block.Length;
            }

            var inBlock = (int)(_position - _blockStart);
            var read    = Math.Min(count, _block.Length - inBlock);
            if (read <= 0)
                throw new EndOfStreamException("the server returned a short range");

            Array.Copy(_block, inBlock, buffer, offset, read);
            _position += read;
            return read;
        }

        public override long Seek(long offset, SeekOrigin origin) =>
            _position = origin == SeekOrigin.Begin ? offset : origin == SeekOrigin.Current ? _position + offset : _length + offset;

        public override bool CanRead  => true;
        public override bool CanSeek  => true;
        public override bool CanWrite => false;
        public override long Length   => _length;
        public override long Position { get => _position; set => _position = value; }

        public override void Flush() { }
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
    }
}
'@
}

$deadline = [DateTime]::UtcNow.AddMinutes($WaitMinutes)
while ($true) {
    # Read before the artifacts, so a run that ends in between is still listed with everything it published.
    $status  = if ($WaitMinutes -gt 0) { (Invoke-GhRead -Json @('api', "repos/$Repo/actions/runs/$RunId")).data.status }
    $isLast  = $WaitMinutes -le 0 -or $status -eq 'completed' -or [DateTime]::UtcNow -ge $deadline
    $listing = Invoke-GhRead -Json @('api', "repos/$Repo/actions/runs/$RunId/artifacts?per_page=100")
    if (-not $listing.ok -and $isLast) { Exit-WithError "ci-linq2db-lib: cannot list the artifacts of run ${RunId}: $($listing.error)" }

    $artifacts = @(if ($listing.ok) { $listing.data.artifacts })
    $found     = @($artifacts | Where-Object { $_.name -eq $Artifact }) | Sort-Object created_at | Select-Object -Last 1
    if ($found -or $isLast) { break }
    Start-Sleep -Seconds 60
}

if (-not $found -and $WaitMinutes -gt 0 -and $status -ne 'completed') {
    Exit-WithError "ci-linq2db-lib: run $RunId has no artifact '$Artifact' after $WaitMinutes minutes, its status is '$status'" -NextAction 'wait longer, or build it locally'
}
if (-not $found) {
    Exit-WithError "ci-linq2db-lib: run $RunId has no artifact '$Artifact'; it has: $(@($artifacts.name) -join ', ')" -NextAction 'pass the run id of the build workflow, not of a test run'
}
if ($found.expired) { Exit-WithError "ci-linq2db-lib: artifact '$Artifact' of run $RunId has expired" -NextAction 'take a newer run of the same commit, or build it locally' }

$handler = [System.Net.Http.HttpClientHandler]::new()
$handler.AllowAutoRedirect = $false
$http    = [System.Net.Http.HttpClient]::new($handler)
$http.Timeout = [TimeSpan]::FromSeconds(100)
$remote  = $null

try {
    # The token goes to api.github.com only: the redirect target is a signed URL that must not get it.
    $token = gh auth token
    for ($attempt = 1; ; $attempt++) {
        $request = [System.Net.Http.HttpRequestMessage]::new('Get', "https://api.github.com/repos/$Repo/actions/artifacts/$($found.id)/zip")
        $request.Headers.Authorization = [System.Net.Http.Headers.AuthenticationHeaderValue]::new('Bearer', $token)
        $request.Headers.UserAgent.ParseAdd('ci-linq2db-lib')
        try { $redirect = $http.Send($request); break }
        catch {
            if ($attempt -ge 3) { throw }
            Start-Sleep -Seconds (2 * $attempt)
        }
    }
    if (-not $redirect.Headers.Location) { Exit-WithError "ci-linq2db-lib: no download URL for artifact $($found.id): HTTP $([int]$redirect.StatusCode)" }

    $remote = [Linq2DbCi.HttpRangeStream]::new($http, $redirect.Headers.Location.AbsoluteUri)
    $outer  = [System.IO.Compression.ZipArchive]::new($remote, [System.IO.Compression.ZipArchiveMode]::Read)

    $pattern  = '^' + [regex]::Escape($Package) + '\.\d[^/]*\.nupkg$'
    $matching = @($outer.Entries | Where-Object { $_.Name -match $pattern })
    if ($matching.Count -gt 1) {
        Exit-WithError "ci-linq2db-lib: '$Package' matches several packages: $($matching.Name -join ', ')" -NextAction "add the major version to the id, for example -Package $Package.10"
    }
    $entry = $matching | Select-Object -First 1
    if (-not $entry) { Exit-WithError "ci-linq2db-lib: no package '$Package' in artifact '$Artifact' of run $RunId" }

    $buffer = [System.IO.MemoryStream]::new()
    $source = $entry.Open()
    try { $source.CopyTo($buffer) } finally { $source.Dispose() }
    $nupkg = [System.IO.Compression.ZipArchive]::new($buffer, [System.IO.Compression.ZipArchiveMode]::Read)

    $dlls = @($nupkg.Entries | Where-Object { $_.FullName -like "lib/$Tfm/*.dll" -and $_.FullName.Split('/').Count -eq 3 })
    if (-not $dlls) {
        $tfms = @($nupkg.Entries.FullName | Where-Object { $_ -like 'lib/*/*.dll' } | ForEach-Object { $_.Split('/')[1] } | Sort-Object -Unique)
        Exit-WithError "ci-linq2db-lib: $($entry.Name) has no lib/$Tfm; it has: $($tfms -join ', ')"
    }
    $nuspec = $nupkg.Entries | Where-Object { $_.FullName -like '*.nuspec' } | Select-Object -First 1

    $out   = (New-Item -ItemType Directory -Force -Path $OutDir).FullName
    $files = foreach ($e in @($dlls) + $nuspec) {
        $target = Join-Path $out $e.Name
        [System.IO.Compression.ZipFileExtensions]::ExtractToFile($e, $target, $true)
        $target
    }

    $commit  = [regex]::Match((Get-Content (Join-Path $out $nuspec.Name) -Raw), 'commit="([0-9a-f]{40})"').Groups[1].Value
    $parents = @(if ($commit) { gh api "repos/$Repo/commits/$commit" --jq '.parents[].sha' 2>$null })
    $main    = @($files | Where-Object { $_ -like '*.dll' })[0]

    [ordered]@{
        runId          = $RunId
        package        = $entry.Name
        files          = @($files)
        productVersion = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($main).ProductVersion
        commit         = $commit
        parents        = $parents
        bytesRead      = $remote.BytesRead
    } | ConvertTo-Json -Depth 4
}
finally {
    if ($remote) { $remote.Dispose() }
    $http.Dispose()
}
