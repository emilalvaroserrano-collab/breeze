import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { MTS_PRINTER_SCRIPT } from './mtsPrinterScript';

describe('MTS printer provisioning definition', () => {
  it('ships the identical standalone ConnectWise script', () => {
    const standalone = readFileSync(new URL('../../../../integrations/mts/automation/Provision-MtsPrinter.ps1', import.meta.url), 'utf8');
    expect(MTS_PRINTER_SCRIPT.content).toBe(standalone);
  });
  it('defaults to plan, pins artifacts and requires explicit apply target', () => {
    const def = MTS_PRINTER_SCRIPT;
    expect(def.parameters?.find((p) => p.name === 'mode')?.defaultValue).toBe('plan');
    expect(def.content).toContain("$ComputerName -ine $env:COMPUTERNAME");
    expect(def.content).toContain('Get-FileHash -LiteralPath $zip -Algorithm SHA256');
    expect(def.content).toContain('Existing printer differs from approved configuration');
    expect(def.content).not.toMatch(/Remove-Printer\b|Set-Printer\b|Restart-Service\b|--insecure/);
    expect(def.content).toContain('functionalPrintVerified = $false');
  });
});
