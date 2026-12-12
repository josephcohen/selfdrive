-- The app's owner, so their feedback is actionable for the runner and they can plan or close
-- anyone's items in the Changelog. Copy this file into your migrations with a timestamp and
-- replace the id with the owner's auth.users id. Inserted only if that account exists, so a
-- wrong id adds nothing instead of failing the deploy. Keep the owner list short.
insert into public.app_owners (user_id)
select id from auth.users where id = '00000000-0000-0000-0000-000000000000'
on conflict (user_id) do nothing;
