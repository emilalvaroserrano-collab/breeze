# MTS Agent desktop UI prototype

This branch adapts the existing Breeze Assist helper, not the Go agent or RMM backend. It is an English-first, Windows 11-inspired prototype. No new dependencies or privileged interfaces were added.

## Scope

- Compact 580 × 700 default main window, resizable using upstream limits.
- MTS Agent fallback title in the main shell; validated tenant branding takes precedence.
- Device overview, session-readiness label, Start diagnostics, observed results and activity.
- Real read-only local snapshot via the existing `get_this_computer` Tauri command; no arbitrary shell or new privilege.
- Existing device details, capability-gated assistant/requests/files tabs, consent windows, tray, authentication and policy controls remain intact.
- Storage warning below 10% free is a prototype threshold, not a company policy. An observed IP does not prove network connectivity. No fabricated organization/facility mapping.

## Build and test

From repository root, using the Node and pnpm versions pinned in package.json:

```sh
corepack enable
pnpm install --frozen-lockfile
pnpm --filter breeze-helper typecheck
pnpm --filter breeze-helper test
pnpm --filter breeze-helper build
pnpm --filter breeze-helper tauri build
```

Tauri packaging requires the supported Rust toolchain and platform prerequisites; use a Windows development machine for a Windows installer. Existing signed release/installer requirements remain unchanged. The helper requires a compatible Breeze agent and backend for the normal connection-gated app. Do not install alongside production RMM tooling without authorization and compatibility testing.

## Deferred

ConnectWise remains the preferred production execution platform until a capability-gap assessment establishes otherwise. No new ConnectWise integration, printer installer, OpenCode runtime, Zendesk reporting, site identity mapping or privileged self-healing is implemented by this UI change. Use approved test endpoints only. The diagnostics panel currently reports the local snapshot; it does not certify overall health.

## Attribution

Retain Breeze copyright notices, AGPL-3.0 license and corresponding-source obligations. Commercial extensions under `ee/` retain their separate license. The prototype is not a claim of ownership of upstream Breeze code.
