# ymo planning

This dedicated `project-planning` worktree holds proposals. Start implementation from `main` and keep shipped behavior and compatibility evidence there. Never merge this orphan history into implementation.

## Plans

- [Adopting Mojo language features while preserving Yjs compatibility](plans/mojo-roadmap.md) covers value encoding, store changes and a separate synchronization provider.
- [Durable updates and peer synchronization](plans/persistence-and-sync.md) tests SQLite recovery and two replicas under simulated transport failures.

Use `plans/` for actionable proposals and `ideas/` for open questions when needed.
