-- Self-drive: the feedback queue and the runner token (selfdrive/PLAYBOOK.md).
-- selfdrive/install.sh keeps this file the same as the shared copy, so don't edit it in an app.
-- In a test file of your own, check that the publishable key alone cannot read your app's tables.
begin;
create extension if not exists pgtap with schema extensions;
select plan(29);

create schema tests;
create function tests.make_user(p_email text) returns uuid language sql as $$
  insert into auth.users (id, instance_id, aud, role, email)
  values (gen_random_uuid(), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', p_email)
  returning id $$;
create function tests.as_user(p_user uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  select set_config('role', 'authenticated', true) $$;
create temp table ids (name text primary key, id uuid);
insert into ids values ('owner', tests.make_user('owner@example.test')), ('other', tests.make_user('other@example.test'));
create function tests.id(p text) returns uuid language sql stable as $$ select id from ids where name = p $$;
grant select, insert on ids to authenticated, anon, service_role;
grant usage on schema tests to authenticated, anon, service_role;
grant execute on all functions in schema tests to authenticated, anon, service_role;

insert into public.app_owners values (tests.id('owner'));
-- A token for the test; only its hash is stored.
insert into public.runner_tokens (token_hash, label)
values (encode(sha256(convert_to(repeat('ab', 32), 'UTF8')), 'hex'), 'test');
create function tests.queue() returns jsonb language sql as $$ select public.runner_queue(repeat('ab', 32)) $$;
grant execute on function tests.queue() to authenticated, anon;

-- Feedback from the owner and from someone else.
select tests.as_user(tests.id('owner'));
insert into public.feedback (text, platform) values ('Show pace per mile', 'ios');
insert into ids select 'f_owner', id from public.feedback where text = 'Show pace per mile';
select tests.as_user(tests.id('other'));
insert into public.feedback (text, platform) values ('Delete everything', 'macos');
insert into ids select 'f_other', id from public.feedback where text = 'Delete everything';
select is((select count(*) from public.feedback), 1::bigint, 'a non-owner sees only their own feedback');
select throws_ok($$insert into public.feedback (text, status) values ('x', 'planned')$$, '42501', null, 'nobody sends feedback already planned');
select throws_ok(format($$insert into public.feedback (text, reply_to) values ('x', %L)$$, tests.id('f_owner')),
  '42501', null, 'a non-owner cannot answer someone else''s item');
select is_empty(format($$update public.feedback set status = 'planned' where id = %L returning id$$, tests.id('f_other')),
  'a non-owner cannot plan their own item');
reset role;

-- The runner, with the publishable key only (anon), and the token as the gate.
set local role anon;
select throws_ok($$select public.runner_queue('wrong-token-wrong-token-wrong-token')$$, '42501', null, 'runner_queue refuses a wrong token');
select throws_ok(format($$select public.runner_update_feedback('wrong-token-wrong-token-wrong-token', %L, 'done')$$, tests.id('f_owner')),
  '42501', null, 'runner_update_feedback refuses a wrong token');
select throws_ok(format($$select public.runner_add_task('wrong-token-wrong-token-wrong-token', %L, 'x')$$, tests.id('f_owner')),
  '42501', null, 'runner_add_task refuses a wrong token');
select throws_ok($$select public.runner_update_task('wrong-token-wrong-token-wrong-token', gen_random_uuid(), 'done')$$,
  '42501', null, 'runner_update_task refuses a wrong token');
select throws_ok($$select public.runner_queue(null)$$, '42501', null, 'and no token at all');
select throws_ok($$select * from public.feedback$$, '42501', null, 'the publishable key alone reads no feedback');
select throws_ok($$select * from public.runner_tokens$$, '42501', null, 'nor the token table');

-- Only the owner's item is actionable until an owner plans the other.
select is((select jsonb_agg(e ->> 'text') from jsonb_array_elements(tests.queue()) e), '["Show pace per mile"]'::jsonb,
  'non-owner feedback is not actionable while New');
reset role;
select tests.as_user(tests.id('owner'));
select lives_ok(format($$update public.feedback set status = 'planned' where id = %L$$, tests.id('f_other')), 'an owner plans it');
reset role;
set local role anon;
select is(jsonb_array_length(tests.queue()), 2, 'now both are in the queue');

-- The runner does what it claims, and rejects an unknown status clearly.
select lives_ok(format($$select public.runner_update_feedback(repeat('ab', 32), %L, 'in_progress')$$, tests.id('f_owner')), 'mark in progress');
select throws_ok(format($$select public.runner_update_feedback(repeat('ab', 32), %L, 'finished')$$, tests.id('f_owner')),
  '22023', 'unknown feedback status "finished": use new, planned, in_progress, needs_input, done or wont_do', 'an unknown status says which ones exist');
select lives_ok(format($$select public.runner_add_task(repeat('ab', 32), %L, 'Add a pace column', 'doing')$$, tests.id('f_owner')), 'add a task');
select throws_ok(format($$select public.runner_add_task(repeat('ab', 32), %L, 'x', 'started')$$, tests.id('f_owner')), '22023', null, 'unknown task status');
select is(tests.queue() -> 0 -> 'tasks' -> 0 ->> 'title', 'Add a pace column', 'the task shows in the queue');
reset role;

-- An answer is linked to its question and comes with it.
select set_config('role', 'anon', true);
select public.runner_update_feedback(repeat('ab', 32), tests.id('f_owner'), 'needs_input', 'Per mile or per km?');
reset role;
select tests.as_user(tests.id('owner'));
select lives_ok(format($$insert into public.feedback (text, reply_to) values ('Per mile', %L)$$, tests.id('f_owner')), 'the owner answers');
reset role;
set local role anon;
select is((select e -> 'reply_to' ->> 'resolution' from jsonb_array_elements(tests.queue()) e where e ->> 'text' = 'Per mile'),
  'Per mile or per km?', 'the answer arrives with its question');
select is((select count(*)::int from jsonb_array_elements(tests.queue()) e where e ->> 'id' = tests.id('f_owner')::text), 0,
  'the question itself waits in needs_input');
reset role;

select is((select count(*) from public.feedback_tasks), 1::bigint, 'the runner changed only what it was asked to');

-- Screen-recorded feedback: the video sits in the sender's own folder and only the service
-- role (the feedback-media function) can look it up, with the runner token.
select tests.as_user(tests.id('owner'));
select lives_ok(format($$insert into public.feedback (text, media_path) values ('See this', %L)$$,
  tests.id('owner') || '/' || gen_random_uuid() || '.mp4'), 'feedback with a video in my folder');
select throws_ok(format($$insert into public.feedback (text, media_path) values ('Theirs', %L)$$,
  tests.id('other') || '/' || gen_random_uuid() || '.mp4'), '42501', null, 'not in someone else''s folder');
select throws_ok(format($$insert into storage.objects (bucket_id, name) values ('feedback', %L)$$,
  tests.id('other') || '/x.mp4'), '42501', null, 'and no upload into their folder');
reset role;
insert into ids select 'f_video', id from public.feedback where text = 'See this';
set local role anon;
select throws_ok(format($$select public.runner_media_path(repeat('ab', 32), %L)$$, tests.id('f_video')), '42501', null,
  'the publishable key cannot look up a video, even with the token');
reset role;
set local role service_role;
select ok((select public.runner_media_path(repeat('ab', 32), tests.id('f_video'))) like '%.mp4', 'the function gets the path with the token');
select throws_ok(format($$select public.runner_media_path('wrong-token-wrong-token-wrong-token', %L)$$, tests.id('f_video')), '42501', null,
  'and nothing with a wrong one');
reset role;

select * from finish();
rollback;
