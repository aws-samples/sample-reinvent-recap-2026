-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- R069: a notes table where every signed-in user sees only their own rows.
-- auth.uid() is the signed-in user's id (text). Anonymous callers get no grant at all.
create table public.notes (
  id         bigint generated always as identity primary key,
  owner_id   text not null default auth.uid(),
  body       text not null check (length(body) between 1 and 500),
  created_at timestamptz not null default now()
);
create index notes_owner_id_idx on public.notes (owner_id);

alter table public.notes enable row level security;

grant select, insert, update, delete on public.notes to authenticated;

create policy notes_select on public.notes for select to authenticated
  using (owner_id = (select auth.uid()));
create policy notes_insert on public.notes for insert to authenticated
  with check (owner_id = (select auth.uid()));
create policy notes_update on public.notes for update to authenticated
  using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy notes_delete on public.notes for delete to authenticated
  using (owner_id = (select auth.uid()));
