// POST (signed in) → {dispatched}: wakes the runner workflow the moment an owner sends
// feedback, so they don't wait for the next scheduled check. Optional: without it, the
// schedule picks the item up. Only an owner's feedback wakes the runner; anyone else gets a
// plain "saved". Nothing about the feedback itself is sent to GitHub.
//
// The app calls this right after inserting a feedback row, with the user's session.

export interface Deps {
  /** Whether the caller is an app owner; null when the session is missing or invalid. */
  isOwner(authorization: string): Promise<boolean | null>;
  /** Fire the repository_dispatch event. Resolves to GitHub's status code. */
  dispatch(): Promise<number>;
  /** False when the function has no GitHub token or repository configured. */
  configured: boolean;
}

export const EVENT_TYPE = 'selfdrive-feedback';

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

function reply(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), { status, headers: { ...CORS, 'Content-Type': 'application/json' } });
}

export function makeHandler(deps: Deps): (req: Request) => Promise<Response> {
  return async (req) => {
    if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
    if (req.method !== 'POST') return reply(405, { error: 'method', message: 'Use POST.' });
    const authorization = req.headers.get('Authorization');
    if (!authorization) return reply(401, { error: 'unauthorized', message: 'Sign in first.' });
    try {
      const owner = await deps.isOwner(authorization);
      if (owner === null) return reply(401, { error: 'unauthorized', message: 'Sign in first.' });
      // The feedback is saved either way; these are not errors for the app.
      if (!owner) return reply(200, { dispatched: false, reason: 'owner_only' });
      if (!deps.configured) return reply(200, { dispatched: false, reason: 'not_configured' });
      const status = await deps.dispatch();
      if (status < 200 || status >= 300) {
        console.error('selfdrive-dispatch: GitHub answered', status);
        return reply(200, { dispatched: false, reason: 'github_refused' });
      }
      return reply(200, { dispatched: true });
    } catch (e) {
      console.error('selfdrive-dispatch failed', e instanceof Error ? e.message : e);
      return reply(200, { dispatched: false, reason: 'error' });
    }
  };
}
