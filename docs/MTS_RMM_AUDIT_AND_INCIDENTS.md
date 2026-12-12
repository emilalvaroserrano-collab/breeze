# MTS RMM-first diagnostic and Zendesk adapter runbook

## Lab status
Source implementation only. No production deployment, automatic incident submission, or physical printer test has occurred.

## Windows configuration audit
Use `integrations/mts/automation/Get-MtsWindowsAudit.ps1` as a standalone ConnectWise RMM custom PowerShell task, or import the matching **MTS - Windows Configuration Audit** from Breeze's system library in a segregated lab. The script accepts parameters directly or through BREEZE_PARAM_* environment variables. Do not assume ConnectWise uses those environment variables: use its documented task parameters or an authorized fixed lab invocation.

Example on the approved test endpoint, after independently confirming the hostname and printer assignment:

```powershell
.\Get-MtsWindowsAudit.ps1 -ComputerName 'SNC-PCIT' -MinFreePercent '10' -RequiredServices 'Spooler'
```

Optional printer profile: ExpectedPrinterName, ExpectedPrinterDriver and ExpectedPrinterIP must all be supplied together. Only direct-IP RAW TCP 9100 queue configuration is checked. The audit does not discover new addresses or claim physical printing. RequiredServices is a comma-separated subset of Spooler,W32Time,Dnscache,LanmanWorkstation,Winmgmt; choose only services required to be running by the approved profile. No services are required by default. Storage threshold defaults to 10% but should be set according to client policy.

The audit reports compact JSON with schema, target, timestamp and individual checks:
- pass: explicitly configured expectation matched;
- drift: explicitly configured expectation differed;
- observed: fact collected, not a health assertion;
- unknown: a requested observation could not be made.

Exit 0 / no_detected_drift is not a guarantee of system health. Exit 1 / review_required can mean missing evidence or configuration drift; consult JSON before interpreting the RMM task status. No raw Windows event messages, file content or credentials are collected. The event counts are capped at 50 per log, not totals.

Lab gates: wrong hostname rejection; invalid threshold; missing required service; offline adapter observations; no matching events; stopped spooler; missing and matching assigned queues; repeat execution; confirm no local configuration changes. Test under Windows PowerShell 5.1 and the actual RMM execution account. Do not target an organization or facility before individual-device acceptance.

## Zendesk
The existing server-side ZendeskProvider now exposes createMtsIncident and appendMtsIncidentNote. These are typed adapter methods, not a deployed incident worker or public endpoint. Credentials remain in the existing PSA connection configuration. Require a trusted, tenant-scoped, operator-approved Zendesk organization/requester/group mapping and sanitized diagnostic summary before calling. Create sends a private comment, explicit organization and group, stable external_id, and Idempotency-Key. Zendesk keys expire after two hours; do not treat this as permanent deduplication. Persist the incident ID, original request payload, creation-attempt timestamp and returned ticket ID before scheduling retries. An ambiguous create after the window requires reconciliation before any new POST. A duplicate or mismatched identity requires human review. Notes first read the ticket and verify organization and external_id, then use safe_update and updated_stamp. Do not retry an ambiguous note without reconciling its outcome. No automatic solving or reopening is implemented.

References:
- https://developer.zendesk.com/api-reference/ticketing/introduction/
- https://developer.zendesk.com/documentation/ticketing/managing-tickets/creating-and-updating-tickets/

ConnectWise PSA is distinct from ConnectWise RMM; the existing PSA adapter must not be used as an RMM task execution API. Actual RMM API access and account licensing still require validation. Existing ConnectWise RMM remains the recommended production executor, with Breeze restricted to the approved test environment.
