# Plan: StackUseTests hop cases independent of thread stack size

- Tier: S (one test file, no shipped code)
- Branch: `infra/stabilize-stack-hop-tests`

### P1 Problem

`StackUseTests.TestSqlVisitorHops(2)` / `TestExpressionVisitorHops(2)` fail on random Linux .NET 11 legs with "But was: no exception thrown": 0 hits in 120 red runs back to 2026-09-06 before `c6f6bb0e53` (#6585), 17 after it.

Cause: `ParameterDependenceTests` (#6585) runs its walk on threads with a 64 MB stack. glibc keeps the stack of a finished thread and gives it to a new one when it is at most 4 times the size asked for. GitHub's Ubuntu image doubles the default stack to 16 MB (`configure-limits.sh`), so a thread-pool thread started at that moment gets 64 MB. Three threads then hold 108,049 SQL levels (53,809 with 16 MB stacks); the tree has 100,000.

The JIT is not the trigger: `linq2db.dll` is built with `DisableOptimizations` in the `Azure` configuration, so the SQL capacity is the same in every JIT mode. The expression walk goes through the optimized BCL visitor, where it does matter: 164,233 to 283,657 levels in three 16 MB threads, against a tree of 300,000.

Second mode, opposite sign: with the usual 8 MB stack `TestSqlVisitorHops(10)` always fails, 100,000 levels need 11.2 threads and the limit allows 11.

### P2 Success criteria

- SC-1 hops 0, 1, 2 throw with the exact nesting when a pool thread has a 64 MB stack, and when every thread has one.
- SC-2 every hop case passes on Linux with 8 MB and 16 MB stacks and on Windows.
- SC-3 a walk that ignores the limit still ends, so a broken guard gives a red test and not a hung run.

### P6 Edit-points

- E-1 `Tests/Linq/Exceptions/StackUseTests.cs` `TestSqlVisitor`, `TestExpressionVisitor`: the leaf restarts the walk, up to 10 walks, for the cases that must run out of hops.
- E-2 `Tests/Linq/Exceptions/StackUseTests.cs` `TestSqlVisitorHops`: success case 10 -> 30 hops, as #6582 did for the expression twin.

Rejected: a 10 times deeper tree (same margin, but builds 1M / 3M nodes per case); a smaller stack in `ParameterDependenceTests` (leaves the 5% expression margin and any later large-stack thread).

### P9 Verification gates

- G-1 red on master / green with the change, same container, after `ParameterDependenceTests` handed a 64 MB stack to a pool thread.
- G-2 Linux 8 / 16 / 64 MB default stacks, Windows net10.0 + net11.0.
- G-3 Release build of `Tests/Linq/Tests.csproj` (analyzers).

### Verification results (2026-12-26)

- G-1 One container, stacks 16/64/16 MB after `ParameterDependenceTests`: master's `TestExpressionVisitorHops(2)` red with "no exception thrown", the new cases green. Every stack 64 MB: master's hops 1 and 2 red in both tests, the new cases green.
- G-2 New cases green on Linux with 8, 16 and 64 MB default stacks and on Windows net10.0 + net11.0. Master's `TestSqlVisitorHops(10)` red in all three 8 MB runs.
- G-3 Release build with analyzers green (net10.0); net462 compiles.
- SC-3 With the hop limit lifted for `hops=2`, both tests fail with "no exception thrown" after 28 s (Windows).
- Cost without a big stack: none, the walk throws before it reaches the leaf (`TestExpressionVisitorHops(2)` 5.6 s old and new on 16 MB Linux stacks, 0.1 s on Windows). With one 64 MB stack 27 to 31 s on a loaded machine.
- Not reproduced locally: a red SQL `hops=2` case with only one 64 MB stack; it follows from the measured capacity (108,049 levels against a tree of 100,000).
