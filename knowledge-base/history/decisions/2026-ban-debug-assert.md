---
area: GLOBAL
kind: decision
sources: [git]
confidence: high
last_verified: 2026-12-06
last_verified_sha: 50e1a763fdf3a4d90d0a3226c225a12e4ed32545
---

# Ban Debug.Assert in Source and document the ThreadStatic ban

## Context
Follow-up from the review of #6454.

## Decision
Commit `e66e836ab` (#6491) added the `Debug.Assert` overloads to the banned symbols (`Debug.WriteLine` stays allowed) and gave the `ThreadStaticAttribute` ban a stated reason and its one allowed use.

## Why
`Debug.Assert` is compiled out of Release builds, so an invariant it checks passes silently in production. `AsyncLocal` is not a substitute for `ThreadStatic` because it flows into tasks the code starts.

## Consequences
- An invariant check in `Source/` throws, or is dropped.
- The one allowed `ThreadStatic` use is a synchronous re-entrancy guard under a scoped pragma with a justification.

## Sources
- Commit `e66e836ab` -- Ban Debug.Assert in Source and explain the ThreadStatic ban (#6491) (MaceWindu, 2026-11-29)
- File anchor: `Source/BannedSymbols.txt`
