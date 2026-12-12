// Secrets (supabase secrets set …):
//   GITHUB_REPO            owner/repo of the app
//   GITHUB_DISPATCH_TOKEN  a fine-grained token for that one repository that may send
//                          repository_dispatch events, and nothing more than it needs
import { createClient } from '@supabase/supabase-js';
import { EVENT_TYPE, makeHandler } from './handler.ts';

const url = Deno.env.get('SUPABASE_URL') ?? '';
const anonKey = Deno.env.get('SUPABASE_ANON_KEY') ?? '';
const repo = Deno.env.get('GITHUB_REPO') ?? '';
const token = Deno.env.get('GITHUB_DISPATCH_TOKEN') ?? '';

Deno.serve(makeHandler({
  configured: /^[\w.-]+\/[\w.-]+$/.test(repo) && token.length > 0,
  async isOwner(authorization) {
    const db = createClient(url, anonKey, {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: user, error } = await db.auth.getUser();
    if (error || !user?.user) return null;
    const { data } = await db.rpc('is_app_owner');
    return data === true;
  },
  async dispatch() {
    const res = await fetch(`https://api.github.com/repos/${repo}/dispatches`, {
      method: 'POST',
      headers: {
        Accept: 'application/vnd.github+json',
        Authorization: `Bearer ${token}`,
        'X-GitHub-Api-Version': '2022-11-28',
        'User-Agent': 'selfdrive-dispatch',
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ event_type: EVENT_TYPE }),
    });
    await res.body?.cancel();
    return res.status;
  },
}));
