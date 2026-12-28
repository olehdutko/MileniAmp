# MileniAmp project instructions

Start every new improvement on a new branch. Keep main for reviewed merges and releases.

Work in the order defined by Docs/SDD.md (Spec-Driven Development).
Before a change, read the relevant requirements, task and acceptance criteria.
Use Swift 6, AppKit, AVFAudio and Accelerate; prefer small, native solutions.
Do not add unapproved dependencies or protected third-party artwork.
Use an original UI design. Import only allowed user-provided themes.
Do not use a web frontend, Electron, Qt, private APIs, downloads of music,
or Winamp proprietary resources. No network access/telemetry in MVP.
Do not implement deferred features until the MVP is verified.

For each task:
1. Identify the requirement IDs and expected verification.
2. Write or update deterministic tests where appropriate.
3. Implement the smallest coherent change.
4. Run the available build and test commands.
5. Record actual results and blockers in Docs/IMPLEMENTATION_STATUS.md.
6. Mark DONE only after successful verification; otherwise VERIFY_REQUIRED or BLOCKED.
7. Continue to the next unblocked task without repeated confirmation.
Stop only for a real dependency, permission, destructive action or unavailable
test environment. Never claim that unrun tests passed.
Keep implementation aligned to the current specification; document proposed
scope/dependency changes as ADRs instead of silently changing requirements.

After app changes, gracefully quit any running previous MileniAmp build, launch the updated local Release build, and verify that it stays running.
