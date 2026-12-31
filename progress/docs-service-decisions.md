# Docs S05 service decisions

Reviewed on codex/craft-tables after 3c07f72. No service activation, credentials, new targets, network access or system permission prompts. See [storage decisions](docs-storage-compatibility.md) and [the implementation register](docs-implementation.md).

## Evidence and controls

The app and hosted tests are the only targets in project.yml. App/Veritas.entitlements has no entries. App/Info.plist declares microphone, speech, camera and photo access. It has no calendar, reminders or location prompt, external URL scheme or share extension. File sharing and document types support existing Files workflows. VeritasApp currently starts local MetricKit diagnostics and uses the existing task alerts. DocsCalendarView uses local tasks and Daily Notes. Existing links, explicit web opening, outbound sharing and optional user-selected Files backups remain separate.

These are source observations. They do not prove an extension can run in LiveContainer. Each gated item requires its own owner decision, a signed deployment trial in the actual installation environment, capability and privacy review and the negative cases below. Preserve all current offline routes during a trial. If it fails, remove only the new adapter, target and its registration. Test with no previous permission, denial, later revocation, cold launch, offline operation, cancellation and both Split panes.

| ID | Decision | First proof before enabling |
|---|---|---|
| 24 | Hold Reminders import. Local notifications remain independent. | Select one list, preview unsupported properties, test interrupted import and retry by source ID with zero duplicate tasks. Revoke and check that editing still works. |
| 32 | Hold external calendar sources. Keep local Calendar and no implicit Daily Notes. | Check selected calendars, midnight and DST boundaries, all-day and recurring events, cancellation and removal of cached titles after revocation. |
| 33 | Hold Event Notes behind 32 and storage identity. | Move one occurrence then delete the series. Preserve a recoverable local note without matching another event by title. |
| 53 | Preserve internal block and day navigation. | Test same-named targets, stale IDs, pane ownership and return. A copied local link does not imply public URL registration. |
| 54 | Hold interactive maps. Preserve ordinary user-opened web cards. | Confirm explicit location and network choices, offline address text, no unrequested location access and a useful denied state. |
| 146 | Hold incoming share. No app group or extension. | Test revocation, staging limits, interrupted handoff and repeat delivery. Require explicit destination and exact-once import with temporary cleanup. |
| 147 | Hold Safari clipping. | Review selected text and source URL, refuse unsafe content and remote asset fetching, then test offline cancellation and repeat delivery. |
| 150 | Hold public URL commands. | Require a route allowlist, stable owner and input validation. Reject unknown targets, cancel before any write and reject replayed requests. |

## Outside this release

148 and 149 cover widgets, Control Center, Shortcuts and Siri. 158–162 cover clients, accounts, Spaces, sync, roles, guests and simultaneous editing. 163–167 cover comments, publishing, web presentation, analytics, domains and administration. 168–172 cover AI conversation, edits, search, generation and model settings. 173–176 cover email capture, Readwise, public APIs, connected apps and external assistants. No services, credentials or data transfers are authorized by comparison evidence alone. A new request must name the capability, recipient, retention rules and fallback.

## Verification

Use KA-08, IT-01 and TK-18 with a fresh offline launch and each denial path. Check that normal Tasks, Calendar, Files, both handwriting modes and internal links work without the proposed capability. The portable registration check is a guard against accidental activation. Hardware and deployment verification remain open.
