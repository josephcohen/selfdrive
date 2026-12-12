-- Self-drive 0002: screen-recorded feedback. The app uploads a video to a private bucket under
-- the sender's folder and links it from the feedback row. The runner reads it through the
-- feedback-media function, which checks the runner token and hands back a short-lived signed
-- link. Additive only.

alter table public.feedback
  add column media_path text check (media_path is null or media_path ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\.mp4$');
grant insert (media_path) on public.feedback to authenticated;

-- The video must sit in the sender's own folder.
create or replace function public.feedback_stamp() returns trigger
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
    if new.media_path is not null and split_part(new.media_path, '/', 1) <> new.user_id::text then
      raise exception 'media must be in your own folder' using errcode = '42501';
    end if;
    new.email := (select email from auth.users where id = new.user_id);
    new.created_at := now();
  end if;
  new.updated_at := now();
  return new;
end $$;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('feedback', 'feedback', false, 209715200, array['video/mp4'])
on conflict (id) do nothing;

create policy feedback_media_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'feedback' and (storage.foldername(name))[1] = auth.uid()::text);
create policy feedback_media_select on storage.objects for select to authenticated
  using (bucket_id = 'feedback' and (storage.foldername(name))[1] = auth.uid()::text);
create policy feedback_media_update on storage.objects for update to authenticated
  using (bucket_id = 'feedback' and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id = 'feedback' and (storage.foldername(name))[1] = auth.uid()::text);

-- The queue now says when an item has a video.
create or replace function public.runner_queue(p_token text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.runner_ok(p_token) then raise exception 'not allowed' using errcode = '42501'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', f.id, 'text', f.text, 'email', f.email, 'platform', f.platform, 'app_version', f.app_version,
      'status', f.status, 'resolution', f.resolution, 'created_at', f.created_at, 'has_media', f.media_path is not null,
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

-- For the feedback-media function (service role only): the video of an actionable item, if the
-- runner token is right. Not callable by clients.
create function public.runner_media_path(p_token text, p_id uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
declare v_path text;
begin
  if not public.runner_ok(p_token) then raise exception 'not allowed' using errcode = '42501'; end if;
  select f.media_path into v_path from public.feedback f
  where f.id = p_id
    and (f.status in ('planned', 'in_progress')
         or (f.status = 'new' and exists (select 1 from public.app_owners o where o.user_id = f.user_id)));
  return v_path;
end $$;
revoke all on function public.runner_media_path(text, uuid) from public, anon, authenticated;
grant execute on function public.runner_media_path(text, uuid) to service_role;
