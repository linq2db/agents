# Work plan: feature-fix-cli-informix-provider — the provider name `Informix` in query, execute, schema and mcp

**Tier:** M  ·  **Status:** draft  ·  **Approved-at:** —  ·  **Branch:** feature/fix-cli-informix-provider
**Schema:** `.claude/docs/work-plan.md`  ·  **Gates:** `.claude/docs/definition-of-done.md`

Found in review round 1 of #6810. Written after the edit, which is a mapping of one name.

## P1 Problem

- `dotnet linq2db query --provider Informix --provider-location <IBM.Data.Db2.dll>` stops with "doesn't contain IfxFactory type". Run on 2027-01-01 with `Net.IBM.Data.Db2` 10.0.0.400; the same command with `Informix.DB2` loads the client and goes on to connect.
- No other client can work: `IBM.Data.Informix.dll` is .NET Framework only (`InformixProviderAdapter.cs`, the note on the three providers), the tool runs on .NET 10 and later, and there the library resolves the name `Informix` to the DB2 client (`InformixProviderDetector.cs`, `#else` of `case ProviderName.Informix`).
- The error text, the note of `linq2db_info` and `SKILL.md` send the user to `IBM.Data.Informix.dll`.

## P2 Success criteria

- SC-1 `Informix` and `Informix.DB2` accept the same client file in every command that uses `ExternalProviderLoader`. → TO-1
- SC-2 Without `--provider-location`, `Informix` names `IBM.Data.Db2.dll` and where to get it. → TO-2
- SC-3 No text of the tool names `IBM.Data.Informix.dll`. → TO-3, TO-4

## P3 Constraints & anti-goals (M/L)

- The library's provider detection doesn't change.
- User-visible delta: `Informix` works with `IBM.Data.Db2.dll`; its two error messages are those of DB2.

## P4 Unknowns (M/L)

- U-1 Does any setup work today with the name `Informix`? — resolved-by scout: no real one. An assembly with an `IfxFactory` type passes the loader, but the library then creates the DB2 client, which isn't loaded. Only a copy of `IBM.Data.Db2.dll` in the tool's own folder, plus a second file with an `IfxFactory` type as the location, would get through.
- U-2 Does `scaffold` have the same fault? — resolved-by scout: no. `ScaffoldCommand.Execute.cs:336` maps the name to `Informix.DB2` and loads `IBM.Data.Db2.dll`.

## P5 Decisions (M/L; rejected alternatives mandatory at L)

### D-1 — The loader treats `Informix` like `Informix.DB2`

- **chosen:** add the name to `IsDB2Provider`, and delete the `IfxFactory` branches.
- **rejected:** rewriting the name to `Informix.DB2` before the connection is created — not needed, the library does it.
- **why this:** one list of names decides both the message and the factory.
- **failure mode of the choice:** a file with an `IfxFactory` type is now refused by the loader; before, the connection failed later (U-1).

## P6 Edit-points

- E-1 `Source/LinqToDB.CLI/CommandLine/Commands/QueryExecution/ExternalProviderLoader.cs` — D-1
- E-2 `Source/LinqToDB.CLI/CommandLine/Commands/Mcp/McpInfoTool.cs` — the note on Informix
- E-3 `Source/LinqToDB.CLI/SKILL.md` — the two places that name the client
- E-4 `Tests/LinqToDB.CLI/QueryCommandTests.cs` — the three names in the test for a wrong file, the message for a missing one
- E-5 `Tests/LinqToDB.CLI/McpInfoToolTests.cs` — the assertion on the old file name

## P7 Impact map (M/L)

