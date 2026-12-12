import { useContext } from 'react';
import { ChatDraftContext } from '../assistant/draft';
import { useCapabilities } from '../shell/capabilities';
import { useShellNav } from '../shell/nav';

const WORKFLOWS = [
  { title: 'Printer troubleshooting', hint: 'Queues, drivers and spooler', prompt: 'Please diagnose the printing issue on this device. Begin with read-only printer queue, spooler, installed driver and configured port checks. Do not scan other devices or change configuration without the required approval.' },
  { title: 'Network diagnostics', hint: 'IP, DNS and connectivity', prompt: 'Please diagnose the network issue on this device. Begin with read-only adapter, IP, gateway and DNS checks. Test only approved destinations. Do not modify network settings without the required approval.' },
  { title: 'Software & configuration', hint: 'Applications and services', prompt: 'Please inspect the reported software or Windows configuration issue on this device. Start with read-only inventory, relevant service state and error summaries. Compare only against approved policies and request approval for any changes.' },
  { title: 'Microsoft 365 support', hint: 'OneDrive and SharePoint', prompt: 'Please help diagnose the Microsoft 365 synchronization problem. Respect the signed-in user context and existing SharePoint permissions. Do not read file contents, change account permissions or modify configuration without the required approval.' },
] as const;

/** Opens a reviewable draft, not an AI tool invocation or silent remediation. */
export function MtsWorkflows() {
  const ctx = useContext(ChatDraftContext);
  const { go } = useShellNav();
  const caps = useCapabilities();
  if (!ctx || caps.assistant !== 'on') return null;
  return <section className="mts-workflows" aria-label="Guided troubleshooting">
    {WORKFLOWS.map((workflow) => <button key={workflow.title} className="mts-workflow" type="button" onClick={() => {
      const current = ctx.draft.trim();
      ctx.setDraft(current ? current + '\n\n' + workflow.prompt : workflow.prompt);
      go('assistant');
    }}>
      <strong>{workflow.title}</strong><small>{workflow.hint}</small>
    </button>)}
  </section>;
}
