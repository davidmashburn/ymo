# ymo planning

This dedicated `project-planning` worktree holds proposals. Start implementation from `main` and keep shipped behavior and compatibility evidence there. Never merge this orphan history into implementation.

## Plans

- [Adopting Mojo language features while preserving Yjs compatibility](plans/mojo-roadmap.md) covers value encoding, store changes and a separate synchronization provider.
- [Durable updates and peer synchronization](plans/persistence-and-sync.md) records the implemented SQLite and two-process prototype, verification results and open application decisions.

Use `plans/` for actionable proposals and `ideas/` for open questions when needed.
