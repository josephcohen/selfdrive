import { assertEquals } from '@std/assert';
import { type Deps, makeHandler } from '../handler.ts';

function deps(over: Partial<Deps> = {}): Deps & { dispatched: number } {
  const d = {
    dispatched: 0,
    configured: true,
    isOwner: () => Promise.resolve<boolean | null>(true),
    dispatch() {
      d.dispatched += 1;
      return Promise.resolve(204);
    },
    ...over,
  };
  return d;
}

async function call(d: Deps, method = 'POST', auth: string | null = 'Bearer session') {
  const headers: Record<string, string> = auth ? { Authorization: auth } : {};
  const res = await makeHandler(d)(new Request('http://localhost/selfdrive-dispatch', { method, headers }));
  return { status: res.status, body: method === 'OPTIONS' ? await res.text() : await res.json() };
}

Deno.test('an owner wakes the runner', async () => {
  const d = deps();
  const r = await call(d);
  assertEquals(r.status, 200);
  assertEquals(r.body, { dispatched: true });
  assertEquals(d.dispatched, 1);
});

Deno.test('someone who is not an owner does not', async () => {
  const d = deps({ isOwner: () => Promise.resolve(false) });
  assertEquals((await call(d)).body, { dispatched: false, reason: 'owner_only' });
  assertEquals(d.dispatched, 0);
});

Deno.test('no session or a bad one is a 401, before anything is dispatched', async () => {
  const d = deps({ isOwner: () => Promise.resolve(null) });
  assertEquals((await call(d)).status, 401);
  assertEquals((await call(deps(), 'POST', null)).status, 401);
  assertEquals(d.dispatched, 0);
});

Deno.test('without a token or repository it says so and the schedule takes over', async () => {
  const d = deps({ configured: false });
  assertEquals((await call(d)).body, { dispatched: false, reason: 'not_configured' });
  assertEquals(d.dispatched, 0);
});

Deno.test('a refusal or a failure never breaks sending feedback', async () => {
  assertEquals((await call(deps({ dispatch: () => Promise.resolve(403) }))).body, { dispatched: false, reason: 'github_refused' });
  const r = await call(deps({ dispatch: () => Promise.reject(new Error('ghp_secret in a message')) }));
  assertEquals(r.status, 200);
  assertEquals(r.body, { dispatched: false, reason: 'error' });
});

Deno.test('preflight and other methods', async () => {
  assertEquals((await call(deps(), 'OPTIONS')).status, 200);
  assertEquals((await call(deps(), 'GET')).status, 405);
});
