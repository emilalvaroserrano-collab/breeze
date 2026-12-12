// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { invoke } from '@tauri-apps/api/core';
import { MtsDiagnostics, summarizeComputer } from './MtsDiagnostics';
import type { ThisComputer } from '../computer/useThisComputer';

vi.mock('@tauri-apps/api/core', () => ({ invoke: vi.fn() }));
vi.mock('../shell/capabilities', () => ({ useCapabilities: () => ({ requests: 'off' }) }));
vi.mock('../shell/nav', () => ({ useShellNav: () => ({ go: vi.fn() }) }));
vi.mock('../stores/chatStore', () => ({
  useChatStore: (select: (s: { connectionState: string }) => unknown) => select({ connectionState: 'connected' }),
}));

const facts: ThisComputer = {
  name: 'TEST-PC', account: { username: 'test', realName: null },
  osName: 'Windows', osVersion: '11', ipAddresses: ['192.0.2.10'],
  model: null, serial: null, lastRestart: null,
  storage: [{ mount: 'C:', totalBytes: 100, freeBytes: 5 }],
  memoryTotalBytes: 8 * 1024 ** 3,
};

beforeEach(() => {
  Object.defineProperty(window, '__TAURI_INTERNALS__', { configurable: true, value: {} });
  vi.mocked(invoke).mockReset();
});
afterEach(() => {
  cleanup();
  delete (window as unknown as Record<string, unknown>).__TAURI_INTERNALS__;
});

describe('MTS diagnostic snapshot', () => {
  it('flags low storage but never labels an observed IP as connectivity success', () => {
    const findings = summarizeComputer(facts);
    expect(findings.find((f) => f.label === 'Fixed storage')?.state).toBe('review');
    expect(findings.find((f) => f.label === 'Network interfaces')?.state).toBe('observed');
  });
  it('handles missing or invalid measurement data', () => {
    const findings = summarizeComputer({ ...facts, ipAddresses: [], storage: [], memoryTotalBytes: 0 });
    expect(findings.filter((f) => f.state === 'unknown')).toHaveLength(3);
  });
  it('runs only the existing read-only native bridge after user click', async () => {
    vi.mocked(invoke).mockResolvedValue(facts);
    render(<MtsDiagnostics />);
    expect(invoke).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole('button', { name: 'Start diagnostics' }));
    expect(await screen.findByText('TEST-PC')).toBeInTheDocument();
    expect(invoke).toHaveBeenCalledExactlyOnceWith('get_this_computer');
  });
  it('reports a rejected native read without fabricating findings', async () => {
    vi.mocked(invoke).mockRejectedValue(new Error('unavailable'));
    render(<MtsDiagnostics />);
    fireEvent.click(screen.getByRole('button', { name: 'Start diagnostics' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('Unable to read');
    expect(screen.queryByText('TEST-PC')).not.toBeInTheDocument();
  });
  it('disables execution in a browser without the native bridge', () => {
    delete (window as unknown as Record<string, unknown>).__TAURI_INTERNALS__;
    render(<MtsDiagnostics />);
    expect(screen.getByRole('button', { name: 'Start diagnostics' })).toBeDisabled();
  });
});
