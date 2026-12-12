-- Self-drive 0001: in-app feedback, the tasks the runner makes from it, app owners and the
-- runner token. An answer to a question is a new row linked by reply_to; runner_queue returns
-- that question with it; the runner functions reject an unknown status with a clear message.
-- Copied into an app's supabase/migrations by selfdrive/install.sh. Never edit after it ships:
-- later changes come as new numbered files.

create table public.app_owners (
  user_id uuid primary key references auth.users (id) on delete cascade
);
alter table public.app_owners enable row level security;
revoke all on public.app_owners from anon, authenticated;

create function public.is_app_owner() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.app_owners where user_id = auth.uid());
$$;
revoke all on function public.is_app_owner() from public, anon;
grant execute on function public.is_app_owner() to authenticated;

create table public.feedback (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  email       text,
  text        text not null check (length(btrim(text)) between 1 and 5000),
  platform    text check (platform in ('ios', 'macos', 'watchos', 'visionos', 'android', 'web')),
  app_version text check (length(app_version) <= 40),
  status      text not null default 'new'
              check (status in ('new', 'planned', 'in_progress', 'needs_input', 'done', 'wont_do')),
  resolution  text check (length(resolution) <= 2000),
  reply_to    uuid references public.feedback (id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index feedback_status_created_idx on public.feedback (status, created_at);
create index feedback_user_idx on public.feedback (user_id);
create index feedback_reply_to_idx on public.feedback (reply_to) where reply_to is not null;

alter table public.feedback enable row level security;
create policy feedback_insert on public.feedback
  for insert with check (user_id = auth.uid() and status = 'new' and resolution is null);
create policy feedback_select on public.feedback
  for select using (user_id = auth.uid() or public.is_app_owner());
create policy feedback_update_owner on public.feedback
  for update using (public.is_app_owner()) with check (public.is_app_owner());

revoke all on public.feedback from anon, authenticated;
grant select on public.feedback to authenticated;
grant insert (text, platform, app_version, reply_to) on public.feedback to authenticated;
grant update (status, resolution) on public.feedback to authenticated;

-- The sender's email and the times are the server's. At most 50 items per account a day.
-- An answer may only point at an item its sender can see.
create function public.feedback_stamp() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    if (select count(*) from public.feedback where user_id = new.user_id and created_at > now() - interval '1 day') >= 50 then
      raise exception 'Too much feedback today. Try again tomorrow.' using errcode = 'P0001';
    end if;
    if new.reply_to is not null and not exists (
      select 1 from public.feedback f where f.id = new.reply_to
        and (f.user_id = new.user_id or exists (select 1 from public.app_owners o where o.user_id = new.user_id))
    ) then
      raise exception 'reply_to must be an item you can see' using errcode = '42501';
    end if;
    new.email := (select email from auth.users where id = new.user_id);
    new.created_at := now();
  end if;
  new.updated_at := now();
  return new;
end $$;
create trigger feedback_stamp before insert or update on public.feedback
  for each row execute function public.feedback_stamp();

create table public.feedback_tasks (
  id          uuid primary key default gen_random_uuid(),
  feedback_id uuid not null references public.feedback (id) on delete cascade,
  title       text not null check (length(btrim(title)) between 1 and 300),
  status      text not null default 'todo' check (status in ('todo', 'doing', 'done', 'skipped')),
  detail      text check (length(detail) <= 2000),
  commit_ref  text check (length(commit_ref) <= 80),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index feedback_tasks_feedback_idx on public.feedback_tasks (feedback_id, created_at);
alter table public.feedback_tasks enable row level security;
-- Whoever can see the feedback item can see its tasks. Nobody writes tasks from a client.
create policy feedback_tasks_select on public.feedback_tasks for select using (
  exists (select 1 from public.feedback f where f.id = feedback_id and (f.user_id = auth.uid() or public.is_app_owner()))
);
revoke all on public.feedback_tasks from anon, authenticated;
grant select on public.feedback_tasks to authenticated;

-- ---------- the runner (selfdrive/PLAYBOOK.md) ----------
-- It holds a random token kept outside git. Only the token's SHA-256 is stored here. The
-- token can do exactly four things: read the actionable queue, update a feedback item's
-- status and note, and add or update tasks.

create table public.runner_tokens (
  token_hash text primary key check (token_hash ~ '^[0-9a-f]{64}$'),
  label      text,
  created_at timestamptz not null default now()
);
alter table public.runner_tokens enable row level security;
revoke all on public.runner_tokens from anon, authenticated;

create function public.runner_ok(p_token text) returns boolean
language sql stable security definer set search_path = '' as $$
  select p_token is not null and length(p_token) >= 32 and exists (
    select 1 from public.runner_tokens where token_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex')
  );
$$;
revoke all on function public.runner_ok(text) from public, anon, authenticated;

-- Actionable: feedback written by an app owner (new, planned or in progress), and anyone
-- else's feedback only once an owner has marked it Planned. An answer comes with the
-- question it answers (reply_to), so the runner reads them together.
create function public.runner_queue(p_token text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.runner_ok(p_token) then raise exception 'not allowed' using errcode = '42501'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', f.id, 'text', f.text, 'email', f.email, 'platform', f.platform, 'app_version', f.app_version,
      'status', f.status, 'resolution', f.resolution, 'created_at', f.created_at,
      'reply_to', case when q.id is null then null else
        jsonb_build_object('id', q.id, 'text', q.text, 'status', q.status, 'resolution', q.resolution) end,
      'tasks', coalesce((
        select jsonb_agg(jsonb_build_object('id', t.id, 'title', t.title, 'status', t.status, 'detail', t.detail, 'commit_ref', t.commit_ref) order by t.created_at)
        from public.feedback_tasks t where t.feedback_id = f.id), '[]'::jsonb)
    ) order by f.created_at)
    from public.feedback f
    left join public.feedback q on q.id = f.reply_to
    where f.status in ('planned', 'in_progress')
       or (f.status = 'new' and exists (select 1 from public.app_owners o where o.user_id = f.user_id))
  ), '[]'::jsonb);
