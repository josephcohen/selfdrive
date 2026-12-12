-- The runner's token for the feedback queue (selfdrive/PLAYBOOK.md, Setup). Copy this file into
-- your migrations with a timestamp, and replace the 64 zeros with the SHA-256 of the token:
--
--   openssl rand -hex 32                      (the token; keep it out of git and conversations)
--   printf %s "<token>" | shasum -a 256       (its hash, which goes below)
--
-- Only the hash is stored. To revoke a token, delete its row in a later migration.
insert into public.runner_tokens (token_hash, label)
values ('0000000000000000000000000000000000000000000000000000000000000000', 'cloud runner')
on conflict (token_hash) do nothing;
