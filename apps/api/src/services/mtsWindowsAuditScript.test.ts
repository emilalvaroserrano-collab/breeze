import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { scriptParameterDefinitionsSchema } from '@breeze/shared';
import { MTS_WINDOWS_AUDIT_SCRIPT as def } from './mtsWindowsAuditScript';

describe('MTS Windows audit definition', () => {
  it('matches the standalone RMM script byte for byte', () => {
    expect(def.content).toBe(readFileSync(new URL('../../../../integrations/mts/automation/Get-MtsWindowsAudit.ps1', import.meta.url), 'utf8'));
    expect(scriptParameterDefinitionsSchema.safeParse(def.parameters).success).toBe(true);
  });
  it('requires a target and does not invoke privileged mutations or collect event messages', () => {
    expect(def.parameters?.find((p) => p.name === 'computer_name')?.required).toBe(true);
    expect(def.content).toContain('$ComputerName -ine $env:COMPUTERNAME');
    expect(def.content).toContain('changesMade = $false');
    expect(def.content).toContain('functionalPrintVerified = $false');
    expect(def.content).not.toMatch(/\b(?:Start-Service|Stop-Service|Restart-Service|Set-ItemProperty|Add-Printer|Remove-Printer|Invoke-Expression|Invoke-WebRequest|Restart-Computer)\b/);
    expect(def.content).not.toContain('$_.Message');
    expect(def.content).toContain("$_ .state".replace(' ', ''));
  });
});