end $$;

create function public.runner_update_feedback(p_token text, p_id uuid, p_status text, p_resolution text default null) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.runner_ok(p_token) then raise exception 'not allowed' using errcode = '42501'; end if;
  if p_status is null or p_status not in ('new', 'planned', 'in_progress', 'needs_input', 'done', 'wont_do') then
    raise exception 'unknown feedback status "%": use new, planned, in_progress, needs_input, done or wont_do', p_status
      using errcode = '22023';
  end if;
  update public.feedback set status = p_status, resolution = coalesce(p_resolution, resolution) where id = p_id;
  if not found then raise exception 'no such feedback'; end if;
end $$;

create function public.runner_add_task(p_token text, p_feedback uuid, p_title text, p_status text default 'todo',
                                       p_detail text default null, p_commit text default null) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if not public.runner_ok(p_token) then raise exception 'not allowed' using errcode = '42501'; end if;
  if p_status is null or p_status not in ('todo', 'doing', 'done', 'skipped') then
    raise exception 'unknown task status "%": use todo, doing, done or skipped', p_status using errcode = '22023';
  end if;
  insert into public.feedback_tasks (feedback_id, title, status, detail, commit_ref)
  values (p_feedback, p_title, p_status, p_detail, p_commit) returning id into v_id;
  return v_id;
end $$;

create function public.runner_update_task(p_token text, p_id uuid, p_status text, p_detail text default null, p_commit text default null) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.runner_ok(p_token) then raise exception 'not allowed' using errcode = '42501'; end if;
  if p_status is null or p_status not in ('todo', 'doing', 'done', 'skipped') then
    raise exception 'unknown task status "%": use todo, doing, done or skipped', p_status using errcode = '22023';
  end if;
  update public.feedback_tasks
  set status = p_status, detail = coalesce(p_detail, detail), commit_ref = coalesce(p_commit, commit_ref), updated_at = now()
  where id = p_id;
  if not found then raise exception 'no such task'; end if;
end $$;

-- Callable with the publishable key; the token is the gate.
revoke all on function public.runner_queue(text) from public;
revoke all on function public.runner_update_feedback(text, uuid, text, text) from public;
revoke all on function public.runner_add_task(text, uuid, text, text, text, text) from public;
revoke all on function public.runner_update_task(text, uuid, text, text, text) from public;
grant execute on function public.runner_queue(text) to anon, authenticated;
grant execute on function public.runner_update_feedback(text, uuid, text, text) to anon, authenticated;
grant execute on function public.runner_add_task(text, uuid, text, text, text, text) to anon, authenticated;
grant execute on function public.runner_update_task(text, uuid, text, text, text) to anon, authenticated;