- Callers of `LoadExternalProvider` — searched the name over `Source` and `Tests`: `ConnectionExecution.cs:29`, which `query`, `execute`, `schema` and `mcp` share, and a test with SQLite — covered by E-1
- Other places that compare the name — `ProviderDialectCatalog.cs:21` and `QueryValueFormatter.cs:49` match every name that starts with `Informix` — out-of-scope
- `IBM.Data.Informix` in the tool — searched `Source/LinqToDB.CLI`: the loader, `McpInfoTool.cs:52`, `SKILL.md:141,170` — covered by E-1, E-2, E-3
- `docs/source/documentation/cli/index.md` of #6810 says that the name `Informix` doesn't work with the package — deferred: the PR that merges second removes the sentence
- The help of `scaffold --provider-location` (`ScaffoldCommand.Options.cs:143`, `docs/source/documentation/cli-help.txt:71`) names `IBM.Data.DB2.Core.dll` for DB2 and Informix — deferred: #6810 corrects it

## P8 Test obligations (M/L)

- TO-1 `QueryRejectsDB2ProviderLocationWithoutDB2Factory` for `Informix`: a file without the client gives the `DB2Factory` message; the cases `DB2` and `Informix.DB2` are controls, green before and after — providers: n/a — proof: red→green
- TO-2 `QueryRejectsMissingProviderLocationForInformixProvider` expects `IBM.Data.Db2.dll` — providers: n/a — proof: red→green
- TO-3 `McpInfoReturnsStartupProfile`: the note on Informix names `IBM.Data.Db2.dll` and not `IBM.Data.Informix` — providers: n/a — proof: red→green
- TO-4 A search for `IBM.Data.Informix` over `Source/LinqToDB.CLI` has no hit — providers: n/a — proof: red→green

## P9 Verification gates

- G-01: pass (2027-01-01, `0ef01d174`). `dotnet test Tests/LinqToDB.CLI -c Testing`, net11.0, Windows: 561 passed, 0 failed, 154 skipped, run before the assertion of TO-3 was added; that test was then run alone. The old code with the old tests: 559 passed. `test-diff-sweep.ps1` at `0ef01d174`: every count is 0; `ci-layout-annotations.ps1` has no hit.
  - TO-1: `QueryRejectsDB2ProviderLocationWithoutDB2Factory`: green for the three names; on the old loader only the `Informix` case is red.
  - TO-2: `QueryRejectsMissingProviderLocationForInformixProvider`: green; red on the old loader.
  - TO-3: `McpInfoReturnsStartupProfile`: green; red with the old note.
  - TO-4: the search has no hit.
  - Real client, by hand (P10): `Net.IBM.Data.Db2` 10.0.0.400, no server: both names end with the client's connection error SQL30081N.
- G-02: n/a — no SQL is generated or changed.
- G-03: pass (2027-01-01, `0ef01d174`) — no public member added or changed: the loader is internal to the tool.
- G-04: n/a — no public surface changed.
- G-05: pass (2027-01-01, `0ef01d174`) — `dotnet build Tests/LinqToDB.CLI/Tests.LinqToDB.CLI.csproj -c Release -f net10.0`, which builds the tool too: 0 errors.
- G-06: pass (2027-01-01) — the diff was read in full, every line belongs to an edit-point. `style-sweep.ps1`: 0 findings.
- G-07: pass (2027-01-01) — nothing under `Tests/Tests.Playground` changed.
- G-09: pass (2027-01-01) — the critic round (P12) read the diff against the code as well as the plan: no defect. Its one code change, the assertion of TO-3, came after it.
- G-10: pass (2027-01-01) — the description was written against `0ef01d174`.
## P10 Adjudicated (M/L)

- No test connects to a server: the CLI test job has no Informix and no IBM client. The run with the real client file (P1) is repeated by hand on the fixed tool.

## P11 Amendments (M/L)

## P12 Critic verdict (M/L)

- Round 1 (Sonnet, 2027-01-01): **weak**, no defect in the code. Three objections, all accepted: no test failed when the `linq2db_info` note was reverted (TO-3 added), TO-1 called its two controls red→green, P7 missed the `scaffold` help text. The wording of U-1 was made exact.
