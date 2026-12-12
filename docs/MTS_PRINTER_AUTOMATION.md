# MTS printer automation — test-only runbook

## Deployment decision

The script can be imported into ConnectWise RMM as a PowerShell task without installing another RMM agent. It is also exposed in the Breeze system script library for an isolated lab. The two platforms must not execute the same provisioning job concurrently.

**No live endpoint has been changed.** Verify the authorized MTS test endpoint, assigned printer identity and vendor driver compatibility independently. The script deliberately refuses to infer printer identity from IP connectivity or overwrite conflicting existing queues. Do not deploy to a facility or company until the individual-device test passes.

## Three modes

- audit: reads machine-context printer queue, port, installed driver and spooler observations.
- plan (default): verifies the exact target hostname, inputs and approved destination; reports intended actions without downloading or changing configuration.
- apply: creates missing queue/port, registers an exact driver and verifies the resulting configuration. A physical print test remains a separate acceptance step. Partial changes are reported for review; no automatic removal or restart.

Run using 64-bit Windows PowerShell 5.1 and approved elevated context. To import into ConnectWise, paste the standalone .ps1 into a custom task and configure the parameters using the account's supported mechanism. For Breeze the same content reads BREEZE_PARAM_* variables; import from the system script library after the API restarts in the test environment.

Example plan on the test endpoint (replace the example hostname, queue, address and driver name with verified values):
```powershell
.\Provision-MtsPrinter.ps1 -Mode plan -ComputerName 'SNC-PCIT' -PrinterName 'Approved test queue' -PrinterIP '192.0.2.25' -DriverName 'Exact registered driver name'
```

For a missing driver, supply an approved HTTPS ZIP URL, expected SHA-256 and exact relative INF path. Only a Windows-supported signed INF driver package is accepted by Windows driver policy. The hash must come from a separately reviewed package record, not from the downloaded artifact itself. Never use URLs containing long-lived secrets; ensure URL parameters are handled as sensitive in the RMM console. Use a trusted distribution host and an archive with a verified file layout. No vendor package or hash is bundled.

```powershell
Get-FileHash -LiteralPath 'C:\Approved\driver.zip' -Algorithm SHA256
Get-PrinterDriver | Select-Object Name,Manufacturer
```

The download loop permits three attempts with a 600-second limit per transfer and tries to resume partial files within the same run. It validates the ZIP hash before extracting. An interrupted overall RMM job does not currently retain a cross-job cache. The task timeout should be at least 2400 seconds, subject to lab validation. TCP 9100 is intentionally the only supported transport here; IPP, shared queues, USB provisioning and verified dynamic identity remapping remain future work.

## Acceptance gates

1. Audit from the actual RMM execution context.
2. Verify approved printer serial/model, site, address and driver.
3. Run plan; confirm no configuration changed.
4. Run apply on the one test machine, inspect JSON and verify queue/port.
5. Print a non-sensitive test page with authorization.
6. Repeat apply; expect already_configured.
7. Test invalid hash, wrong target, interrupted transfer, port conflict and stopped spooler.
8. Record evidence and obtain approval before wider rollout.

The script is a source implementation, not a tested Windows release. No Zendesk or ConnectWise API credentials are embedded. See MTS_AGENT_UI.md for frontend requirements.
