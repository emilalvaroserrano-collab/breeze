import { describe, it, expect, vi, beforeEach } from 'vitest';
import { ZendeskProvider } from './zendesk';
import { psaFetch } from './http';

vi.mock('./http', () => ({
  psaFetch: vi.fn(),
}));

const psaFetchMock = vi.mocked(psaFetch);

const credentials = {
  baseUrl: 'https://acme.zendesk.com',
  email: 'agent@acme.com',
  apiToken: 'tok-123',
};

describe('ZendeskProvider.testConnection', () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('returns success and calls the identity endpoint with Basic auth', async () => {
    psaFetchMock.mockResolvedValueOnce(
      new Response(JSON.stringify({ user: { id: 1 } }), { status: 200 })
    );

    const provider = new ZendeskProvider(credentials);
    const result = await provider.testConnection();

    expect(result).toEqual({ success: true, message: 'Connected to Zendesk' });
    expect(psaFetchMock).toHaveBeenCalledWith(
      'https://acme.zendesk.com/api/v2/users/me.json',
      expect.objectContaining({
        method: 'GET',
        headers: expect.objectContaining({
          Authorization: `Basic ${Buffer.from('agent@acme.com/token:tok-123').toString('base64')}`,
        }),
      })
    );
  });

  it('returns success:false with the upstream status embedded on auth failure (never throws)', async () => {
    psaFetchMock.mockResolvedValueOnce(new Response('Couldn\'t authenticate you', { status: 401 }));

    const provider = new ZendeskProvider(credentials);
    const result = await provider.testConnection();

    expect(result.success).toBe(false);
    expect(result.message).toContain('Zendesk API error (401)');
  });

  it('returns success:false when the fetch itself rejects (SSRF guard / network error)', async () => {
    psaFetchMock.mockRejectedValueOnce(new Error('PSA URL rejected: private address'));

    const provider = new ZendeskProvider(credentials);
    const result = await provider.testConnection();

    expect(result).toEqual({ success: false, message: 'PSA URL rejected: private address' });
  });

  it('strips a trailing slash from baseUrl before building the request URL', async () => {
    psaFetchMock.mockResolvedValueOnce(new Response('{}', { status: 200 }));

    const provider = new ZendeskProvider({ ...credentials, baseUrl: 'https://acme.zendesk.com/' });
    await provider.testConnection();

    expect(psaFetchMock).toHaveBeenCalledWith(
      'https://acme.zendesk.com/api/v2/users/me.json',
      expect.anything()
    );
  });
});

describe('Zendesk MTS incident adapter', () => {
  const incidentId = '3c600000-0000-4000-8000-000000000001';
  const externalId = 'mts-incident:' + incidentId;
  const ticket = { id: 42, organization_id: 12, external_id: externalId, status: 'open', subject: 'Printer review', updated_at: '2026-12-12T00:00:00Z' };
  const input = { incidentId, organizationId: '12', requesterId: '13', groupId: '14', subject: 'Printer review', internalNote: 'Read-only audit: queue not verified.' };
  const note = { incidentId, organizationId: '12', ticketId: '42', internalNote: 'Configuration matches; physical print test still required.' };
  const answer = (data: unknown = ticket) => new Response(JSON.stringify({ticket:data}), {status:200});
  beforeEach(() => { psaFetchMock.mockReset(); });

  it('creates a private note with stable correlation and idempotency header', async () => {
    psaFetchMock.mockResolvedValueOnce(answer());
    const result = await new ZendeskProvider(credentials).createMtsIncident(input);
    expect(result.id).toBe('42');
    const [url, opts] = psaFetchMock.mock.calls[0]!;
    expect(url).toBe('https://acme.zendesk.com/api/v2/tickets.json');
    expect(opts?.headers).toMatchObject({'Idempotency-Key':externalId});
    expect(JSON.parse(String(opts?.body)).ticket).toMatchObject({
      comment:{body:input.internalNote,public:false}, organization_id:12, requester_id:13,group_id:14,external_id:externalId,status:'open'
    });
  });
  it('does not retry an ambiguous write', async () => {
    psaFetchMock.mockRejectedValueOnce(new Error('network error'));
    await expect(new ZendeskProvider(credentials).createMtsIncident(input)).rejects.toThrow();
    expect(psaFetchMock).toHaveBeenCalledTimes(1);
  });
  it('refuses an invalid numeric record ID before contacting Zendesk', async () => {
    await expect(new ZendeskProvider(credentials).createMtsIncident({...input,organizationId:'../12'})).rejects.toThrow('Invalid Zendesk record ID');
    expect(psaFetchMock).not.toHaveBeenCalled();
  });
  it('checks ticket correlation before adding a private safe-update note', async () => {
    psaFetchMock.mockResolvedValueOnce(answer()).mockResolvedValueOnce(answer());
    await new ZendeskProvider(credentials).appendMtsIncidentNote(note);
    const opts = psaFetchMock.mock.calls[1]?.[1];
    const update = JSON.parse(String(opts?.body)).ticket;
    expect(update).toEqual({comment:{body:note.internalNote,public:false},safe_update:true,updated_stamp:ticket.updated_at});
    expect(opts?.method).toBe('PUT');
  });
  it('blocks cross-organization updates without issuing a PUT', async () => {
    psaFetchMock.mockResolvedValueOnce(answer({...ticket,organization_id:99}));
    await expect(new ZendeskProvider(credentials).appendMtsIncidentNote(note)).rejects.toThrow('identity mismatch');
    expect(psaFetchMock).toHaveBeenCalledTimes(1);
  });
  it('surfaces a concurrent update without retrying or leaking the response body', async () => {
    psaFetchMock.mockResolvedValueOnce(answer()).mockResolvedValueOnce(new Response('private diagnostic content',{status:409}));
    await expect(new ZendeskProvider(credentials).appendMtsIncidentNote(note)).rejects.toThrow(/^Zendesk API error \(409\)$/);
    expect(psaFetchMock).toHaveBeenCalledTimes(2);
  });
});
