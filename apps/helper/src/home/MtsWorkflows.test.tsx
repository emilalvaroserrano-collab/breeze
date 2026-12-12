// @vitest-environment jsdom
import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { ChatDraftContext } from '../assistant/draft';
import { CapabilitiesContext } from '../shell/capabilities';
import { ShellNavContext } from '../shell/nav';
import type { AssistCapabilities } from '../shell/tabs';
import { MtsWorkflows } from './MtsWorkflows';

afterEach(cleanup);
const caps: AssistCapabilities = { assistant:'on', requests:'off', files:false, computer:true, firstTab:'home' };
describe('MTS guided troubleshooting', () => {
  it('preserves the previous draft and navigates to the assistant without submitting', () => {
    const go = vi.fn(), setDraft = vi.fn();
    render(<CapabilitiesContext.Provider value={caps}><ShellNavContext.Provider value={{tab:'home',go}}><ChatDraftContext.Provider value={{draft:'My printer fails.',setDraft}}><MtsWorkflows /></ChatDraftContext.Provider></ShellNavContext.Provider></CapabilitiesContext.Provider>);
    fireEvent.click(screen.getByRole('button',{name:/Printer troubleshooting/}));
    expect(setDraft).toHaveBeenCalledOnce();
    expect(setDraft.mock.calls[0]?.[0]).toContain('My printer fails.\n\n');
    expect(setDraft.mock.calls[0]?.[0]).toContain('read-only');
    expect(go).toHaveBeenCalledWith('assistant');
  });
  it('does not expose a workflow while the assistant is paused', () => {
    render(<CapabilitiesContext.Provider value={{...caps,assistant:'paused'}}><ShellNavContext.Provider value={{tab:'home',go:vi.fn()}}><ChatDraftContext.Provider value={{draft:'',setDraft:vi.fn()}}><MtsWorkflows /></ChatDraftContext.Provider></ShellNavContext.Provider></CapabilitiesContext.Provider>);
    expect(screen.queryByRole('button')).toBeNull();
  });
});
