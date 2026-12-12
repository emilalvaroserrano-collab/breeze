import { useState } from 'react';
import { useCapabilities } from '../shell/capabilities';
import { useShellNav } from '../shell/nav';
import { useRequestsStore } from '../requests/requestsStore';
import { invoke } from '@tauri-apps/api/core';
import { useChatStore } from '../stores/chatStore';
import type { ThisComputer } from '../computer/useThisComputer';
import './mts-diagnostics.css';

export type Finding = { label: string; detail: string; state: 'observed' | 'review' | 'unknown' };
type Report = { at: string; findings: Finding[] };
type ScanState = 'idle' | 'running' | 'complete' | 'error';

/** Observations only: interface addresses do not prove reachability, and
 * total memory is not a memory-health test. No elevated commands or writes. */
export function summarizeComputer(facts: ThisComputer): Finding[] {
  const network = Array.isArray(facts.ipAddresses)
    ? facts.ipAddresses.filter((ip) => typeof ip === 'string' && ip.trim()) : [];
  const volumes = Array.isArray(facts.storage)
    ? facts.storage.filter((v) => v && Number.isFinite(v.totalBytes) && v.totalBytes > 0
      && Number.isFinite(v.freeBytes) && v.freeBytes >= 0 && v.freeBytes <= v.totalBytes) : [];
  const low = volumes.filter((v) => v.freeBytes / v.totalBytes < 0.1);
  const memory = Number.isFinite(facts.memoryTotalBytes) && facts.memoryTotalBytes > 0
    ? (facts.memoryTotalBytes / (1024 ** 3)).toFixed(1) + ' GiB installed' : '';
  return [
    { label: 'Device identity', detail: facts.name || 'Not available', state: facts.name ? 'observed' : 'unknown' },
    { label: 'Operating system', detail: [facts.osName, facts.osVersion].filter(Boolean).join(' ') || 'Not available', state: facts.osName ? 'observed' : 'unknown' },
    { label: 'Network interfaces', detail: network.length ? network.join(', ') : 'No non-local addresses reported', state: network.length ? 'observed' : 'unknown' },
    { label: 'Fixed storage', detail: low.length ? low.map((v) => v.mount + ': ' + Math.floor(v.freeBytes / v.totalBytes * 100) + '% free').join(', ') + ' — below 10% threshold' : volumes.length ? volumes.length + ' volume(s), each at least 10% free' : 'No fixed-volume data', state: low.length ? 'review' : volumes.length ? 'observed' : 'unknown' },
    { label: 'Installed memory', detail: memory || 'Not available', state: memory ? 'observed' : 'unknown' },
  ];
}

export function MtsDiagnostics() {
  const connection = useChatStore((s) => s.connectionState);
  const caps = useCapabilities();
  const { go } = useShellNav();
  const [state, setState] = useState<ScanState>('idle');
  const [report, setReport] = useState<Report | null>(null);
  const native = typeof window !== 'undefined' && '__TAURI_INTERNALS__' in window;
  const connected = connection === 'connected';

  async function runDiagnostics() {
    if (!native || state === 'running') return;
    setState('running');
    setReport(null);
    try {
      const facts = await invoke<ThisComputer>('get_this_computer');
      if (!facts || typeof facts.name !== 'string') throw new Error('Invalid device snapshot');
      setReport({ at: new Date().toISOString(), findings: summarizeComputer(facts) });
      setState('complete');
    } catch {
      setState('error');
    }
  }

  function prepareSupportRequest() {
    if (!report || !connected || caps.requests !== 'on') return;
    const requests = useRequestsStore.getState();
    const observed = report.findings.map((f) => f.label + ': ' + f.detail + ' (' + f.state + ')').join('\n');
    const draft = 'MTS diagnostic snapshot (' + report.at + ')\n' + observed + '\nPlease investigate the reported issue. No remediation has been attempted.';
    const previous = requests.draft.text.trim();
    requests.setDraft({ text: previous ? previous + '\n\n' + draft : draft });
    requests.show({ kind: 'form' });
    go('requests');
  }

  return (
    <section className="mts-dashboard" aria-labelledby="mts-diagnostics-title">
      <div className="mts-overview-heading">
        <div>
          <p className="mts-eyebrow">MTS · ENDPOINT AUTOMATION</p>
          <h1 id="mts-diagnostics-title">Device overview</h1>
        </div>
        <span className="mts-connection" role="status">
          <span className={connected ? 'mts-dot mts-dot-ready' : 'mts-dot'} />
          {connected ? 'Helper session ready' : 'Session not ready'}
        </span>
      </div>
      <div className="mts-hero">
        <div className="mts-hero-icon" aria-hidden="true">
          <svg width="32" height="32" viewBox="0 0 32 32" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
            <path d="M16 3.5 27 8v8c0 6-4.8 10.4-11 13C9.8 26.4 5 22 5 16V8l11-4.5Z" />
            <path d="M9 16h4l2-5 3 10 2-5h3" />
          </svg>
        </div>
        <div className="mts-hero-copy">
          <h2>Ready to run diagnostics</h2>
          <p>Inspect this device's current configuration without making changes.</p>
        </div>
        <button type="button" className="mts-primary" disabled={!native || state === 'running'} onClick={() => void runDiagnostics()}>
          {state === 'running' ? 'Collecting data…' : 'Start diagnostics'}
        </button>
        {!native && <p className="mts-hint">Available in the installed desktop helper.</p>}
      </div>
      <div className="mts-activity" aria-live="polite" aria-busy={state === 'running'}>
        <div className="mts-activity-head">
          <h2>Diagnostic activity</h2>
          <span className="mts-tag">Read-only</span>
        </div>
        {state === 'idle' && <p className="mts-hint">No scan has been run in this window. Printer and service checks require a separately approved automation.</p>}
        {state === 'running' && <div className="mts-loading"><span className="helper-spinner" /> Reading local system information…</div>}
        {state === 'error' && <p role="alert" className="mts-finding-error">Unable to read device information. Try again or contact IT support.</p>}
        {report && <>
          <p className="mts-hint">Snapshot collected at {new Date(report.at).toLocaleTimeString()}. Observations are not a full system-health certification.</p>
          <ul className="mts-findings">
            {report.findings.map((finding) => (
              <li key={finding.label}>
                <span className={'mts-marker mts-marker-' + finding.state} aria-hidden="true">{finding.state === 'observed' ? '✓' : finding.state === 'review' ? '!' : '–'}</span>
                <div><strong>{finding.label}</strong><p>{finding.detail}</p></div>
                <span className="mts-finding-label">{finding.state === 'observed' ? 'Observed' : finding.state === 'review' ? 'Review' : 'Unknown'}</span>
              </li>
            ))}
          </ul>
          {connected && caps.requests === 'on' && <button type="button" className="mts-secondary" onClick={prepareSupportRequest}>Prepare support request</button>}
          {caps.requests === 'on' && <p className="mts-hint">Review the diagnostic details before sending. Nothing is submitted automatically.</p>}
        </>}
      </div>
      <p className="mts-attribution">MTS Agent · Built on Breeze (AGPL-3.0)</p>
    </section>
  );
}
